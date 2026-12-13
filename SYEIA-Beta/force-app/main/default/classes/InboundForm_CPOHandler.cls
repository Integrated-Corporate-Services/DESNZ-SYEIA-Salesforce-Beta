/**
 * Custom handler for the CPO (Compulsory Purchase Order) form type.
 *
 * Covers the three things the config-driven mapping cannot express on its own:
 *
 *  1. Value translation - Answer__c is a restricted picklist but the payload
 *     sends kebab-case values, and the initial Case status depends on whether a
 *     pre-submission meeting was requested.
 *  2. Document metadata - the payload holds five separate document nodes, one
 *     of which (newspaperPublications[].documents) is a single object rather
 *     than an array, so they are flattened here into
 *     CPO_Newspaper_Publication_Document__c records.
 *  3. Secondary lookups - every CPO child hangs off Case__c by master-detail,
 *     so the extra lookups between the children are set once IDs exist.
 */
public class InboundForm_CPOHandler implements InboundForm_Processor.IFormHandler {

    private static final String DOCUMENT_OBJECT = 'CPO_Newspaper_Publication_Document__c';

    // Payload answer value -> Answer__c picklist value. Keys are normalised by
    // normalizeAnswerKey() so casing, spaces, hyphens and underscores do not matter.
    private static final Map<String, String> MEETING_ANSWER_BY_PAYLOAD_VALUE =
        new Map<String, String>{
            'requestmeeting' => 'Meeting Requested',
            'meetingrequested' => 'Meeting Requested',
            'hadmeeting' => 'Had Meeting',
            'meetinghad' => 'Had Meeting',
            'notneeded' => 'Not Needed',
            'nomeeting' => 'Not Needed',
            'notrequired' => 'Not Needed'
        };

    // ========================================================================
    // VALIDATION
    // ========================================================================

    public List<String> validate(InboundForm_JSONParser parser) {
        List<String> errors = new List<String>();

        if (String.isBlank(parser.getString('applicationId'))) {
            errors.add('applicationId is required for a CPO application');
        }

        if (String.isBlank(parser.getString('desnzRef'))) {
            errors.add('desnzRef is required for a CPO application');
        }

        return errors;
    }

    // ========================================================================
    // AFTER BUILD - runs before any DML
    // ========================================================================

    public void afterBuild(InboundForm_JSONParser parser, Map<String, List<SObject>> records) {
        try {
            applyCaseDefaults(parser, records);
            applyMeetingAnswer(parser, records);
        } catch (Exception e) {
            Logger.error('Error in CPO afterBuild: ' + e.getMessage());
            Logger.setScenario('InboundForm_CPOHandler.afterBuild');
            Logger.saveLog();
        }
    }

    private void applyCaseDefaults(
            InboundForm_JSONParser parser,
            Map<String, List<SObject>> records) {

        if (!records.containsKey('Case__c')) {
            return;
        }

        Date firstPublished = getPublishedOnFor(parser, 1);
        Date secondPublished = getPublishedOnFor(parser, 2);
        String initialStatus = resolveInitialStatus(parser);

        for (SObject record : records.get('Case__c')) {
            Case__c caseRecord = (Case__c) record;

            // Case_Type__c must be set before insert for two reasons: the
            // "Case - Before Save" flow resolves RecordTypeId by looking up the
            // RecordType whose Name matches it, and its
            // form_NewCaseInitialStatus formula uses it to leave the status
            // below alone for CPO instead of forcing "Application Received".
            caseRecord.Case_Type__c = InboundForm_CPOConfig.CASE_TYPE;
            caseRecord.Status__c = initialStatus;

            if (firstPublished != null) {
                caseRecord.Newspaper_First_Published_Date__c = firstPublished;
            }
            if (secondPublished != null) {
                caseRecord.Newspaper_Second_Published_Date__c = secondPublished;
            }
        }
    }

