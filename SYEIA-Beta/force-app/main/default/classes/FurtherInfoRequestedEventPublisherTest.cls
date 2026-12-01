@IsTest
private class FurtherInfoRequestedEventPublisherTest {

    private static final String NWL_CASE_NAME = 'NWL00001';
    private static final String S37_CASE_NAME = 'S3700001';
    private static final String NWL_AWS_ID    = 'AWS-NWL-001';
    private static final String S37_AWS_ID    = 'AWS-S37-001';

    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();
        insert new List<Case__c>{
            new Case__c(Name = NWL_CASE_NAME, AWS_Application_Id__c = NWL_AWS_ID),
            new Case__c(Name = S37_CASE_NAME, AWS_Application_Id__c = S37_AWS_ID)
        };
        CaseTriggerHelper.enableProcessing();
    }

    private static Id caseId(String awsId) {
        return [SELECT Id FROM Case__c WHERE AWS_Application_Id__c = :awsId LIMIT 1].Id;
    }

    private static Further_Information_Requested__c fir(Id caseId, String recipient, String message) {
        return new Further_Information_Requested__c(
            Case__c                                   = caseId,
            FIR_to_Applicant_or_Landowner__c          = recipient,
            Additional_Information_Required__c        = message,
            Further_Information_Requested_Deadline__c = Date.today().addDays(14)
        );
    }

    private static Map<String, Object> payloadOf(Further_Information_Request_Event__e evt) {
        return (Map<String, Object>) JSON.deserializeUntyped(evt.Payload__c);
    }

    // ------------------------------------------------------------------
    // Guard clauses
    // ------------------------------------------------------------------
    @IsTest
    static void testNullRecordsPublishesNothing() {
        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(null, null);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size());
    }

    @IsTest
    static void testEmptyRecordsPublishesNothing() {
        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(new List<Further_Information_Requested__c>(), null);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size());
    }

    // ------------------------------------------------------------------
    // Event fields by application type
    // ------------------------------------------------------------------
    @IsTest
    static void testNwlApplicationSetsRecipientType() {
        Id nwlCaseId = caseId(NWL_AWS_ID);

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ fir(nwlCaseId, 'Applicant', 'Please send the map') },
            null
        );
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size());
        Further_Information_Request_Event__e evt = FurtherInfoRequestedEventPublisher.publishedEvents[0];

        Assert.areEqual(NWL_AWS_ID, evt.AWS_Application_Id__c);
        Assert.areEqual(String.valueOf(nwlCaseId), evt.Case__c);
        Assert.areEqual('NWL', evt.Type_of_Application__c);
        Assert.areEqual('Applicant', evt.Recipient_Type__c);

        Map<String, Object> payload = payloadOf(evt);
        Assert.areEqual('Please send the map', payload.get('message'));
        Assert.isTrue(payload.containsKey('requestId'));
        Assert.isTrue(payload.containsKey('firId'), 'Payload should always contain firId');
        Assert.isNull(payload.get('firId'), 'Unsaved record has no Id, so firId is null');
        Assert.isFalse(payload.containsKey('responseDueDate'), 'responseDueDate is no longer sent');
        Assert.isTrue(payload.containsKey('FIR_Requested_Deadline'),
            'Insert always sends FIR_Requested_Deadline');
        Assert.areEqual(String.valueOf(Date.today().addDays(14)), payload.get('FIR_Requested_Deadline'));
    }

    @IsTest
    static void testS37ApplicationDoesNotSetRecipientType() {
        Id s37CaseId = caseId(S37_AWS_ID);

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ fir(s37CaseId, 'Applicant', 'S37 info') },
            null
        );
        Test.stopTest();

        Further_Information_Request_Event__e evt = FurtherInfoRequestedEventPublisher.publishedEvents[0];
        Assert.areEqual('S37', evt.Type_of_Application__c);
        Assert.areEqual(S37_AWS_ID, evt.AWS_Application_Id__c);
        Assert.isNull(evt.Recipient_Type__c, 'S37 events must not carry a recipient type');
    }

    @IsTest
    static void testRecordWithoutCase() {
        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ fir(null, 'Applicant', 'No case') },
            null
        );
        Test.stopTest();

        Further_Information_Request_Event__e evt = FurtherInfoRequestedEventPublisher.publishedEvents[0];
        Assert.isNull(evt.AWS_Application_Id__c);
        Assert.isNull(evt.Case__c);
        Assert.isNull(evt.Type_of_Application__c);
        Assert.isNull(evt.Recipient_Type__c);
    }

    @IsTest
    static void testOldMapWithoutMatchingRecordIsTreatedAsInsert() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Landowner', 'Updated request');

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ rec },
            new Map<Id, Further_Information_Requested__c>()
        );
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'No old record found, so it publishes like an insert');
        Assert.areEqual('Landowner', FurtherInfoRequestedEventPublisher.publishedEvents[0].Recipient_Type__c);
    }

    // ------------------------------------------------------------------
    // firId and FIR_Requested_Deadline: real records through the trigger
    // ------------------------------------------------------------------
    @IsTest
    static void testFirIdIncludedOnInsert() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Insert test');

        Test.startTest();
        insert rec;   // after insert trigger publishes the event
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size());
        Map<String, Object> payload = payloadOf(FurtherInfoRequestedEventPublisher.publishedEvents[0]);
        Assert.areEqual(String.valueOf(rec.Id), payload.get('firId'),
            'Insert event should carry the new FIR Id');
    }

    @IsTest
    static void testInsertIncludesFirRequestedDeadline() {
        Id nwlCaseId = caseId(NWL_AWS_ID);

        Test.startTest();
        insert fir(nwlCaseId, 'Applicant', 'New request');
        Test.stopTest();

        Map<String, Object> payload = payloadOf(FurtherInfoRequestedEventPublisher.publishedEvents[0]);
        Assert.isTrue(payload.containsKey('FIR_Requested_Deadline'),
            'Insert should always send the deadline');
        Assert.areEqual(String.valueOf(Date.today().addDays(14)), payload.get('FIR_Requested_Deadline'));
        Assert.isFalse(payload.containsKey('responseDueDate'), 'responseDueDate is no longer sent');
    }

    @IsTest
    static void testDeadlineChangePublishesEvent() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Deadline test');
        insert rec;

        // Ignore the event from the insert; only check the update
        FurtherInfoRequestedEventPublisher.publishedEvents.clear();
        Date newDeadline = Date.today().addDays(30);

        Test.startTest();
        rec.Further_Information_Requested_Deadline__c = newDeadline;
        update rec;
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size());
        Map<String, Object> payload = payloadOf(FurtherInfoRequestedEventPublisher.publishedEvents[0]);
        Assert.areEqual(String.valueOf(rec.Id), payload.get('firId'),
            'Update event should carry the same FIR Id');
        Assert.areEqual(String.valueOf(newDeadline), payload.get('FIR_Requested_Deadline'));
        Assert.isFalse(payload.containsKey('responseDueDate'), 'responseDueDate is no longer sent');
    }

    @IsTest
    static void testUpdateWithoutDeadlineChangePublishesNothing() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Before');
        insert rec;

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Additional_Information_Required__c = 'After';   // deadline unchanged
        update rec;
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Update without a deadline change should not publish');
    }

    @IsTest
    static void testDeadlineClearedSendsNullFirRequestedDeadline() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Clear deadline');
        insert rec;

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Further_Information_Requested_Deadline__c = null;   // deadline removed
        update rec;
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Clearing the deadline is a change, so it publishes');
        Map<String, Object> payload = payloadOf(FurtherInfoRequestedEventPublisher.publishedEvents[0]);
        Assert.isTrue(payload.containsKey('FIR_Requested_Deadline'));
        Assert.isNull(payload.get('FIR_Requested_Deadline'));
    }

    // ------------------------------------------------------------------
    // Bulk and failure handling
    // ------------------------------------------------------------------
    @IsTest
    static void testBulkMixedApplications() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Id s37CaseId = caseId(S37_AWS_ID);

        List<Further_Information_Requested__c> recs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 200; i++) {
            recs.add(fir(Math.mod(i, 2) == 0 ? nwlCaseId : s37CaseId, 'Applicant', 'Msg ' + i));
        }

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(recs, null);
        Test.stopTest();

        Assert.areEqual(200, FurtherInfoRequestedEventPublisher.publishedEvents.size());
    }

    @IsTest
    static void testBulkUpdateOnlyPublishesChangedDeadlines() {
        Id nwlCaseId = caseId(NWL_AWS_ID);

        List<Further_Information_Requested__c> recs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 10; i++) {
            recs.add(fir(nwlCaseId, 'Applicant', 'Msg ' + i));
        }
        insert recs;

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        // Change the deadline on half, only the message on the other half
        for (Integer i = 0; i < recs.size(); i++) {
            if (Math.mod(i, 2) == 0) {
                recs[i].Further_Information_Requested_Deadline__c = Date.today().addDays(40);
            } else {
                recs[i].Additional_Information_Required__c = 'Message only ' + i;
            }
        }

        Test.startTest();
        update recs;
        Test.stopTest();

        Assert.areEqual(5, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Only records with a changed deadline should publish');
    }

    @IsTest
    static void testPublishFailureIsHandled() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        String tooLong = 'X'.repeat(300);

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ fir(nwlCaseId, tooLong, 'Will fail') },
            null
        );
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size());
    }

    // ------------------------------------------------------------------
    // shouldPublish
    // ------------------------------------------------------------------
    @IsTest
    static void testShouldPublishOnInsert() {
        Further_Information_Requested__c rec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1)
        );
        Assert.isTrue(FurtherInfoRequestedEventPublisher.shouldPublish(rec, null),
            'Insert (no old record) should always publish');
    }

    @IsTest
    static void testShouldPublishWhenDeadlineChanged() {
        Further_Information_Requested__c oldRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1)
        );
        Further_Information_Requested__c newRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 15)
        );
        Assert.isTrue(FurtherInfoRequestedEventPublisher.shouldPublish(newRec, oldRec));
    }

    @IsTest
    static void testShouldNotPublishWhenDeadlineUnchanged() {
        Further_Information_Requested__c oldRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1),
            Additional_Information_Required__c = 'Before'
        );
        Further_Information_Requested__c newRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1),
            Additional_Information_Required__c = 'After'
        );
        Assert.isFalse(FurtherInfoRequestedEventPublisher.shouldPublish(newRec, oldRec));
    }

    // ------------------------------------------------------------------
    // buildPayload
    // ------------------------------------------------------------------
    @IsTest
    static void testBuildPayloadWithNullValues() {
        Further_Information_Requested__c rec = new Further_Information_Requested__c();

        String json = FurtherInfoRequestedEventPublisher.buildPayload(rec);
        Map<String, Object> payload = (Map<String, Object>) System.JSON.deserializeUntyped(json);

        Assert.isTrue(payload.containsKey('firId'));
        Assert.isTrue(payload.containsKey('requestId'));
        Assert.isTrue(payload.containsKey('message'));
        Assert.isTrue(payload.containsKey('FIR_Requested_Deadline'));
        Assert.isFalse(payload.containsKey('responseDueDate'));
        Assert.isNull(payload.get('firId'));
        Assert.isNull(payload.get('message'));
        Assert.isNull(payload.get('FIR_Requested_Deadline'));
    }

    @IsTest
    static void testBuildPayloadWithDeadline() {
        Further_Information_Requested__c rec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 15),
            Additional_Information_Required__c = 'Send plans'
        );

        String json = FurtherInfoRequestedEventPublisher.buildPayload(rec);
        Map<String, Object> payload = (Map<String, Object>) System.JSON.deserializeUntyped(json);

        Assert.areEqual('2026-12-15', payload.get('FIR_Requested_Deadline'));
        Assert.areEqual('Send plans', payload.get('message'));
    }
}