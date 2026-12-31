/**
 * Applies AWS ADDITIONAL_PAYMENT_RESPONSE events (SYEIA-2465) to the matching additional payment request, and
 * BACS_PAYMENT_EVENT events (BACS auto-reconciliation) whose invoice number belongs to an additional payment request.
 *
 * Runs without sharing because the AWS integration user can see but not edit additional payment requests: they are
 * owned by the Case Officer who raised them, and the integration user has View All, not Modify All, on Payment__c.
 * The request is matched exactly on Submission_Key__c (our paymentRequestId = AWS salesforceRequestId) and must
 * belong to the Case with the payload's applicationId. Only payment fields on that one request are changed; the
 * Case and the application fee payment are never updated, and nothing is sent back to AWS.
 *
 * Status transitions:
 *   Additional payment requested -> Processing additional payment (BACS chosen)
 *   Additional payment requested / Processing additional payment -> PAID (BACS reconciled, or card paid)
 * A PAID request is never changed again. A response for a withdrawn request leaves it unchanged; a payment that was
 * actually received is flagged on the inbound request (Partial Success) for investigation.
 * Each of the status changes above sends one bell notification to the assigned Case Officer (SYEIA-2466).
 */
public without sharing class AdditionalPaymentResponseHandler {
    public static final String EVENT_TYPE = 'ADDITIONAL_PAYMENT_RESPONSE';
    public static final String BACS_EVENT_TYPE = 'BACS_PAYMENT_EVENT';
    public static final String INVESTIGATE_PREFIX = 'INVESTIGATE: ';
    private static final String SCENARIO = 'AdditionalPaymentResponseHandler.handle';
    private static final String BACS_SCENARIO = 'AdditionalPaymentResponseHandler.handleBacsPayment';
    private static final String UK_TIME_ZONE = 'Europe/London';
    public static final String NOTIFICATION_TYPE = 'Additional_Payment_Update_Notification';
    public static final String NOTIFICATION_TITLE_PREFIX = 'Payment information updated: ';
    public static final String NOTIFICATION_BODY = 'The payment information has been updated. Please check the Case for full details.';

    public class SentNotification {
        public Id recipientId;
        public Id targetId;
        public String title;
        public String body;
    }

    @TestVisible
    private static List<SentNotification> sentNotifications = new List<SentNotification>();

    private static final Map<String, String> STATUS_BY_PAYMENT_STATUS = new Map<String, String>{
        'processing additional payment' => AdditionalPaymentService.STATUS_PROCESSING,
        'paid' => AdditionalPaymentService.STATUS_PAID
    };
    private static final Map<String, String> METHOD_BY_PAYMENT_METHOD = new Map<String, String>{
        'bacs' => AdditionalPaymentService.PAYMENT_METHOD_BACS,
        'card' => AdditionalPaymentService.PAYMENT_METHOD_CARD
    };

    public static void handle(InboundForm_JSONParser parser, InboundForm_Processor.ProcessingResult result) {
        result.formType = EVENT_TYPE;
        try {
            apply(parser, result);
        } catch (Exception e) {
            result.addError('Additional payment response failed: ' + e.getMessage());
            Logger.error('Additional payment response failed: ' + e.getTypeName() + ': ' + e.getMessage());
        }
        Logger.setScenario(SCENARIO);
        Logger.saveLog();
    }

    private static void apply(InboundForm_JSONParser parser, InboundForm_Processor.ProcessingResult result) {
        String paymentRequestId = parser.getString('salesforceRequestId');
        String applicationId = parser.getString('applicationId');
        String rawStatus = parser.getString('payment.paymentStatus');
        String rawMethod = parser.getString('payment.paymentMethod');
        String newStatus = String.isBlank(rawStatus)
            ? null
            : STATUS_BY_PAYMENT_STATUS.get(rawStatus.trim().toLowerCase());
        String method = String.isBlank(rawMethod) ? null : METHOD_BY_PAYMENT_METHOD.get(rawMethod.trim().toLowerCase());

        if (String.isBlank(paymentRequestId) || String.isBlank(applicationId)) {
            result.addError('salesforceRequestId and applicationId are required on ' + EVENT_TYPE);
            return;
        }
        if (newStatus == null || method == null) {
            result.addError(
                'Unsupported paymentStatus "' +
                    rawStatus +
                    '" or paymentMethod "' +
                    rawMethod +
                    '" for salesforceRequestId=' +
                    paymentRequestId
            );
            return;
        }
        // Card payments are only reported once they have succeeded
        if (
            method == AdditionalPaymentService.PAYMENT_METHOD_CARD &&
            newStatus != AdditionalPaymentService.STATUS_PAID
        ) {
            result.addError('Card payments can only be reported as Paid. salesforceRequestId=' + paymentRequestId);
            return;
        }

        // FOR UPDATE serialises this with a concurrent withdrawal of the same request
        List<Payment__c> payments = [
            SELECT Id, Status__c, Case__c, Case__r.AWS_Application_Id__c
            FROM Payment__c
            WHERE
                Submission_Key__c = :paymentRequestId
                AND Payment_Type__c = :AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL
            LIMIT 1
            FOR UPDATE
        ];
        if (payments.isEmpty()) {
            result.addError('No additional payment request found for salesforceRequestId=' + paymentRequestId);
            return;
        }
        Payment__c payment = payments[0];
        if (payment.Case__r?.AWS_Application_Id__c != applicationId) {
            result.addError(
                'applicationId ' +
                    applicationId +
                    ' does not match the Case of additional payment request ' +
                    payment.Id +
                    ' (salesforceRequestId=' +
                    paymentRequestId +
                    ')'
            );
            return;
        }

        String reference =
            'paymentRequestId=' +
            paymentRequestId +
            ', paymentId=' +
            payment.Id +
            ', caseId=' +
            payment.Case__c;

        Payment__c changes = new Payment__c(Id = payment.Id, Status__c = newStatus, Payment_Method__c = method);
        String invoiceReference = parser.getString('payment.invoiceReference');
        if (String.isNotBlank(invoiceReference)) {
            changes.Invoice_Reference__c = invoiceReference;
        }
        String invoiceDocumentId = parser.getString('payment.invoiceDocumentId');
        if (String.isNotBlank(invoiceDocumentId)) {
            changes.Invoice_Document_Id__c = invoiceDocumentId;
        }
        if (method == AdditionalPaymentService.PAYMENT_METHOD_BACS) {
            String transactionNumber = parser.getString('payment.proofOfPayment.transactionNumber');
            if (String.isNotBlank(transactionNumber)) {
                changes.Transaction_Number__c = transactionNumber;
            }
            String proofOfPayment = buildProofOfPayment(parser);
            if (proofOfPayment != null) {
                changes.Proof_Of_Payment__c = proofOfPayment;
            }
        }
        if (newStatus == AdditionalPaymentService.STATUS_PAID) {
            changes.Amount_Received__c = parseAmount(parser.getString('payment.amountReceived'));
            changes.Date_Received__c = toUkDate(parser.getDateTime('payment.dateReceived'));
        }
        applyChanges(
            payment,
            changes,
            rawStatus,
            reference,
            ', paymentMethod=' +
                method +
                ', amountReceived=' +
                parser.getString('payment.amountReceived') +
                ', dateReceived=' +
                parser.getString('payment.dateReceived'),
            result
        );
    }

    /**
     * Applies an AWS BACS_PAYMENT_EVENT (BACS auto-reconciliation) to an additional payment request. The event has no
     * salesforceRequestId, so the request is matched on its invoice reference (saved from the earlier
     * ADDITIONAL_PAYMENT_RESPONSE) within the Case with the payload's applicationId.
     * Returns false when no additional payment request has that invoice reference, so the caller can carry on
     * treating the event as an application fee payment.
     * Only the status and Amount Received / Date Received are recorded. bacsReference and paymentVariance have no
     * fields yet and are logged.
     */
    public static Boolean handleBacsPayment(
        InboundForm_JSONParser parser,
        InboundForm_Processor.ProcessingResult result
    ) {
        String applicationId = parser.getString('applicationId');
        String invoiceNumber = parser.getString('invoiceNumber');
        if (String.isBlank(invoiceNumber)) {
            invoiceNumber = parser.getString('payment.paymentReference');
        }
        if (String.isBlank(applicationId) || String.isBlank(invoiceNumber)) {
            return false;
        }
        // FOR UPDATE serialises this with a concurrent withdrawal or response for the same request
        List<Payment__c> payments = [
            SELECT Id, Status__c, Case__c
            FROM Payment__c
            WHERE
                Invoice_Reference__c = :invoiceNumber
                AND Payment_Type__c = :AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL
                AND Case__r.AWS_Application_Id__c = :applicationId
            LIMIT 2
            FOR UPDATE
        ];
        if (payments.isEmpty()) {
            return false;
        }

        result.formType = BACS_EVENT_TYPE;
        try {
            String reference =
                'invoiceNumber=' +
                invoiceNumber +
                ', paymentId=' +
                payments[0].Id +
                ', caseId=' +
                payments[0].Case__c;
            String rawStatus = parser.getString('payment.status');
            Decimal amount = parser.getDecimal('payment.amount');
            Datetime receivedAt = parser.getDateTime('payment.receivedAt');
            String details =
                ', amount=' +
                amount +
                ', receivedAt=' +
                parser.getString('payment.receivedAt') +
                ', bacsReference=' +
                parser.getString('payment.bacsReference') +
                ', varianceType=' +
                parser.getString('paymentVariance.varianceType') +
                ', expectedAmount=' +
                parser.getString('paymentVariance.expectedAmount') +
                ', receivedAmount=' +
                parser.getString('paymentVariance.receivedAmount');

            if (payments.size() > 1) {
                result.addError('More than one additional payment request has this invoice reference. ' + reference);
            } else if (String.isBlank(rawStatus) || !'paid'.equalsIgnoreCase(rawStatus.trim())) {
                result.addError('Unsupported BACS payment status "' + rawStatus + '". ' + reference);
            } else if (amount == null || receivedAt == null) {
                result.addError(
                    'payment.amount and payment.receivedAt are required on ' + BACS_EVENT_TYPE + '. ' + reference
                );
            } else {
                Payment__c changes = new Payment__c(
                    Id = payments[0].Id,
                    Status__c = AdditionalPaymentService.STATUS_PAID,
                    Payment_Method__c = AdditionalPaymentService.PAYMENT_METHOD_BACS,
                    // AWS sends the amount in pence
                    Amount_Received__c = amount.divide(100, 2),
                    Date_Received__c = toUkDate(receivedAt)
                );
                Logger.info('BACS payment received for additional payment request' + details + '. ' + reference);
                applyChanges(payments[0], changes, rawStatus, reference, ', paymentMethod=BACS' + details, result);
            }
        } catch (Exception e) {
            result.addError('BACS payment for additional payment request failed: ' + e.getMessage());
            Logger.error(
                'BACS payment for additional payment request failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
        }
        Logger.setScenario(BACS_SCENARIO);
        Logger.saveLog();
        return true;
    }

    // Shared status rules for every AWS update to an additional payment request
    private static void applyChanges(
        Payment__c payment,
        Payment__c changes,
        String rawStatus,
        String reference,
        String receivedDetails,
        InboundForm_Processor.ProcessingResult result
    ) {
        String newStatus = changes.Status__c;
        if (payment.Status__c == AdditionalPaymentService.STATUS_WITHDRAWN) {
            if (newStatus == AdditionalPaymentService.STATUS_PAID) {
                String message =
                    INVESTIGATE_PREFIX +
                    'Payment received for a withdrawn additional payment request. ' +
                    reference +
                    receivedDetails;
                result.addWarning(message);
                Logger.error(message);
            } else {
                Logger.warn(
                    'Response ignored for a withdrawn additional payment request (' + rawStatus + '). ' + reference
                );
            }
            return;
        }
        if (payment.Status__c == AdditionalPaymentService.STATUS_PAID) {
            Logger.info(
                'Response ignored: additional payment request is already Paid (' + rawStatus + '). ' + reference
            );
            return;
        }
        if (
            payment.Status__c != AdditionalPaymentService.STATUS_REQUESTED &&
            payment.Status__c != AdditionalPaymentService.STATUS_PROCESSING
        ) {
            result.addError(
                'Additional payment request has unexpected status "' + payment.Status__c + '". ' + reference
            );
            return;
        }

        update changes;
        Logger.info(
            'Additional payment request updated to ' + newStatus + ' (' + changes.Payment_Method__c + '). ' + reference
        );

        // SYEIA-2466: only a real status change notifies, so repeat or late events never notify twice
        if (payment.Status__c != newStatus) {
            notifyCaseOfficer(payment.Case__c, reference);
        }
    }

    /**
     * Bell notification to the Case Officer the Case is assigned to (Case__c.OwnerId, as used by the case
     * assignment notifications). No one is notified while the Case is owned by a queue or by an inactive user.
     * A failure to notify is logged and never undoes the payment update. No email is sent.
     */
    private static void notifyCaseOfficer(Id caseId, String reference) {
        try {
            Case__c caseRecord = [SELECT Name, OwnerId FROM Case__c WHERE Id = :caseId];
            if (caseRecord.OwnerId == null || caseRecord.OwnerId.getSObjectType() != User.SObjectType) {
                Logger.info('No payment notification sent: the Case is not assigned to a Case Officer. ' + reference);
                return;
            }
            List<User> owners = [SELECT Id FROM User WHERE Id = :caseRecord.OwnerId AND IsActive = TRUE];
            List<CustomNotificationType> types = [
                SELECT Id
                FROM CustomNotificationType
                WHERE DeveloperName = :NOTIFICATION_TYPE
                LIMIT 1
            ];
            if (owners.isEmpty() || types.isEmpty()) {
                Logger.warn(
                    'No payment notification sent: ' +
                        (owners.isEmpty() ? 'the Case owner is inactive. ' : 'notification type missing. ') +
                        reference
                );
                return;
            }
            Messaging.CustomNotification notification = new Messaging.CustomNotification();
            notification.setNotificationTypeId(types[0].Id);
            notification.setTitle(NOTIFICATION_TITLE_PREFIX + caseRecord.Name);
            notification.setBody(NOTIFICATION_BODY);
            notification.setTargetId(caseId);
            notification.send(new Set<String>{ caseRecord.OwnerId });

            SentNotification sent = new SentNotification();
            sent.recipientId = caseRecord.OwnerId;
            sent.targetId = caseId;
            sent.title = NOTIFICATION_TITLE_PREFIX + caseRecord.Name;
            sent.body = NOTIFICATION_BODY;
            sentNotifications.add(sent);
        } catch (Exception e) {
            Logger.error('Payment notification failed: ' + e.getTypeName() + ': ' + e.getMessage() + '. ' + reference);
        }
    }

    @TestVisible
    private static String buildProofOfPayment(InboundForm_JSONParser parser) {
        List<AdditionalPaymentService.ProofOfPaymentDocument> documents = new List<AdditionalPaymentService.ProofOfPaymentDocument>();
        for (Map<String, Object> item : parser.getObjectList('payment.proofOfPayment.documents')) {
            // AWS has sent the document id as fileId, file_id and documentId; the download endpoint takes this id
            Object fileId = firstPresent(item, new List<String>{ 'documentId', 'fileId', 'file_id' });
            if (fileId == null || String.isBlank(String.valueOf(fileId))) {
                continue;
            }
            AdditionalPaymentService.ProofOfPaymentDocument document = new AdditionalPaymentService.ProofOfPaymentDocument();
            document.fileId = String.valueOf(fileId);
            document.title = item.get('title') == null ? document.fileId : String.valueOf(item.get('title'));
            documents.add(document);
        }
        return documents.isEmpty() ? null : JSON.serialize(documents);
    }

    private static Object firstPresent(Map<String, Object> item, List<String> keys) {
        for (String key : keys) {
            Object value = item.get(key);
            if (value != null && String.isNotBlank(String.valueOf(value))) {
                return value;
            }
        }
        return null;
    }

    // Amounts arrive as text such as "£1,250.00"
    @TestVisible
    private static Decimal parseAmount(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        String digits = value.replaceAll('[^0-9.\\-]', '');
        return String.isBlank(digits) ? null : Decimal.valueOf(digits).setScale(2);
    }

    @TestVisible
    private static Date toUkDate(Datetime value) {
        return value == null ? null : Date.valueOf(value.format('yyyy-MM-dd', UK_TIME_ZONE));
    }
}