    /**
     * A CPO that has had, or asked for, a pre-submission meeting starts at the
     * beginning of the CPO path. Anything else is treated as a live submission.
     *
     * This is applied before insert, which only sticks because the before-save
     * flow exempts CPO from its forced "Application Received" assignment.
     */
    @TestVisible
    private static String resolveInitialStatus(InboundForm_JSONParser parser) {
        String answer = translateMeetingAnswer(
            parser.getString('sections.preSubmissionMeeting.answer')
        );

        if (answer == 'Meeting Requested' || answer == 'Had Meeting') {
            return InboundForm_CPOConfig.STATUS_PRE_APPLICATION;
        }

        return InboundForm_CPOConfig.STATUS_APPLICATION_RECEIVED;
    }

    private void applyMeetingAnswer(
            InboundForm_JSONParser parser,
            Map<String, List<SObject>> records) {

        if (!records.containsKey('CPO_Pre_Submission_Meeting__c')) {
            return;
        }

        String rawAnswer = parser.getString('sections.preSubmissionMeeting.answer');
        String translated = translateMeetingAnswer(rawAnswer);

        if (String.isNotBlank(rawAnswer) && translated == null) {
            // Leave Answer__c blank rather than failing the whole payload on an
            // unrecognised value, but make sure it is visible in the logs.
            Logger.error(
                'Unrecognised CPO pre-submission meeting answer "' + rawAnswer +
                '". Answer__c left blank - add it to ' +
                'InboundForm_CPOHandler.MEETING_ANSWER_BY_PAYLOAD_VALUE.'
            );
            Logger.setScenario('InboundForm_CPOHandler.applyMeetingAnswer');
            Logger.saveLog();
        }

        for (SObject record : records.get('CPO_Pre_Submission_Meeting__c')) {
            if (translated != null) {
                record.put('Answer__c', translated);
            }
        }
    }

    /**
     * Translate an Applicant Portal answer value into an Answer__c picklist
     * value. Returns null when the value is blank or unrecognised.
     */
    @TestVisible
    private static String translateMeetingAnswer(String rawAnswer) {
        String key = normalizeAnswerKey(rawAnswer);
        if (key == null) {
            return null;
        }
        return MEETING_ANSWER_BY_PAYLOAD_VALUE.get(key);
    }

    private static String normalizeAnswerKey(String rawAnswer) {
        if (String.isBlank(rawAnswer)) {
            return null;
        }
        return rawAnswer
            .toLowerCase()
            .replace('-', '')
            .replace('_', '')
            .replace(' ', '')
            .trim();
    }

    /**
     * publishedOn of the newspaper publication with the given publication number.
     */
    private static Date getPublishedOnFor(InboundForm_JSONParser parser, Integer publicationNumber) {
        for (Map<String, Object> publication :
                parser.getObjectList('sections.recordNotices.newspaperPublications')) {

            Integer candidateNumber = toInteger(publication.get('publicationNumber'));
            if (candidateNumber == publicationNumber) {
                return toDate(publication.get('publishedOn'));
            }
        }
        return null;
    }

    // ========================================================================
    // AFTER PRIMARY INSERT - build the document metadata records
    // ========================================================================

    public void afterPrimaryInsert(InboundForm_JSONParser parser, Id primaryCaseId,
                                    InboundForm_Processor.ProcessingResult result) {
        try {
            List<SObject> documents = buildDocumentRecords(parser, primaryCaseId);
            if (!documents.isEmpty()) {
                result.addPostPrimaryRecords(DOCUMENT_OBJECT, documents);
            }
        } catch (Exception e) {
            Logger.error('Error building CPO document records: ' + e.getMessage());
            Logger.setScenario('InboundForm_CPOHandler.afterPrimaryInsert');
            Logger.saveLog();
            result.addWarning('Error building CPO document records: ' + e.getMessage());
        }
    }

