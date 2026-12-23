@IsTest
private class AdditionalPaymentGatewayTest {
    private static final String KEY = 'c71d9f4b-8e52-4a3f-b6d1-91e7c2a5f84e';
    private static final Id CASE_ID = Id.valueOf(Case__c.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    private static final Id USER_ID = UserInfo.getUserId();

    private static AdditionalPaymentGateway.Request buildRequest(String caseType) {
        AdditionalPaymentGateway.Request request = new AdditionalPaymentGateway.Request();
        request.caseId = CASE_ID;
        request.caseType = caseType;
        request.awsApplicationId = 'APP-UUID-1';
        request.applicantEmail = 'alex.smith@applicant.co.uk';
        request.amount = 1250;
        request.description = 'PINS hearing fee';
        request.requestedDate = Date.newInstance(2026, 9, 8);
        request.status = 'Additional payment requested';
        request.submissionKey = KEY;
        request.createdById = USER_ID;
        request.createdDate = Datetime.newInstanceGmt(2026, 9, 8, 10, 0, 0);
        return request;
    }

    @IsTest
    static void payloadMatchesAgreedContract() {
        String json = AdditionalPaymentGateway.buildPayload(buildRequest('Section 37'), 'source-event-1');

        Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(json);
        Assert.areEqual('source-event-1', envelope.get('sourceEventId'));
        Assert.areEqual('ADDITIONAL_PAYMENT_REQUEST', envelope.get('eventType'));
        Assert.areEqual('1', envelope.get('schemaVersion'));
        Assert.areEqual('APP-UUID-1', envelope.get('applicationId'));
        Assert.areEqual('S37', envelope.get('applicationType'));
        Assert.areEqual(KEY, envelope.get('correlationId'));
        Assert.areEqual(String.valueOf(CASE_ID), envelope.get('caseId'));
        Assert.areEqual(String.valueOf(USER_ID), envelope.get('createdById'));
        Assert.areEqual('2026-09-08T10:00:00.000Z', envelope.get('createdDate'));

        Map<String, Object> payload = (Map<String, Object>) envelope.get('payload');
        Assert.areEqual(KEY, payload.get('paymentRequestId'));
        Assert.areEqual('APPLICANT', payload.get('recipientType'));
        Assert.areEqual('alex.smith@applicant.co.uk', payload.get('applicantContactEmail'));
        Assert.areEqual(1250.00, (Decimal) payload.get('amountPayable'));
        Assert.areEqual('GBP', payload.get('currency'));
        Assert.areEqual('2026-09-08', payload.get('requestedDate'));
        Assert.areEqual('PINS hearing fee', payload.get('invoiceDescription'));
        Assert.areEqual('ADDITIONAL_PAYMENT_REQUESTED', payload.get('paymentStatus'));

        // Key order follows the supplied contract
        List<String> orderedKeys = new List<String>{
            'sourceEventId',
            'eventType',
            'schemaVersion',
            'applicationId',
            'applicationType',
            'correlationId',
            'caseId',
            'createdById',
            'createdDate',
            'payload',
            'paymentRequestId',
            'recipientType',
            'applicantContactEmail',
            'amountPayable',
            'currency',
            'requestedDate',
            'invoiceDescription',
            'paymentStatus'
        };
        Integer previous = -1;
        for (String key : orderedKeys) {
            Integer position = json.indexOf('"' + key + '"');
            Assert.isTrue(position > previous, key + ' is out of order: ' + json);
            previous = position;
        }
        Assert.isTrue(json.contains('"amountPayable":1250.00'), 'Amount must have 2 decimal places: ' + json);
    }

    @IsTest
    static void necessaryWayleavesMapsToNwl() {
        String json = AdditionalPaymentGateway.buildPayload(buildRequest('Necessary Wayleaves'), 'source-event-2');

        Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(json);
        Assert.areEqual('NWL', envelope.get('applicationType'));
    }

    @IsTest
    static void eventRelaySenderQueuesEventWithEnvelopeInPayload() {
        Test.startTest();
        AdditionalPaymentGateway.Result result = new AdditionalPaymentGateway.EventRelaySender()
            .send(buildRequest('Section 37'));
        Test.stopTest();

        Assert.areEqual(1, AdditionalPaymentGateway.publishedEvents.size());
        Additional_Payment_Event__e event = AdditionalPaymentGateway.publishedEvents[0];
        Assert.isNotNull(event.EventUuid, 'EventUuid must be set before publishing so callbacks can be matched');
        Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(event.Payload__c);
        Assert.areEqual(result.sourceEventId, envelope.get('sourceEventId'));
        Assert.areEqual('ADDITIONAL_PAYMENT_REQUEST', envelope.get('eventType'));
        Assert.areEqual('APP-UUID-1', envelope.get('applicationId'));
        Assert.areEqual(String.valueOf(CASE_ID), envelope.get('caseId'));
        Assert.areEqual(KEY, ((Map<String, Object>) envelope.get('payload')).get('paymentRequestId'));
    }

    private static AdditionalPaymentGateway.Withdrawal buildWithdrawal() {
        AdditionalPaymentGateway.Withdrawal withdrawal = new AdditionalPaymentGateway.Withdrawal();
        withdrawal.caseId = CASE_ID;
        withdrawal.caseType = 'Necessary Wayleaves';
        withdrawal.awsApplicationId = 'APP-UUID-1';
        withdrawal.paymentRequestId = KEY;
        withdrawal.applicantEmail = 'sagar.kumar@ics.gov.uk';
        withdrawal.withdrawnDate = Date.newInstance(2026, 12, 14);
        withdrawal.createdById = USER_ID;
        withdrawal.createdDate = Datetime.newInstanceGmt(2026, 12, 14, 10, 0, 0);
        return withdrawal;
    }

    @IsTest
    static void withdrawalPayloadUsesRequestEnvelope() {
        String json = AdditionalPaymentGateway.buildWithdrawalPayload(
            buildWithdrawal(),
            'source-event-w',
            'event-uuid-w'
        );

        Assert.areEqual(
            '{"sourceEventId":"source-event-w","eventType":"ADDITIONAL_PAYMENT_WITHDRAWN","schemaVersion":"1",' +
                '"applicationId":"APP-UUID-1","applicationType":"NWL","correlationId":"event-uuid-w",' +
                '"caseId":"' +
                CASE_ID +
                '","createdById":"' +
                USER_ID +
                '","createdDate":"2026-12-14T10:00:00.000Z",' +
                '"payload":{"paymentRequestId":"' +
                KEY +
                '","paymentStatus":"REQUEST_WITHDRAWN","withdrawnDate":"2026-12-14",' +
                '"applicantContactEmail":"sagar.kumar@ics.gov.uk"}}',
            json,
            'Same envelope as the 2455 request, with the withdrawal details nested in payload'
        );
    }

    @IsTest
    static void withdrawalSenderQueuesEventWithEnvelopeInPayload() {
        Test.startTest();
        AdditionalPaymentGateway.Result result = AdditionalPaymentGateway.getWithdrawalSender().send(buildWithdrawal());
        Test.stopTest();

        Assert.areEqual(1, AdditionalPaymentGateway.publishedEvents.size());
        Additional_Payment_Event__e event = AdditionalPaymentGateway.publishedEvents[0];
        Assert.isNotNull(event.EventUuid, 'EventUuid must be set before publishing so callbacks can be matched');
        Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(event.Payload__c);
        Assert.areEqual(result.sourceEventId, envelope.get('sourceEventId'));
        Assert.areEqual('ADDITIONAL_PAYMENT_WITHDRAWN', envelope.get('eventType'));
        Assert.areEqual('APP-UUID-1', envelope.get('applicationId'));
        Assert.areEqual(String.valueOf(CASE_ID), envelope.get('caseId'));
        Assert.areEqual(event.EventUuid, envelope.get('correlationId'), 'Withdrawal correlationId is its EventUuid');
        Assert.areNotEqual(KEY, envelope.get('correlationId'));
        Map<String, Object> payload = (Map<String, Object>) envelope.get('payload');
        Assert.areEqual(KEY, payload.get('paymentRequestId'));
        Assert.areEqual('REQUEST_WITHDRAWN', payload.get('paymentStatus'));
    }

    @IsTest
    static void requestCorrelationIdStaysPaymentRequestId() {
        new AdditionalPaymentGateway.EventRelaySender().send(buildRequest('Section 37'));

        Additional_Payment_Event__e event = AdditionalPaymentGateway.publishedEvents[0];
        Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(event.Payload__c);
        Assert.areEqual(KEY, envelope.get('correlationId'), '2455 requests keep paymentRequestId');
    }

    @IsTest
    static void rejectedPublishThrowsWithPaymentRequestId() {
        Database.SaveResult rejected = (Database.SaveResult) System.JSON.deserialize(
            '{"success":false,"errors":[{"statusCode":"UNKNOWN_EXCEPTION","message":"Event bus unavailable"}]}',
            Database.SaveResult.class
        );

        try {
            AdditionalPaymentGateway.ensureQueued(rejected, KEY);
            Assert.fail('A rejected publish must throw');
        } catch (AdditionalPaymentGateway.GatewayException e) {
            Assert.isTrue(e.getMessage().contains('paymentRequestId=' + KEY), e.getMessage());
            Assert.isTrue(e.getMessage().contains('Event bus unavailable'), e.getMessage());
        }
    }
}
