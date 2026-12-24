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
        if (input == null || String.isBlank(input.contactName)) {
            throw new ObjectionException(NAME_REQUIRED);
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