    /**
     * Flatten every document node in the payload into document metadata records.
     * Only the newspaper documents get a publication number; the rest are
     * distinguished by Category__c and have no Newspaper_Publication__c.
     */
    @TestVisible
    private static List<SObject> buildDocumentRecords(
            InboundForm_JSONParser parser,
            Id primaryCaseId) {

        List<CPO_Newspaper_Publication_Document__c> documents =
            new List<CPO_Newspaper_Publication_Document__c>();

        // Site notices and statement of service (arrays).
        addDocuments(
            documents,
            parser.getObjectList('sections.recordNotices.siteNotice.documents'),
            primaryCaseId,
            null
        );
        addDocuments(
            documents,
            parser.getObjectList('sections.recordNotices.statementOfService.documents'),
            primaryCaseId,
            null
        );

        // Order documents and executive summary (arrays).
        addDocuments(
            documents,
            parser.getObjectList('sections.orderDocuments'),
            primaryCaseId,
            null
        );
        addDocuments(
            documents,
            parser.getObjectList('sections.executiveSummary.documents'),
            primaryCaseId,
            null
        );

        // Newspaper publications - "documents" is a single object per
        // publication, so getObjectList wraps it into a one-item list.
        for (Map<String, Object> publication :
                parser.getObjectList('sections.recordNotices.newspaperPublications')) {

            Integer publicationNumber = toInteger(publication.get('publicationNumber'));
            Object nested = publication.get('documents');

            List<Map<String, Object>> publicationDocuments = new List<Map<String, Object>>();
            if (nested instanceof Map<String, Object>) {
                publicationDocuments.add((Map<String, Object>) nested);
            } else if (nested instanceof List<Object>) {
                for (Object item : (List<Object>) nested) {
                    if (item instanceof Map<String, Object>) {
                        publicationDocuments.add((Map<String, Object>) item);
                    }
                }
            }

            addDocuments(documents, publicationDocuments, primaryCaseId, publicationNumber);
        }

        return documents;
    }

    private static void addDocuments(
            List<CPO_Newspaper_Publication_Document__c> target,
            List<Map<String, Object>> sourceDocuments,
            Id primaryCaseId,
            Integer publicationNumber) {

        for (Map<String, Object> source : sourceDocuments) {
            String documentId = toStringValue(source.get('documentId'));

            // AWS_Document_Id__c is universally required, and without it the
            // record is useless because the file could never be downloaded.
            if (String.isBlank(documentId)) {
                continue;
            }

            target.add(new CPO_Newspaper_Publication_Document__c(
                Case__c = primaryCaseId,
                AWS_Document_Id__c = documentId,
                Category__c = toStringValue(source.get('category')),
                File_Name__c = toStringValue(source.get('filename')),
                Content_Type__c = toStringValue(source.get('fileContentType')),
                File_Size_Bytes__c = toDecimal(source.get('fileSizeBytes')),
                Source_Publication_Number__c = publicationNumber == null
                    ? null
                    : String.valueOf(publicationNumber)
            ));
        }
    }

    // ========================================================================
    // AFTER ALL INSERTS - wire up the secondary lookups
    // ========================================================================

    public void afterAllInserts(Id primaryCaseId, Map<String, List<SObject>> insertedRecords) {
        try {
            updateCase(primaryCaseId, insertedRecords);

            Id recordNoticesId = getFirstRecordId(insertedRecords, 'CPO_Record_Notices__c');

            linkInspectionLocations(primaryCaseId, insertedRecords, recordNoticesId);
            linkNewspaperPublications(primaryCaseId, insertedRecords, recordNoticesId);
            linkDocumentsToPublications(primaryCaseId, insertedRecords);
        } catch (Exception e) {
            Logger.error('Error in CPO afterAllInserts: ' + e.getMessage());
            Logger.setScenario('InboundForm_CPOHandler.afterAllInserts');
            Logger.saveLog();
        }
    }

