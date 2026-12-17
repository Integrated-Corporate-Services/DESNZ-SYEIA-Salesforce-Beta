/**
 * Sends additional payment requests and withdrawals to AWS through Salesforce Event Relay.
 *
 * EventRelaySender publishes an Additional_Payment_Event__e (Publish After Commit). The
 * Casework_Event_Channel__chn / Case_Event_Relay already used for Further Information Requests
 * forwards it to AWS EventBridge.
 *
 * Three different outcomes:
 *   1. Queued    - EventBus.publish accepted the event. send() returns normally. If it is rejected,
 *                  send() throws and the caller rolls back the Payment__c record.
 *   2. Published - after commit the event reaches the event bus. Confirmed or failed asynchronously
 *                  in AdditionalPaymentPublishCallback, which logs the paymentRequestId.
 *   3. AWS acknowledgement - not received here. Event Relay does not reply; any confirmation from AWS
 *                  must come back through a separate inbound integration (outside SYEIA-2455).
 *
 * Mappings still to be confirmed with AWS (the supplied contract is otherwise followed exactly):
 *   caseId        - Salesforce Case Id (as the FIR event sends); the sample value is ambiguous.
 *   correlationId - Payment__c.Submission_Key__c, the same value as paymentRequestId.
 *   paymentStatus - Payment__c.Status__c 'Additional payment requested' -> ADDITIONAL_PAYMENT_REQUESTED.
 *   Duplicates    - Salesforce never saves or publishes the same paymentRequestId twice, but Event Relay
 *                   delivers at least once, so AWS must de-duplicate on paymentRequestId.
 */
