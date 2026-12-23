/**
 * Raises and reads additional payment requests (Payment__c records with Payment_Type__c = 'Additional payment').
 * Additional payment requests never update the Case or its application fee payment (Case__c.Payment__c).
 */
public with sharing class AdditionalPaymentService {
    public static final String PAYMENT_TYPE_ADDITIONAL = 'Additional payment';
    public static final String STATUS_REQUESTED = 'Additional payment requested';
    public static final String STATUS_WITHDRAWN = 'Request withdrawn';
    public static final Integer WITHDRAWAL_REASON_MAX_LENGTH = 131072;
    public static final String WITHDRAWAL_REASON_REQUIRED_MESSAGE = 'Enter a reason for withdrawing this request';
    public static final String WITHDRAW_NOT_AUTHORISED_MESSAGE = 'You do not have permission to withdraw additional payment requests.';
    public static final String CANNOT_WITHDRAW_MESSAGE = 'This additional payment request can no longer be withdrawn because its payment status has changed.';
    public static final String WITHDRAW_NO_ACCESS_MESSAGE = 'You do not have access to withdraw this additional payment request.';
    public static final String STATUS_PROCESSING = 'Processing additional payment';
    public static final String STATUS_PAID = 'PAID';
    public static final String PAYMENT_METHOD_BACS = 'BACS';
    public static final String PAYMENT_METHOD_CARD = 'Card';
    // The PAID picklist label stays as it is (shared with the application fee); additional payments show "Paid"
    public static final Map<String, String> STATUS_DISPLAY_OVERRIDES = new Map<String, String>{ STATUS_PAID => 'Paid' };
    public static final String DOCUMENT_NOT_FOUND_MESSAGE = 'The document could not be found.';
    public static final String DOCUMENT_DOWNLOAD_FAILED_MESSAGE = 'The document could not be downloaded. Try again later.';
    public static final Integer DESCRIPTION_MAX_LENGTH = 255;
    public static final Integer SUBMISSION_KEY_MAX_LENGTH = 64;
    public static final Set<String> BLOCKED_CASE_STATUSES = new Set<String>{ 'Withdrawn', 'Archived', 'Invalid' };
    public static final Set<String> SUPPORTED_CASE_TYPES = new Set<String>{ 'Necessary Wayleaves', 'Section 37' };
    public static final String REQUEST_PERMISSION = 'Request_Additional_Payment';
    public static final String VIEW_PERMISSION = 'View_Additional_Payments';
    public static final String NOT_AUTHORISED_MESSAGE = 'You do not have permission to request additional payments.';

    public class ServiceException extends Exception {
    }

    public class RequestContext {
        @AuraEnabled
        public Boolean isAuthorised;
        @AuraEnabled
        public Boolean isAvailable;
        @AuraEnabled
        public String caseStatus;
        @AuraEnabled
        public String applicantEmail;
    }

    public class SubmissionResult {
        @AuraEnabled
        public Id paymentId;
        @AuraEnabled
        public Boolean alreadySubmitted;
    }

    public class AdditionalPaymentRequest {
        @AuraEnabled
        public Id id;
        @AuraEnabled
        public Integer requestNumber;
        @AuraEnabled
        public String applicantEmail;
        @AuraEnabled
        public Decimal amount;
        @AuraEnabled
        public String description;
        @AuraEnabled
        public Date requestedDate;
        @AuraEnabled
        public String status;
        @AuraEnabled
        public String withdrawalReason;
        @AuraEnabled
        public Boolean isWithdrawn;
        // True only while the status is still requested and the user holds the request permission
        @AuraEnabled
        public Boolean canWithdraw;
        // Payment details from the AWS ADDITIONAL_PAYMENT_RESPONSE (SYEIA-2465)
        @AuraEnabled
        public Boolean hasPaymentResponse;
        @AuraEnabled
        public Boolean isBacs;
        @AuraEnabled
        public Boolean isPaid;
        @AuraEnabled
        public String paymentMethod;
        @AuraEnabled
        public String transactionNumber;
        @AuraEnabled
        public String invoiceReference;
        @AuraEnabled
        public String invoiceDocumentId;
        @AuraEnabled
        public List<ProofOfPaymentDocument> proofOfPayment;
        @AuraEnabled
        public Decimal amountReceived;
        @AuraEnabled
        public Date dateReceived;
    }

    public class ProofOfPaymentDocument {
        @AuraEnabled
        public String title;
        @AuraEnabled
        public String fileId;
    }

    public interface DocumentUrlProvider {
        String getDownloadUrl(String applicationId, String documentId);
    }

    // Reuses the existing AWS document download (as used for invoices)
    private class FileControllerDocumentUrlProvider implements DocumentUrlProvider {
        public String getDownloadUrl(String applicationId, String documentId) {
            return FileController.getDocumentDownloadUrl(applicationId, documentId);
        }
    }

    @TestVisible
    private static DocumentUrlProvider documentUrlProvider = new FileControllerDocumentUrlProvider();

    // Case Officers and Decision Managers (PS_Additional_Payment_Request) hold this permission
    public static Boolean hasPermission() {
        return FeatureManagement.checkPermission(REQUEST_PERMISSION);
    }

    // Requesters plus read-only PINS/PEDW users (PS_Additional_Payment_Read) hold this permission
    public static Boolean hasViewPermission() {
        return FeatureManagement.checkPermission(VIEW_PERMISSION);
    }

    public static RequestContext getRequestContext(Id caseId) {
        RequestContext context = new RequestContext();
        context.isAuthorised = hasPermission();
        if (!context.isAuthorised) {
            context.isAvailable = false;
            return context;
        }
        Case__c caseRecord = getCase(caseId);
        context.caseStatus = caseRecord.Status__c;
        context.isAvailable = !BLOCKED_CASE_STATUSES.contains(caseRecord.Status__c);
        context.applicantEmail = getApplicantEmail(caseRecord);
        return context;
    }

    public static SubmissionResult submit(Id caseId, Decimal amount, String description, String submissionKey) {
        // Checked before any query, save or publish, so an unauthorised user can never create or send a request
        if (!hasPermission()) {
            throw new ServiceException(NOT_AUTHORISED_MESSAGE);
        }
        if (String.isBlank(submissionKey) || submissionKey.length() > SUBMISSION_KEY_MAX_LENGTH) {
            throw new ServiceException('The request could not be sent. Close this window and try again.');
        }

        // A retry of an already-saved submission returns the existing request instead of sending it again
        SubmissionResult existing = findExistingSubmission(caseId, submissionKey);
        if (existing != null) {
            return existing;
        }

        Case__c caseRecord = getCase(caseId);
        if (BLOCKED_CASE_STATUSES.contains(caseRecord.Status__c)) {
            throw new ServiceException(
                'An additional payment request cannot be raised at this stage of the Case. ' +
                    'This functionality is not available when the Case is in ' +
                    caseRecord.Status__c +
                    ' status.'
            );
        }
        if (!SUPPORTED_CASE_TYPES.contains(caseRecord.Case_Type__c)) {
            throw new ServiceException('Additional payment requests are not available for this type of Case.');
        }

        String trimmedDescription = description == null ? null : description.trim();
        if (amount == null || String.isBlank(trimmedDescription)) {
            throw new ServiceException('You must complete every field before you can continue.');
        }
        if (amount <= 0 || amount.scale() > 2) {
            throw new ServiceException('Enter an amount greater than 0 with no more than 2 decimal places.');
        }
        if (trimmedDescription.length() > DESCRIPTION_MAX_LENGTH) {
            throw new ServiceException(
                'The invoice description must be ' + DESCRIPTION_MAX_LENGTH + ' characters or fewer.'
            );
        }

        String applicantEmail = getApplicantEmail(caseRecord);
        if (String.isBlank(applicantEmail)) {
            throw new ServiceException('There is no applicant contact email on this Case.');
        }

        Payment__c payment = new Payment__c(
            Case__c = caseRecord.Id,
            Payment_Type__c = PAYMENT_TYPE_ADDITIONAL,
            Status__c = STATUS_REQUESTED,
            Applicant_Contact_Email__c = applicantEmail,
            Total_Amount__c = amount,
            Description__c = trimmedDescription,
            Requested_Date__c = Date.today(),
            Submission_Key__c = submissionKey
        );

        // The event is Publish After Commit, so it is only sent to AWS if this transaction commits
        Savepoint beforeSave = Database.setSavepoint();
        try {
            Database.insert(payment, AccessLevel.USER_MODE);
        } catch (DmlException e) {
            // A concurrent submission with the same key won the race; return that one
            if (e.getDmlType(0) == StatusCode.DUPLICATE_VALUE) {
                SubmissionResult raced = findExistingSubmission(caseId, submissionKey);
                if (raced != null) {
                    return raced;
                }
            }
            logError('Additional payment request not saved for Case ' + caseRecord.Id + ': ' + e.getMessage());
            throw new ServiceException('The additional payment request could not be saved. Try again.');
        }

        AdditionalPaymentGateway.Request request = new AdditionalPaymentGateway.Request();
        request.paymentId = payment.Id;
        request.caseId = caseRecord.Id;
        request.caseType = caseRecord.Case_Type__c;
        request.awsApplicationId = caseRecord.AWS_Application_Id__c;
        request.applicantEmail = applicantEmail;
        request.amount = amount;
        request.description = trimmedDescription;
        request.requestedDate = payment.Requested_Date__c;
        request.status = payment.Status__c;
        request.submissionKey = submissionKey;
        request.createdById = UserInfo.getUserId();
        request.createdDate = [SELECT CreatedDate FROM Payment__c WHERE Id = :payment.Id].CreatedDate;

        try {
            AdditionalPaymentGateway.getSender().send(request);
        } catch (Exception e) {
            // Not queued for AWS: undo the save so nothing is recorded as requested
            Database.rollback(beforeSave);
            logError(
                'Additional payment request not queued for AWS, payment rolled back. Case ' +
                    caseRecord.Id +
                    ', paymentRequestId=' +
                    submissionKey +
                    ': ' +
                    e.getMessage()
            );
            throw new ServiceException('The additional payment request could not be sent. Try again later.');
        }

        SubmissionResult result = new SubmissionResult();
        result.paymentId = payment.Id;
        result.alreadySubmitted = false;
        return result;
    }

    public static List<AdditionalPaymentRequest> getRequests(Id caseId) {
        List<AdditionalPaymentRequest> requests = new List<AdditionalPaymentRequest>();
        // Users without the view permission see nothing rather than an error
        if (caseId == null || !hasViewPermission()) {
            return requests;
        }
        Boolean canRequest = hasPermission();
        Map<String, String> statusLabels = getStatusLabels();
        Integer requestNumber = 0;
        for (Payment__c payment : [
            SELECT
                Id,
                Applicant_Contact_Email__c,
                Total_Amount__c,
                Description__c,
                Requested_Date__c,
                Status__c,
                Withdrawal_Reason__c,
                Payment_Method__c,
                Transaction_Number__c,
                Invoice_Reference__c,
                Invoice_Document_Id__c,
                Proof_Of_Payment__c,
                Amount_Received__c,
                Date_Received__c
            FROM Payment__c
            WHERE Case__c = :caseId AND Payment_Type__c = :PAYMENT_TYPE_ADDITIONAL
            WITH USER_MODE
            ORDER BY CreatedDate ASC, Id ASC
        ]) {
            requestNumber++;
            AdditionalPaymentRequest request = new AdditionalPaymentRequest();
            request.id = payment.Id;
            request.requestNumber = requestNumber;
            request.applicantEmail = payment.Applicant_Contact_Email__c;
            request.amount = payment.Total_Amount__c;
            request.description = payment.Description__c;
            request.requestedDate = payment.Requested_Date__c;
            if (STATUS_DISPLAY_OVERRIDES.containsKey(payment.Status__c)) {
                request.status = STATUS_DISPLAY_OVERRIDES.get(payment.Status__c);
            } else {
                request.status = statusLabels.containsKey(payment.Status__c)
                    ? statusLabels.get(payment.Status__c)
                    : payment.Status__c;
            }
            request.isWithdrawn = payment.Status__c == STATUS_WITHDRAWN;
            request.withdrawalReason = request.isWithdrawn ? payment.Withdrawal_Reason__c : null;
            request.canWithdraw = canRequest && payment.Status__c == STATUS_REQUESTED;
            request.hasPaymentResponse = String.isNotBlank(payment.Payment_Method__c);
            request.isBacs = payment.Payment_Method__c == PAYMENT_METHOD_BACS;
            request.isPaid = payment.Status__c == STATUS_PAID;
            request.paymentMethod = payment.Payment_Method__c;
            request.transactionNumber = payment.Transaction_Number__c;
            request.invoiceReference = payment.Invoice_Reference__c;
            request.invoiceDocumentId = payment.Invoice_Document_Id__c;
            request.proofOfPayment = parseProofOfPayment(payment.Proof_Of_Payment__c);
            request.amountReceived = payment.Amount_Received__c;
            request.dateReceived = payment.Date_Received__c;
            requests.add(request);
        }
        return requests;
    }

    /**
     * Returns a download URL for a document stored on one additional payment request (its invoice or a proof of
     * payment file). Only document ids saved on that request can be downloaded, and the request is read in user
     * mode, so users can only download documents for requests they can see.
     */
    public static String getDocumentDownloadUrl(Id caseId, Id paymentId, String documentId) {
        if (!hasViewPermission()) {
            throw new ServiceException('You do not have permission to view additional payments.');
        }
        if (caseId == null || paymentId == null || String.isBlank(documentId)) {
            throw new ServiceException(DOCUMENT_NOT_FOUND_MESSAGE);
        }
        List<Payment__c> payments;
        try {
            payments = [
                SELECT Invoice_Document_Id__c, Proof_Of_Payment__c, Case__r.AWS_Application_Id__c
                FROM Payment__c
                WHERE Id = :paymentId AND Case__c = :caseId AND Payment_Type__c = :PAYMENT_TYPE_ADDITIONAL
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (QueryException e) {
            throw new ServiceException(DOCUMENT_NOT_FOUND_MESSAGE);
        }
        if (payments.isEmpty()) {
            throw new ServiceException(DOCUMENT_NOT_FOUND_MESSAGE);
        }
        Payment__c payment = payments[0];
        Set<String> allowedIds = new Set<String>();
        if (String.isNotBlank(payment.Invoice_Document_Id__c)) {
            allowedIds.add(payment.Invoice_Document_Id__c);
        }
        for (ProofOfPaymentDocument document : parseProofOfPayment(payment.Proof_Of_Payment__c)) {
            allowedIds.add(document.fileId);
        }
        String applicationId = payment.Case__r?.AWS_Application_Id__c;
        if (!allowedIds.contains(documentId) || String.isBlank(applicationId)) {
            throw new ServiceException(DOCUMENT_NOT_FOUND_MESSAGE);
        }
        String url = documentUrlProvider.getDownloadUrl(applicationId, documentId);
        if (String.isBlank(url)) {
            throw new ServiceException(DOCUMENT_DOWNLOAD_FAILED_MESSAGE);
        }
        return url;
    }

    public static List<ProofOfPaymentDocument> parseProofOfPayment(String stored) {
        List<ProofOfPaymentDocument> documents = new List<ProofOfPaymentDocument>();
        if (String.isBlank(stored)) {
            return documents;
        }
        for (
            ProofOfPaymentDocument document : (List<ProofOfPaymentDocument>) JSON.deserialize(
                stored,
                List<ProofOfPaymentDocument>.class
            )
        ) {
            if (String.isNotBlank(document.fileId)) {
                documents.add(document);
            }
        }
        return documents;
    }

    /**
     * Withdraws one unpaid additional payment request. Runs entirely in user mode: the user needs the request
     * permission plus object, field and record edit access. The record is locked while its status is re-checked,
     * so a payment completed (or withdrawn by someone else) after the page loaded cannot be withdrawn. The Case is
     * never updated.
     */
    public static void withdraw(Id caseId, Id paymentId, String reason) {
        if (!hasPermission()) {
            throw new ServiceException(WITHDRAW_NOT_AUTHORISED_MESSAGE);
        }
        String trimmedReason = reason == null ? null : reason.trim();
        if (String.isBlank(trimmedReason)) {
            throw new ServiceException(WITHDRAWAL_REASON_REQUIRED_MESSAGE);
        }
        if (trimmedReason.length() > WITHDRAWAL_REASON_MAX_LENGTH) {
            throw new ServiceException(
                'The reason for withdrawing must be ' + WITHDRAWAL_REASON_MAX_LENGTH + ' characters or fewer.'
            );
        }
        if (caseId == null || paymentId == null) {
            throw new ServiceException('The additional payment request could not be found.');
        }

        Savepoint beforeSave = Database.setSavepoint();
        Payment__c payment = lockPayment(caseId, paymentId);
        if (payment.Status__c != STATUS_REQUESTED) {
            throw new ServiceException(CANNOT_WITHDRAW_MESSAGE);
        }
        // Record-level edit access comes from ownership or the role hierarchy (View All only grants read)
        if (!hasRecordEditAccess(payment.Id)) {
            throw new ServiceException(WITHDRAW_NO_ACCESS_MESSAGE);
        }

        Payment__c withdrawal = new Payment__c(
            Id = payment.Id,
            Status__c = STATUS_WITHDRAWN,
            Withdrawal_Reason__c = trimmedReason,
            Withdrawn_Date__c = Date.today()
        );
        try {
            Database.update(withdrawal, AccessLevel.USER_MODE);
        } catch (DmlException e) {
            logError(
                'Additional payment request ' + payment.Id + ' not withdrawn: ' + e.getMessage(),
                'AdditionalPaymentService.withdraw'
            );
            if (e.getDmlType(0) == StatusCode.INSUFFICIENT_ACCESS_OR_READONLY) {
                throw new ServiceException(WITHDRAW_NO_ACCESS_MESSAGE);
            }
            throw new ServiceException('The additional payment request could not be withdrawn. Try again.');
        }

        AdditionalPaymentGateway.Withdrawal event = new AdditionalPaymentGateway.Withdrawal();
        event.caseId = payment.Case__c;
        event.caseType = payment.Case__r.Case_Type__c;
        event.awsApplicationId = payment.Case__r.AWS_Application_Id__c;
        event.paymentRequestId = payment.Submission_Key__c;
        event.applicantEmail = payment.Applicant_Contact_Email__c;
        event.withdrawnDate = withdrawal.Withdrawn_Date__c;
        event.createdById = UserInfo.getUserId();
        // The time the withdrawal was saved, as 2455 sends the time the request was saved
        event.createdDate = [SELECT LastModifiedDate FROM Payment__c WHERE Id = :payment.Id].LastModifiedDate;

        try {
            AdditionalPaymentGateway.getWithdrawalSender().send(event);
        } catch (Exception e) {
            // Not queued for AWS: undo the withdrawal so Salesforce and AWS stay in step
            Database.rollback(beforeSave);
            logError(
                'Additional payment withdrawal not queued for AWS, withdrawal rolled back. Payment ' +
                    payment.Id +
                    ', paymentRequestId=' +
                    payment.Submission_Key__c +
                    ': ' +
                    e.getMessage(),
                'AdditionalPaymentService.withdraw'
            );
            throw new ServiceException('The additional payment request could not be withdrawn. Try again later.');
        }
    }

    // FOR UPDATE holds the row until this transaction ends, so concurrent status changes wait and are re-checked
    private static Payment__c lockPayment(Id caseId, Id paymentId) {
        List<Payment__c> payments;
        try {
            payments = [
                SELECT
                    Id,
                    Case__c,
                    Case__r.Case_Type__c,
                    Case__r.AWS_Application_Id__c,
                    Status__c,
                    Submission_Key__c,
                    Applicant_Contact_Email__c
                FROM Payment__c
                WHERE Id = :paymentId AND Case__c = :caseId AND Payment_Type__c = :PAYMENT_TYPE_ADDITIONAL
                WITH USER_MODE
                LIMIT 1
                FOR UPDATE
            ];
        } catch (QueryException e) {
            // USER_MODE throws when the user lacks object or field access
            throw new ServiceException(WITHDRAW_NO_ACCESS_MESSAGE);
        }
        if (payments.isEmpty()) {
            throw new ServiceException('The additional payment request could not be found.');
        }
        return payments[0];
    }

    private static Boolean hasRecordEditAccess(Id recordId) {
        List<UserRecordAccess> access = [
            SELECT RecordId, HasEditAccess
            FROM UserRecordAccess
            WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId
        ];
        return !access.isEmpty() && access[0].HasEditAccess;
    }

    private static Map<String, String> getStatusLabels() {
        Map<String, String> labels = new Map<String, String>();
        for (Schema.PicklistEntry entry : Payment__c.Status__c.getDescribe().getPicklistValues()) {
            labels.put(entry.getValue(), entry.getLabel());
        }
        return labels;
    }

    private static Case__c getCase(Id caseId) {
        List<Case__c> cases;
        try {
            cases = caseId == null
                ? new List<Case__c>()
                : [
                      SELECT Id, Status__c, Case_Type__c, AWS_Application_Id__c, DNO__r.Representative__r.Email__c
                      FROM Case__c
                      WHERE Id = :caseId
                      WITH USER_MODE
                      LIMIT 1
                  ];
        } catch (QueryException e) {
            // USER_MODE throws when the user lacks object or field access
            throw new ServiceException('You do not have access to request an additional payment on this Case.');
        }
        if (cases.isEmpty()) {
            throw new ServiceException('The Case could not be found.');
        }
        return cases[0];
    }

    // Same party as the Case's Applicant Name (Applicant_Name_Formula__c = DNO__r.Representative__r.Name)
    private static String getApplicantEmail(Case__c caseRecord) {
        return caseRecord.DNO__r?.Representative__r?.Email__c;
    }

    private static SubmissionResult findExistingSubmission(Id caseId, String submissionKey) {
        List<Payment__c> payments = [
            SELECT Id, Case__c
            FROM Payment__c
            WHERE Submission_Key__c = :submissionKey
            WITH USER_MODE
            LIMIT 1
        ];
        if (payments.isEmpty()) {
            return null;
        }
        if (payments[0].Case__c != caseId) {
            throw new ServiceException('The request could not be sent. Close this window and try again.');
        }
        SubmissionResult result = new SubmissionResult();
        result.paymentId = payments[0].Id;
        result.alreadySubmitted = true;
        return result;
    }

    private static void logError(String message) {
        logError(message, 'AdditionalPaymentService.submit');
    }

    public static void logError(String message, String scenario) {
        Logger.error(message);
        Logger.setScenario(scenario);
        Logger.saveLog();
    }
}