    /**
     * Point Case__c.DNO__c at the applicant organisation, matching how S37 and
     * NWL expose the applicant. caseCpoDetails reads the additional contacts
     * through this lookup.
     *
     * Status__c is deliberately not touched here. It is set before insert, so
     * this update leaves the status unchanged and does not trip the outbound
     * status notification in CaseTriggerHelper.updateStatusCallout.
     */
    private static void updateCase(
            Id primaryCaseId,
            Map<String, List<SObject>> insertedRecords) {

        Id applicantPartyId = getApplicantOrganisationId(primaryCaseId, insertedRecords);
        if (applicantPartyId == null) {
            return;
        }

        try {
            update new Case__c(Id = primaryCaseId, DNO__c = applicantPartyId);
        } catch (Exception e) {
            Logger.error('Error updating CPO case after inserts: ' + e.getMessage());
            Logger.setScenario('InboundForm_CPOHandler.updateCase');
            Logger.saveLog();
        }
    }

    private static Id getApplicantOrganisationId(
            Id primaryCaseId,
            Map<String, List<SObject>> insertedRecords) {

        for (SObject record : getRecords(insertedRecords, 'Party__c')) {
            Party__c party = (Party__c) record;
            if (party.Party_Type__c == 'DNO') {
                return party.Id;
            }
        }

        List<Party__c> parties = [
            SELECT Id
            FROM Party__c
            WHERE Case__c = :primaryCaseId
            AND Party_Type__c = 'DNO'
            LIMIT 1
        ];

        return parties.isEmpty() ? null : parties[0].Id;
    }

    /**
     * Each CPO_Inspection_Location__c points at the Address__c carrying the same
     * display order, and at the case's record notices.
     */
    private static void linkInspectionLocations(
            Id primaryCaseId,
            Map<String, List<SObject>> insertedRecords,
            Id recordNoticesId) {

        List<SObject> locations = getRecords(insertedRecords, 'CPO_Inspection_Location__c');
        if (locations.isEmpty()) {
            return;
        }

        // Inspection addresses are the Address__c records linked to the Case;
        // the applicant address hangs off the Party instead, so it is not here.
        Map<String, Id> addressIdByDisplayOrder = new Map<String, Id>();
        for (SObject record : getRecords(insertedRecords, 'Address__c')) {
            Address__c address = (Address__c) record;
            String key = normalizeOrderKey(address.Application_Party_Identification__c);
            if (key != null && !addressIdByDisplayOrder.containsKey(key)) {
                addressIdByDisplayOrder.put(key, address.Id);
            }
        }

        List<CPO_Inspection_Location__c> updates = new List<CPO_Inspection_Location__c>();

        for (SObject record : locations) {
            CPO_Inspection_Location__c location = (CPO_Inspection_Location__c) record;
            CPO_Inspection_Location__c pending =
                new CPO_Inspection_Location__c(Id = location.Id);
            Boolean changed = false;

            String key = normalizeOrderKey(
                location.Display_Order__c == null
                    ? null
                    : String.valueOf(location.Display_Order__c.intValue())
            );

            if (key != null && addressIdByDisplayOrder.containsKey(key)) {
                pending.Address__c = addressIdByDisplayOrder.get(key);
                changed = true;
            }

            if (recordNoticesId != null) {
                pending.Record_Notices__c = recordNoticesId;
                changed = true;
            }

            if (changed) {
                updates.add(pending);
            }
        }

        updateRecords(updates, 'CPO inspection locations');
    }

    private static void linkNewspaperPublications(
            Id primaryCaseId,
            Map<String, List<SObject>> insertedRecords,
            Id recordNoticesId) {

        if (recordNoticesId == null) {
            return;
        }

        List<CPO_Newspaper_Notice_Publication__c> updates =
            new List<CPO_Newspaper_Notice_Publication__c>();

        for (SObject record :
                getRecords(insertedRecords, 'CPO_Newspaper_Notice_Publication__c')) {
            updates.add(new CPO_Newspaper_Notice_Publication__c(
                Id = record.Id,
                Record_Notices__c = recordNoticesId
            ));
        }

        updateRecords(updates, 'CPO newspaper publications');
    }