public with sharing class AdditionalPaymentGateway {
    public static final String EVENT_TYPE = 'ADDITIONAL_PAYMENT_REQUEST';
    public static final String SCHEMA_VERSION = '1';
    public static final String RECIPIENT_TYPE = 'APPLICANT';
    public static final String CURRENCY_CODE = 'GBP';

    public static final Map<String, String> APPLICATION_TYPE_BY_CASE_TYPE = new Map<String, String>{
        'Section 37' => 'S37',
        'Necessary Wayleaves' => 'NWL'
    };
    public static final Map<String, String> PAYMENT_STATUS_BY_STATUS = new Map<String, String>{
        'Additional payment requested' => 'ADDITIONAL_PAYMENT_REQUESTED'
    };

    public class Request {
        public Id paymentId;
        public Id caseId;
        public String caseType;
        public String awsApplicationId;
        public String applicantEmail;
        public Decimal amount;
        public String description;
        public Date requestedDate;
        public String status;
        public String submissionKey;
        public Id createdById;
        public Datetime createdDate;
    }

    public class Result {
        public String sourceEventId;
    }

    public class GatewayException extends Exception {
    }

    public interface Sender {
        Result send(Request request);
    }

    public static final String WITHDRAWN_EVENT_TYPE = 'ADDITIONAL_PAYMENT_WITHDRAWN';
    public static final String WITHDRAWN_PAYMENT_STATUS = 'REQUEST_WITHDRAWN';

    public class Withdrawal {
        public Id caseId;
        public String caseType;
        public String awsApplicationId;
        public String paymentRequestId;
        public String applicantEmail;
        public Date withdrawnDate;
        public Id createdById;
        public Datetime createdDate;
    }

    public interface WithdrawalSender {
        Result send(Withdrawal withdrawal);
    }

    @TestVisible
    private static WithdrawalSender withdrawalSenderOverride;

    public static WithdrawalSender getWithdrawalSender() {
        return withdrawalSenderOverride != null ? withdrawalSenderOverride : new EventRelayWithdrawalSender();
    }

    // Same event fields and envelope as EventRelaySender; only the event type and nested payload differ
    public class EventRelayWithdrawalSender implements WithdrawalSender {
        public Result send(Withdrawal withdrawal) {
            String sourceEventId = UUID.randomUUID().toString();
            Additional_Payment_Event__e event = (Additional_Payment_Event__e) Additional_Payment_Event__e.SObjectType.newSObject(
                null,
                true
            );
            event.Event_Type__c = WITHDRAWN_EVENT_TYPE;
            event.AWS_Application_Id__c = withdrawal.awsApplicationId;
            event.Case__c = withdrawal.caseId;
            event.Payment_Request_Id__c = withdrawal.paymentRequestId;
            // AWS requires the withdrawal correlationId to be this event's own EventUuid (requests use paymentRequestId)
            event.Payload__c = buildWithdrawalPayload(withdrawal, sourceEventId, event.EventUuid);

            AdditionalPaymentPublishCallback callback = new AdditionalPaymentPublishCallback(
                new Map<String, String>{ event.EventUuid => withdrawal.paymentRequestId }
            );
            Database.SaveResult saveResult = EventBus.publish(event, callback);
            ensureQueued(saveResult, withdrawal.paymentRequestId);
            publishedEvents.add(event);

            Result result = new Result();
            result.sourceEventId = sourceEventId;
            return result;
        }
    }

    @TestVisible
    private static String buildWithdrawalPayload(Withdrawal withdrawal, String sourceEventId, String correlationId) {
        JSONGenerator gen = JSON.createGenerator(false);
        writeEnvelopeStart(
            gen,
            sourceEventId,
            WITHDRAWN_EVENT_TYPE,
            withdrawal.awsApplicationId,
            withdrawal.caseType,
            correlationId,
            withdrawal.caseId,
            withdrawal.createdById,
            withdrawal.createdDate
        );
        writeStringOrNull(gen, 'paymentRequestId', withdrawal.paymentRequestId);
        gen.writeStringField('paymentStatus', WITHDRAWN_PAYMENT_STATUS);
        writeStringOrNull(
            gen,
            'withdrawnDate',
            withdrawal.withdrawnDate == null ? null : String.valueOf(withdrawal.withdrawnDate)
        );
        writeStringOrNull(gen, 'applicantContactEmail', withdrawal.applicantEmail);
        gen.writeEndObject();
        gen.writeEndObject();
        return gen.getAsString();
    }

    @TestVisible
    private static Sender senderOverride;

    @TestVisible
    private static List<Additional_Payment_Event__e> publishedEvents = new List<Additional_Payment_Event__e>();

    public static Sender getSender() {
        return senderOverride != null ? senderOverride : new EventRelaySender();
    }

    public class EventRelaySender implements Sender {
        public Result send(Request request) {
            String sourceEventId = UUID.randomUUID().toString();
            // newSObject(null, true) sets EventUuid before publishing, so the callback can match results to this request
            Additional_Payment_Event__e event = (Additional_Payment_Event__e) Additional_Payment_Event__e.SObjectType.newSObject(
                null,
                true
            );
            event.Event_Type__c = EVENT_TYPE;
            event.AWS_Application_Id__c = request.awsApplicationId;
            event.Case__c = request.caseId;
            event.Payment_Request_Id__c = request.submissionKey;
            event.Payload__c = buildPayload(request, sourceEventId);

            AdditionalPaymentPublishCallback callback = new AdditionalPaymentPublishCallback(
                new Map<String, String>{ event.EventUuid => request.submissionKey }
            );
            Database.SaveResult saveResult = EventBus.publish(event, callback);
            ensureQueued(saveResult, request.submissionKey);
            publishedEvents.add(event);

            Result result = new Result();
            result.sourceEventId = sourceEventId;
            return result;
        }
    }

    @TestVisible
    private static void ensureQueued(Database.SaveResult saveResult, String paymentRequestId) {
        if (saveResult.isSuccess()) {
            return;
        }
        List<String> errors = new List<String>();
        for (Database.Error error : saveResult.getErrors()) {
            errors.add(error.getStatusCode() + ': ' + error.getMessage());
        }
        throw new GatewayException(
            'Additional payment event was not queued. paymentRequestId=' +
                paymentRequestId +
                ' errors=' +
                String.join(errors, '; ')
        );
    }

    // JSONGenerator keeps the key order of the agreed contract
    @TestVisible
    private static String buildPayload(Request request, String sourceEventId) {
        JSONGenerator gen = JSON.createGenerator(false);
        writeEnvelopeStart(
            gen,
            sourceEventId,
            EVENT_TYPE,
            request.awsApplicationId,
            request.caseType,
            request.submissionKey,
            request.caseId,
            request.createdById,
            request.createdDate
        );
        writeStringOrNull(gen, 'paymentRequestId', request.submissionKey);
        gen.writeStringField('recipientType', RECIPIENT_TYPE);
        writeStringOrNull(gen, 'applicantContactEmail', request.applicantEmail);
        if (request.amount == null) {
            gen.writeNullField('amountPayable');
        } else {
            gen.writeNumberField('amountPayable', request.amount.setScale(2));
        }
        gen.writeStringField('currency', CURRENCY_CODE);
        writeStringOrNull(
            gen,
            'requestedDate',
            request.requestedDate == null ? null : String.valueOf(request.requestedDate)
        );
        writeStringOrNull(gen, 'invoiceDescription', request.description);
        writeStringOrNull(gen, 'paymentStatus', PAYMENT_STATUS_BY_STATUS.get(request.status));
        gen.writeEndObject();
        gen.writeEndObject();
        return gen.getAsString();
    }

    // Shared envelope header for every additional payment event; leaves the nested payload object open
    private static void writeEnvelopeStart(
        JSONGenerator gen,
        String sourceEventId,
        String eventType,
        String awsApplicationId,
        String caseType,
        String correlationId,
        Id caseId,
        Id createdById,
        Datetime createdDate
    ) {
        gen.writeStartObject();
        gen.writeStringField('sourceEventId', sourceEventId);
        gen.writeStringField('eventType', eventType);
        gen.writeStringField('schemaVersion', SCHEMA_VERSION);
        writeStringOrNull(gen, 'applicationId', awsApplicationId);
        writeStringOrNull(gen, 'applicationType', APPLICATION_TYPE_BY_CASE_TYPE.get(caseType));
        writeStringOrNull(gen, 'correlationId', correlationId);
        writeStringOrNull(gen, 'caseId', caseId);
        writeStringOrNull(gen, 'createdById', createdById);
        writeStringOrNull(
            gen,
            'createdDate',
            createdDate == null ? null : createdDate.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'')
        );
        gen.writeFieldName('payload');
        gen.writeStartObject();
    }

    private static void writeStringOrNull(JSONGenerator gen, String key, String value) {
        if (value == null) {
            gen.writeNullField(key);
        } else {
            gen.writeStringField(key, value);
        }
    }
}
