/**
 * Backs the New objection modal on a case.
 *
 * The modal creates the objection and attaches the objector's documents in one
 * step. A file can only be attached to a record that already exists, and the
 * objection does not exist until the user presses Save, so the browser sends
 * the file bytes alongside the field values and this class writes both. If any
 * part fails the whole lot is rolled back, so a case never ends up with an
 * objection whose documents are missing, or documents with no objection.
 */
public with sharing class ObjectionController {
    @TestVisible
    private static final String UNEXPECTED_ERROR = 'Something went wrong. Try again, or contact your administrator if the problem continues.';
    @TestVisible
    private static final String NO_ACCESS = 'You do not have permission to add objections to this case.';
    @TestVisible
    private static final String CASE_REQUIRED = 'An objection must belong to a case.';
    @TestVisible
    private static final String NAME_REQUIRED = 'Enter the name of the person who sent the objection in.';
    @TestVisible
    private static final String EMAIL_REQUIRED = 'Enter the email address of the person who sent the objection in.';
    @TestVisible
    private static final String ADDRESS_REQUIRED = 'Enter the address of the person who sent the objection in.';
    @TestVisible
    private static final String OBJECTOR_TYPE_REQUIRED = 'Select the objector type.';
    @TestVisible
    private static final String OBJECTOR_NAME_REQUIRED = 'Enter the name of the person or organisation objecting.';
    @TestVisible
    private static final String SUMMARY_REQUIRED = 'Enter a summary of the objection.';
    @TestVisible
    private static final String SOURCE_REQUIRED = 'Select how the objection reached us.';
    @TestVisible
    private static final String DATE_REQUIRED = 'Enter the date the objection was submitted.';
    @TestVisible
    private static final String DATE_INVALID = 'Enter the date the objection was submitted as a real date.';

    /**
     * The browser sends file bytes as base64, which inflates them by about a
     * third and has to sit in the Apex heap. Anything near the limit is refused
     * with advice rather than failing with a heap error the user cannot act on.
     */
    @TestVisible
    private static Integer maxTotalBase64Chars = 3500000;
    @TestVisible
    private static final String FILES_TOO_LARGE = 'Those files are too large to upload here. Save the objection without them, then add them on its Documents tab.';

    /** One file chosen in the modal, as the browser read it. */
    public class UploadedFile {
        @AuraEnabled
        public String name { get; set; }
        @AuraEnabled
        public String base64 { get; set; }
    }

    /** The modal's fields. Dates arrive as yyyy-MM-dd so no timezone is implied. */
    public class ObjectionInput {
        @AuraEnabled
        public String contactName { get; set; }
        @AuraEnabled
        public String email { get; set; }
        @AuraEnabled
        public String address { get; set; }
        @AuraEnabled
        public String objectorType { get; set; }
        @AuraEnabled
        public String objectorName { get; set; }
        @AuraEnabled
        public String objectionSummary { get; set; }
        @AuraEnabled
        public String dateSubmitted { get; set; }
        @AuraEnabled
        public String source { get; set; }
    }

    public class ObjectionException extends Exception {
    }

    @TestVisible
    private static final String WITHDRAW_REQUIRED = 'Select whether the objection is being withdrawn.';
    @TestVisible
    private static final String WITHDRAWAL_DATE_REQUIRED = 'Enter the date the withdrawal was submitted.';
    @TestVisible
    private static final String WITHDRAWAL_DATE_FUTURE = 'The date the withdrawal was submitted cannot be in the future.';
    @TestVisible
    private static final String WITHDRAWAL_SOURCE_REQUIRED = 'Select how the withdrawal reached us.';
    @TestVisible
    private static final String ALREADY_WITHDRAWN = 'This objection has already been withdrawn.';
    @TestVisible
    private static final String OBJECTION_REQUIRED = 'A withdrawal must be recorded against an objection.';

    /** The Record withdrawal modal's fields. */
    public class WithdrawalInput {
        @AuraEnabled
        public String withdraw { get; set; }
        @AuraEnabled
        public String reason { get; set; }
        @AuraEnabled
        public String dateSubmitted { get; set; }
        @AuraEnabled
        public String source { get; set; }
    }

    /**
     * Records that an objector has withdrawn their objection (SYEIA-2971). Only
     * "Yes" withdraws; "No" changes nothing. The objection is kept and marked
     * Withdrawn rather than deleted. Returns true when a withdrawal was saved.
     */
    @AuraEnabled
    public static Boolean recordWithdrawal(Id objectionId, WithdrawalInput input) {
        try {
            return withdraw(objectionId, input);
        } catch (ObjectionException e) {
            throw toAuraException(e.getMessage());
        } catch (System.NoAccessException e) {
            throw toAuraException(NO_ACCESS);
        } catch (Exception e) {
            System.debug(
                LoggingLevel.ERROR,
                'ObjectionController.recordWithdrawal failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
            throw toAuraException(UNEXPECTED_ERROR);
        }
    }

    private static Boolean withdraw(Id objectionId, WithdrawalInput input) {
        if (objectionId == null) {
            throw new ObjectionException(OBJECTION_REQUIRED);
        }
        if (input == null || String.isBlank(input.withdraw)) {
            throw new ObjectionException(WITHDRAW_REQUIRED);
        }
        if (input.withdraw != 'Yes') {
            return false;
        }
        if (String.isBlank(input.dateSubmitted)) {
            throw new ObjectionException(WITHDRAWAL_DATE_REQUIRED);
        }
        Date submitted;
        try {
            submitted = Date.valueOf(input.dateSubmitted);
        } catch (Exception e) {
            throw new ObjectionException(DATE_INVALID);
        }
        if (submitted == null) {
            throw new ObjectionException(DATE_INVALID);
        }
        if (submitted > Date.today()) {
            throw new ObjectionException(WITHDRAWAL_DATE_FUTURE);
        }
        if (String.isBlank(input.source)) {
            throw new ObjectionException(WITHDRAWAL_SOURCE_REQUIRED);
        }

        List<Objection__c> objections = [
            SELECT Id, Status__c
            FROM Objection__c
            WHERE Id = :objectionId
            WITH USER_MODE
            LIMIT 1
        ];
        if (objections.isEmpty()) {
            throw new ObjectionException(NO_ACCESS);
        }
        if (objections[0].Status__c == 'Withdrawn') {
            throw new ObjectionException(ALREADY_WITHDRAWN);
        }

        Objection__c objection = objections[0];
        objection.Status__c = 'Withdrawn';
        objection.Withdrawn__c = 'Yes';
        objection.Withdrawal_Reason__c = String.isBlank(input.reason) ? null : input.reason.trim();
        objection.Withdrawal_Date_Submitted__c = submitted;
        objection.Withdrawal_Source__c = input.source;
        update as user objection;
        return true;
    }

    /** One file on an objection's Documents tab. */
    public class ObjectionDocument {
        @AuraEnabled
        public Id documentId { get; set; }
        @AuraEnabled
        public String title { get; set; }
        @AuraEnabled
        public String fileType { get; set; }
        @AuraEnabled
        public Datetime dateAdded { get; set; }
    }

    /**
     * Feeds the Documents tab on an objection (SYEIA-2969): every file linked to
     * it, oldest first, with its name, type and the date it was added.
     */
    @AuraEnabled(cacheable=true)
    public static List<ObjectionDocument> getDocuments(Id objectionId) {
        try {
            List<ObjectionDocument> documents = new List<ObjectionDocument>();
            for (ContentDocumentLink link : [
                SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension, ContentDocument.CreatedDate
                FROM ContentDocumentLink
                WHERE LinkedEntityId = :objectionId
                WITH USER_MODE
                ORDER BY ContentDocument.CreatedDate ASC
            ]) {
                ObjectionDocument document = new ObjectionDocument();
                document.documentId = link.ContentDocumentId;
                document.title = link.ContentDocument.Title;
                document.fileType = String.isBlank(link.ContentDocument.FileExtension)
                    ? ''
                    : link.ContentDocument.FileExtension.toUpperCase();
                document.dateAdded = link.ContentDocument.CreatedDate;
                documents.add(document);
            }
            return documents;
        } catch (Exception e) {
            // Cacheable methods cannot save logs, so only debug here
            System.debug(
                LoggingLevel.ERROR,
                'ObjectionController.getDocuments failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
            throw toAuraException(UNEXPECTED_ERROR);
        }
    }

    /**
     * Feeds the Objections tab on a case: every objection, live and withdrawn,
     * oldest first. Runs in user mode so the list only shows what the user is
     * allowed to see.
     */
    @AuraEnabled(cacheable=true)
    public static List<Objection__c> getObjections(Id caseId) {
        try {
            return [
                SELECT Id, Name, Contact_Name__c, Date_Submitted__c, Source__c, Status__c
                FROM Objection__c
                WHERE Case__c = :caseId
                WITH USER_MODE
                ORDER BY Date_Submitted__c ASC NULLS LAST, Name ASC
                LIMIT 1000
            ];
        } catch (Exception e) {
            // Cacheable methods cannot save logs, so only debug here
            System.debug(
                LoggingLevel.ERROR,
                'ObjectionController.getObjections failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
            throw toAuraException(UNEXPECTED_ERROR);
        }
    }

    @AuraEnabled
    public static Id createObjection(Id caseId, ObjectionInput input, List<UploadedFile> files) {
        try {
            return save(caseId, input, files == null ? new List<UploadedFile>() : files);
        } catch (ObjectionException e) {
            throw toAuraException(e.getMessage());
        } catch (System.NoAccessException e) {
            throw toAuraException(NO_ACCESS);
        } catch (Exception e) {
            // The detail goes to the log, never to the browser
            System.debug(
                LoggingLevel.ERROR,
                'ObjectionController.createObjection failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
            throw toAuraException(UNEXPECTED_ERROR);
        }
    }

    private static Id save(Id caseId, ObjectionInput input, List<UploadedFile> files) {
        if (caseId == null) {
            throw new ObjectionException(CASE_REQUIRED);
        }
        // Every field is mandatory (SYEIA-2968); the modal checks the same, this
        // stops anything incomplete arriving by another route
        if (input == null || String.isBlank(input.contactName)) {
            throw new ObjectionException(NAME_REQUIRED);
        }
        if (String.isBlank(input.email)) {
            throw new ObjectionException(EMAIL_REQUIRED);
        }
        if (String.isBlank(input.address)) {
            throw new ObjectionException(ADDRESS_REQUIRED);
        }
        if (String.isBlank(input.objectorType)) {
            throw new ObjectionException(OBJECTOR_TYPE_REQUIRED);
        }
        if (String.isBlank(input.objectorName)) {
            throw new ObjectionException(OBJECTOR_NAME_REQUIRED);
        }
        if (String.isBlank(input.objectionSummary)) {
            throw new ObjectionException(SUMMARY_REQUIRED);
        }
        if (String.isBlank(input.source)) {
            throw new ObjectionException(SOURCE_REQUIRED);
        }
        if (String.isBlank(input.dateSubmitted)) {
            throw new ObjectionException(DATE_REQUIRED);
        }
        Date submitted;
        try {
            submitted = Date.valueOf(input.dateSubmitted);
        } catch (Exception e) {
            throw new ObjectionException(DATE_INVALID);
        }
        if (submitted == null) {
            throw new ObjectionException(DATE_INVALID);
        }
        if (!Schema.sObjectType.Objection__c.isCreateable()) {
            throw new ObjectionException(NO_ACCESS);
        }
        assertFilesFit(files);

        Objection__c objection = new Objection__c(
            Case__c = caseId,
            Contact_Name__c = input.contactName,
            Email__c = input.email,
            Address__c = input.address,
            Objector_Type__c = input.objectorType,
            Objector_Name__c = input.objectorName,
            Objection_Summary__c = input.objectionSummary,
            Date_Submitted__c = submitted,
            Source__c = input.source,
            Status__c = 'Live',
            Supporting_Documents__c = files.isEmpty() ? 'No' : 'Yes'
        );

        Savepoint sp = Database.setSavepoint();
        try {
            insert as user objection;
            attach(objection.Id, files);
            return objection.Id;
        } catch (Exception e) {
            Database.rollback(sp);
            throw e;
        }
    }

    private static void assertFilesFit(List<UploadedFile> files) {
        Long total = 0;
        for (UploadedFile file : files) {
            if (file != null && file.base64 != null) {
                total += file.base64.length();
            }
        }
        if (total > maxTotalBase64Chars) {
            throw new ObjectionException(FILES_TOO_LARGE);
        }
    }

    /**
     * FirstPublishLocationId both stores the file and links it to the objection,
     * so the documents show on the objection's Documents tab without a separate
     * ContentDocumentLink.
     */
    private static void attach(Id objectionId, List<UploadedFile> files) {
        List<ContentVersion> versions = new List<ContentVersion>();
        for (UploadedFile file : files) {
            if (file == null || String.isBlank(file.base64)) {
                continue;
            }
            String fileName = String.isBlank(file.name) ? 'Supporting document' : file.name;
            versions.add(
                new ContentVersion(
                    Title = fileName,
                    PathOnClient = fileName,
                    VersionData = EncodingUtil.base64Decode(file.base64),
                    FirstPublishLocationId = objectionId
                )
            );
        }
        if (!versions.isEmpty()) {
            insert versions;
        }
    }

    private static AuraHandledException toAuraException(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }
}