    /**
     * Documents are inserted before the publications exist, so match them back
     * up by publication number once both sides have IDs.
     */
    private static void linkDocumentsToPublications(
            Id primaryCaseId,
            Map<String, List<SObject>> insertedRecords) {

        Map<String, Id> publicationIdByNumber = new Map<String, Id>();

        for (SObject record :
                getRecords(insertedRecords, 'CPO_Newspaper_Notice_Publication__c')) {
            CPO_Newspaper_Notice_Publication__c publication =
                (CPO_Newspaper_Notice_Publication__c) record;
            if (publication.Publication_Number__c == null) {
                continue;
            }
            publicationIdByNumber.put(
                String.valueOf(publication.Publication_Number__c.intValue()),
                publication.Id
            );
        }

        if (publicationIdByNumber.isEmpty()) {
            return;
        }

        List<CPO_Newspaper_Publication_Document__c> updates =
            new List<CPO_Newspaper_Publication_Document__c>();

        for (CPO_Newspaper_Publication_Document__c document : [
            SELECT Id, Source_Publication_Number__c, Newspaper_Publication__c
            FROM CPO_Newspaper_Publication_Document__c
            WHERE Case__c = :primaryCaseId
            AND Source_Publication_Number__c != NULL
            AND Newspaper_Publication__c = NULL
        ]) {
            String key = normalizeOrderKey(document.Source_Publication_Number__c);
            if (key == null || !publicationIdByNumber.containsKey(key)) {
                continue;
            }
            updates.add(new CPO_Newspaper_Publication_Document__c(
                Id = document.Id,
                Newspaper_Publication__c = publicationIdByNumber.get(key)
            ));
        }

        updateRecords(updates, 'CPO publication documents');
    }

    // ========================================================================
    // HELPERS
    // ========================================================================

    private static void updateRecords(List<SObject> records, String description) {
        if (records.isEmpty()) {
            return;
        }
        Database.SaveResult[] saveResults = Database.update(records, false);
        for (Database.SaveResult saveResult : saveResults) {
            if (saveResult.isSuccess()) {
                continue;
            }
            for (Database.Error error : saveResult.getErrors()) {
                Logger.error('Error updating ' + description + ': ' + error.getMessage());
                Logger.setScenario('InboundForm_CPOHandler.updateRecords');
            }
        }
        Logger.saveLog();
    }

    private static List<SObject> getRecords(
            Map<String, List<SObject>> insertedRecords,
            String objectType) {

        List<SObject> records = insertedRecords.get(objectType);
        return records == null ? new List<SObject>() : records;
    }

    private static Id getFirstRecordId(
            Map<String, List<SObject>> insertedRecords,
            String objectType) {

        for (SObject record : getRecords(insertedRecords, objectType)) {
            if (record.Id != null) {
                return record.Id;
            }
        }
        return null;
    }

    /**
     * Normalise a display order / publication number to a plain integer string
     * so "0", "0.0" and 0 all compare equal.
     */
    private static String normalizeOrderKey(String rawValue) {
        if (String.isBlank(rawValue)) {
            return null;
        }
        try {
            return String.valueOf(Decimal.valueOf(rawValue.trim()).intValue());
        } catch (Exception e) {
            return rawValue.trim();
        }
    }

    private static String toStringValue(Object value) {
        return value == null ? null : String.valueOf(value);
    }

    private static Integer toInteger(Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof Integer) {
            return (Integer) value;
        }
        if (value instanceof Decimal) {
            return ((Decimal) value).intValue();
        }
        try {
            return Decimal.valueOf(String.valueOf(value).trim()).intValue();
        } catch (Exception e) {
            return null;
        }
    }

    private static Decimal toDecimal(Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof Decimal) {
            return (Decimal) value;
        }
        if (value instanceof Integer) {
            return Decimal.valueOf((Integer) value);
        }
        try {
            return Decimal.valueOf(String.valueOf(value).trim());
        } catch (Exception e) {
            return null;
        }
    }

    private static Date toDate(Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof Date) {
            return (Date) value;
        }
        try {
            return Date.valueOf(String.valueOf(value).trim().substring(0, 10));
        } catch (Exception e) {
            return null;
        }
    }
}
