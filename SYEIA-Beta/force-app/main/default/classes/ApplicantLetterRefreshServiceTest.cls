@IsTest
private class ApplicantLetterRefreshServiceTest {
    private static final String NW06 = 'NW06_Acknowledgement_letter_Applicant';
    private static final String TOKEN_MAP = '{"App_Name":"Case.DNO__r.Representative__r.Name","VAR_App_Email":"Case.DNO__r.Representative__r.Email__c","DNO_Address_Line1":"DnoAddress.Address_Line1__c","DNO_Address_Postcode":"DnoAddress.Postcode__c"}';

    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();
        Id nwlType = Schema.SObjectType.Case__c.getRecordTypeInfosByDeveloperName()
            .get('Necessary_Wayleaves')
            .getRecordTypeId();
        Case__c caseRecord = new Case__c(
            Name = 'NWL02483',
            RecordTypeId = nwlType,
            Case_Type__c = 'Necessary Wayleaves',
            Status__c = 'New',
            AWS_Application_Id__c = 'APP-2483'
        );
        insert caseRecord;
        Party__c applicant = new Party__c(
            Name = 'Original Applicant',
            Case__c = caseRecord.Id,
            Email__c = 'original@example.com',
            RecordTypeId = Schema.SObjectType.Party__c.getRecordTypeInfosByDeveloperName()
                .get('Individual')
                .getRecordTypeId()
        );
        insert applicant;
        Party__c organisation = new Party__c(
            Name = 'NGED',
            Case__c = caseRecord.Id,
            Representative__c = applicant.Id,
            Party_Type__c = 'DNO',
            RecordTypeId = Schema.SObjectType.Party__c.getRecordTypeInfosByDeveloperName()
                .get('Organisation')
                .getRecordTypeId()
        );
        insert organisation;
        insert new Address__c(Party__c = organisation.Id, Address_Line1__c = '1 Old Road', Postcode__c = 'OL1 1AA');
        update new Case__c(Id = caseRecord.Id, DNO__c = organisation.Id);
        // Stands in for the NW06 DocGen template file
        insert new ContentVersion(
            Title = 'NW06 template',
            PathOnClient = 'NW06.docx',
            VersionData = Blob.valueOf('template')
        );
        CaseTriggerHelper.enableProcessing();
    }

    // ----- helpers ---------------------------------------------------------------------------------

    private static Case__c getCase() {
        return [SELECT Id, DNO__c, DNO__r.Representative__c FROM Case__c WHERE Name = 'NWL02483'];
    }

    private static Id templateVersionId() {
        return [SELECT Id FROM ContentVersion WHERE Title = 'NW06 template'].Id;
    }

    private static void configure(Boolean nw06Active) {
        Letter_Refresh_Setting__mdt setting = new Letter_Refresh_Setting__mdt(
            Template_Name__c = NW06,
            Active__c = nw06Active,
            Applicant_Token_Map__c = TOKEN_MAP
        );
        ApplicantLetterRefreshService.settingsOverride = new List<Letter_Refresh_Setting__mdt>{ setting };
        ApplicantLetterRefreshService.templateNameByVersionIdOverride = new Map<String, String>{
            String.valueOf(templateVersionId()) => NW06
        };
    }

    // Generates an NW06 letter whose merge data was captured at capturedAt; returns the output ContentVersion Id
    private static Id generateLetter(Datetime capturedAt) {
        DocumentGenerationProcess process = startGeneration(capturedAt);
        return completeGeneration(process.Id, 'v1');
    }

    private static DocumentGenerationProcess startGeneration(Datetime capturedAt) {
        DocGen_DocumentGenerationWrapper.DocumentGenerationRequest request = new DocGen_DocumentGenerationWrapper.DocumentGenerationRequest();
        request.templateContentVersionId = templateVersionId();
        request.documentTitle = 'NW06. Acknowledgement letter - Applicant -NWL02483';
        request.referenceObject = getCase().Id;
        request.tokenData = '{"DESNZ_Reference":"NWL02483","App_Name":"Original Applicant","VAR_App_Email":"original@example.com","DNO_Address_Line1":"1 Old Road","DNO_Address_Postcode":"OL1 1AA"}';
        DocumentGenerationProcess process = DocGen_DocumentGenerationWrapper.buildProcess(request);
        insert process;
        Test.setCreatedDate(process.Id, capturedAt);
        return process;
    }

    // Simulates the DocGen service: creates the output file on the Case and marks the process Success
    private static Id completeGeneration(Id processId, String content) {
        ContentVersion output = new ContentVersion(
            Title = 'NW06 output',
            PathOnClient = 'NW06.pdf',
            VersionData = Blob.valueOf(content),
            FirstPublishLocationId = getCase().Id
        );
        insert output;
        update new DocumentGenerationProcess(Id = processId, Status = 'Success', ResponseText = output.Id);
        return output.Id;
    }

    private static void reassign(String newName, Datetime reassignedOn) {
        Case__c caseRecord = getCase();
        update new List<Party__c>{
            new Party__c(
                Id = caseRecord.DNO__r.Representative__c,
                Name = newName,
                Email__c = 'new@example.com',
                Applicant_Reassigned_On__c = reassignedOn
            ),
            new Party__c(Id = caseRecord.DNO__c, Applicant_Reassigned_On__c = reassignedOn)
        };
        update new Address__c(
            Id = [SELECT Id FROM Address__c WHERE Party__c = :caseRecord.DNO__c]
            .Id,
            Address_Line1__c = '2 New Road',
            Postcode__c = 'NE2 2BB'
        );
    }

    private static List<DocumentGenerationProcess> refreshes() {
        return [
            SELECT Id, Status, TokenData, Regenerates_Content_Document_Id__c, CreatedDate
            FROM DocumentGenerationProcess
            WHERE Regenerates_Content_Document_Id__c != NULL
            ORDER BY CreatedDate ASC, Id ASC
        ];
    }

    private static Id documentId(Id versionId) {
        return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :versionId].ContentDocumentId;
    }

    private static List<ContentVersion> versions(Id documentId) {
        return [
            SELECT
                Id,
                IsLatest,
                VersionData,
                ReasonForChange,
                Letter_Status__c,
                Letter_Token_Data__c,
                Pending_Regeneration_Id__c
            FROM ContentVersion
            WHERE ContentDocumentId = :documentId
            ORDER BY CreatedDate ASC, Id ASC
        ];
    }

    private static Boolean blocked(Id versionId) {
        return ApplicantLetterRefreshService.sendBlockReason(getCase().Id, new Set<Id>{ versionId }) != null;
    }

    // ----- tests -----------------------------------------------------------------------------------

    @IsTest
    static void generatedNw06LetterIsStampedDraftAndOtherTemplatesAreNot() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));

        ContentVersion letter = [
            SELECT
                Letter_Status__c,
                Letter_Template__c,
                Letter_Template_Version_Id__c,
                Letter_Token_Data__c,
                Letter_Data_Captured_At__c
            FROM ContentVersion
            WHERE Id = :letterId
        ];
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_DRAFT, letter.Letter_Status__c);
        Assert.areEqual(NW06, letter.Letter_Template__c);
        Assert.areEqual(String.valueOf(templateVersionId()), letter.Letter_Template_Version_Id__c);
        Assert.isTrue(letter.Letter_Token_Data__c.contains('Original Applicant'));
        Assert.isNotNull(letter.Letter_Data_Captured_At__c);

        configure(false);
        Id otherId = generateLetter(Datetime.now().addHours(-2));
        Assert.isNull(
            [SELECT Letter_Status__c FROM ContentVersion WHERE Id = :otherId].Letter_Status__c,
            'Inactive templates are not tracked'
        );
        Assert.isFalse(blocked(otherId), 'Untracked letters are not restricted');
    }

    @IsTest
    static void draftIsBlockedStraightAfterReassignmentEvenWithoutTheEvent() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        Assert.isFalse(blocked(letterId), 'A current draft can be sent');

        reassign('New Applicant', Datetime.now().addHours(-1));

        Assert.isTrue(blocked(letterId), 'Merge data captured before the reassignment must not be sent');
        Assert.isTrue(refreshes().isEmpty(), 'Blocking does not depend on the event having run');
    }

    @IsTest
    static void unsentDraftIsRegeneratedAsNewVersionOfTheSameFile() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        Id documentId = documentId(letterId);
        reassign('New Applicant', Datetime.now().addHours(-1));

        Test.startTest();
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });
        List<DocumentGenerationProcess> started = refreshes();
        Assert.areEqual(1, started.size());
        Assert.areEqual(documentId, started[0].Regenerates_Content_Document_Id__c);
        Map<String, Object> tokens = (Map<String, Object>) JSON.deserializeUntyped(started[0].TokenData);
        Assert.areEqual('New Applicant', tokens.get('App_Name'));
        Assert.areEqual('new@example.com', tokens.get('VAR_App_Email'));
        Assert.areEqual('2 New Road', tokens.get('DNO_Address_Line1'));
        Assert.areEqual('NWL02483', tokens.get('DESNZ_Reference'), 'Other merge fields are kept');
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_REFRESHING, versions(documentId)[0].Letter_Status__c);
        Assert.isTrue(blocked(letterId), 'Blocked while refreshing');

        completeGeneration(started[0].Id, 'v2');
        Test.stopTest();

        List<ContentVersion> history = versions(documentId);
        Assert.areEqual(2, history.size(), 'Refreshed as a new version of the same file');
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_SUPERSEDED, history[0].Letter_Status__c);
        Assert.isTrue(history[1].IsLatest);
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_DRAFT, history[1].Letter_Status__c);
        Assert.areEqual('v2', history[1].VersionData.toString());
        Assert.areEqual(ApplicantLetterRefreshService.REASON_FOR_CHANGE, history[1].ReasonForChange);
        Assert.isTrue(history[1].Letter_Token_Data__c.contains('New Applicant'));
        Assert.areEqual(
            0,
            [SELECT COUNT() FROM ContentVersion WHERE Title = 'NW06 output' AND ContentDocumentId != :documentId],
            'Temporary output removed'
        );
        Assert.isFalse(blocked(history[1].Id), 'The refreshed version can be sent');
        Assert.isTrue(blocked(history[0].Id), 'The superseded version cannot');
    }

    @IsTest
    static void sentLetterIsNeverRegenerated() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        Email_Tracking__c tracking = new Email_Tracking__c(Related_Case__c = getCase().Id);
        insert tracking;
        LetterSentRecorder.Request request = new LetterSentRecorder.Request();
        request.emailTrackingId = tracking.Id;
        request.contentVersionIds = letterId;
        LetterSentRecorder.record(new List<LetterSentRecorder.Request>{ request });

        Email_Tracking__c recorded = [
            SELECT Sent_Content_Version_Ids__c, Sent_Content_Document_Ids__c
            FROM Email_Tracking__c
            WHERE Id = :tracking.Id
        ];
        Assert.areEqual(String.valueOf(letterId), recorded.Sent_Content_Version_Ids__c);
        Assert.areEqual(String.valueOf(documentId(letterId)), recorded.Sent_Content_Document_Ids__c);
        Assert.areEqual(
            ApplicantLetterRefreshService.STATUS_SENT,
            [SELECT Letter_Status__c FROM ContentVersion WHERE Id = :letterId].Letter_Status__c
        );

        reassign('New Applicant', Datetime.now().addHours(-1));
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });

        Assert.isTrue(refreshes().isEmpty(), 'Sent letters are not regenerated');
        Assert.areEqual(1, versions(documentId(letterId)).size());
        Assert.areEqual(
            ApplicantLetterRefreshService.STATUS_SENT,
            [SELECT Letter_Status__c FROM ContentVersion WHERE Id = :letterId].Letter_Status__c
        );
    }

    @IsTest
    static void letterRecordedAsSentOnTrackingIsProtectedEvenIfItsStatusWasNotUpdated() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        insert new Email_Tracking__c(
            Related_Case__c = getCase().Id,
            Sent_Content_Document_Ids__c = documentId(letterId)
        );
        reassign('New Applicant', Datetime.now().addHours(-1));

        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });

        Assert.isTrue(refreshes().isEmpty());
        Assert.areEqual(
            ApplicantLetterRefreshService.STATUS_DRAFT,
            [SELECT Letter_Status__c FROM ContentVersion WHERE Id = :letterId].Letter_Status__c
        );
    }

    @IsTest
    static void manuallyAmendedLetterIsNotOverwrittenAndCannotBypassTheBlock() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        Id documentId = documentId(letterId);
        ContentVersion manual = new ContentVersion(
            ContentDocumentId = documentId,
            PathOnClient = 'NW06 edited.pdf',
            VersionData = Blob.valueOf('edited')
        );
        insert manual;
        Assert.isFalse(blocked(manual.Id), 'A manual edit made before any reassignment can be sent');

        reassign('New Applicant', Datetime.now().addHours(-1));
        Assert.isTrue(blocked(manual.Id), 'Blank status on the latest version does not bypass the block');

        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });

        Assert.isTrue(refreshes().isEmpty(), 'Manual versions are not overwritten');
        List<ContentVersion> history = versions(documentId);
        Assert.areEqual(2, history.size());
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_NEEDS_REVIEW, history[1].Letter_Status__c);
        Assert.isTrue(blocked(manual.Id));
    }

    @IsTest
    static void failedRegenerationKeepsTheLetterBlocked() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        reassign('New Applicant', Datetime.now().addHours(-1));
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });

        update new DocumentGenerationProcess(Id = refreshes()[0].Id, Status = 'Failure');

        ContentVersion letter = [
            SELECT Letter_Status__c, Pending_Regeneration_Id__c
            FROM ContentVersion
            WHERE Id = :letterId
        ];
        Assert.areEqual(ApplicantLetterRefreshService.STATUS_REFRESH_FAILED, letter.Letter_Status__c);
        Assert.isNull(letter.Pending_Regeneration_Id__c);
        Assert.areEqual(1, versions(documentId(letterId)).size(), 'The previous version is kept');
        Assert.isTrue(blocked(letterId));
    }

    @IsTest
    static void duplicateEventsAndRepeatedReassignmentsApplyOnlyTheLatestRefresh() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-3));
        Id documentId = documentId(letterId);
        reassign('Second Applicant', Datetime.now().addHours(-2));

        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });
        Assert.areEqual(1, refreshes().size(), 'A duplicate event does not start a second refresh');

        Id firstRefresh = refreshes()[0].Id;
        Test.setCreatedDate(firstRefresh, Datetime.now().addMinutes(-90));
        reassign('Third Applicant', Datetime.now().addHours(-1));
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });
        List<DocumentGenerationProcess> started = refreshes();
        Assert.areEqual(2, started.size(), 'A later reassignment starts a new refresh');

        completeGeneration(firstRefresh, 'stale');
        Assert.areEqual(1, versions(documentId).size(), 'The older refresh is ignored');

        completeGeneration(started[1].Id, 'latest');
        List<ContentVersion> history = versions(documentId);
        Assert.areEqual(2, history.size());
        Assert.areEqual('latest', history[1].VersionData.toString());
        Assert.isTrue(history[1].Letter_Token_Data__c.contains('Third Applicant'));
    }

    @IsTest
    static void generationInProgressDuringReassignmentIsRefreshedWhenItCompletes() {
        configure(true);
        DocumentGenerationProcess inProgress = startGeneration(Datetime.now().addHours(-2));
        reassign('New Applicant', Datetime.now().addHours(-1));
        ApplicantLetterRefreshService.refreshCases(new Set<Id>{ getCase().Id });
        Assert.isTrue(refreshes().isEmpty(), 'Nothing to refresh until the letter exists');

        Id letterId = completeGeneration(inProgress.Id, 'v1');

        Assert.areEqual(1, refreshes().size(), 'The outdated output is refreshed straight away');
        Assert.areEqual(
            ApplicantLetterRefreshService.STATUS_REFRESHING,
            [SELECT Letter_Status__c FROM ContentVersion WHERE Id = :letterId].Letter_Status__c
        );
        Assert.isTrue(blocked(letterId));
    }

    @IsTest
    static void eventRefreshesLettersForTheReassignedCases() {
        configure(true);
        generateLetter(Datetime.now().addHours(-2));
        reassign('New Applicant', Datetime.now().addHours(-1));

        Test.startTest();
        ApplicantLetterRefreshService.publishForCases(new Set<Id>{ getCase().Id });
        Test.stopTest();

        Assert.areEqual(1, refreshes().size());
    }

    @IsTest
    static void validatorReportsBlockedLettersAndRecorderNeverFails() {
        configure(true);
        Id letterId = generateLetter(Datetime.now().addHours(-2));
        reassign('New Applicant', Datetime.now().addHours(-1));

        LetterSendValidator.Request request = new LetterSendValidator.Request();
        request.caseId = getCase().Id;
        request.contentVersionIds = letterId + ',';
        LetterSendValidator.Result result = LetterSendValidator.validate(
            new List<LetterSendValidator.Request>{ request }
        )[0];
        Assert.isTrue(result.isBlocked);
        Assert.isTrue(result.message.contains('cannot be sent'), result.message);

        request.contentVersionIds = 'not-an-id';
        Assert.isTrue(
            LetterSendValidator.validate(new List<LetterSendValidator.Request>{ request })[0].isBlocked,
            'Fails safe'
        );

        LetterSentRecorder.Request recorded = new LetterSentRecorder.Request();
        recorded.emailTrackingId = getCase().Id; // wrong type: logged, not thrown
        recorded.contentVersionIds = letterId;
        LetterSentRecorder.record(new List<LetterSentRecorder.Request>{ recorded });
    }

    @IsTest
    static void triggerHandlersImplementTheFrameworkAndNeverFailTheEvent() {
        List<SObject> events = new List<SObject>{ new Applicant_Letters_Refresh__e(Case_Ids__c = 'not-an-id') };
        List<TriggerHandler> handlers = new List<TriggerHandler>{
            new ApplicantLettersRefreshTriggerHandler(true, 1),
            new DocumentGenerationProcessTriggerHandler(true, 1)
        };
        for (TriggerHandler handler : handlers) {
            handler.beforeInsert(events);
            handler.beforeUpdate(events, events, null, null);
            handler.beforeDelete(events, null);
            handler.afterDelete(events, null);
            handler.afterUndelete(events, null);
        }
        handlers[0].afterUpdate(events, events, null, null);
        handlers[1].afterInsert(events, null);

        handlers[0].afterInsert(events, null);
        Assert.isTrue(refreshes().isEmpty(), 'An unreadable event is logged, not thrown');
    }

    @IsTest
    static void parsesDocGenResponses() {
        Id versionId = templateVersionId();
        Assert.areEqual(versionId, ApplicantLetterRefreshService.outputVersionId(versionId));
        Assert.areEqual(
            versionId,
            ApplicantLetterRefreshService.outputVersionId('{"pdfContentVersionId":"' + versionId + '"}')
        );
        Assert.areEqual(
            versionId,
            ApplicantLetterRefreshService.outputVersionId('{"docContentVersionId":"' + versionId + '"}')
        );
        Assert.isNull(ApplicantLetterRefreshService.outputVersionId('{"jobId":"x"}'));
        Assert.isNull(ApplicantLetterRefreshService.outputVersionId(getCase().Id));
        Assert.isNull(ApplicantLetterRefreshService.templateVersionId('not json'));
    }
}
