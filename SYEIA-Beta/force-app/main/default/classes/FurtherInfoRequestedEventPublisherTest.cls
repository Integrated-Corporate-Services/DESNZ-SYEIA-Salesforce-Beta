@IsTest
private class FurtherInfoRequestedEventPublisherTest {

    private static final String NWL_CASE_NAME = 'NWL00001';
    private static final String S37_CASE_NAME = 'S3700001';
    private static final String NWL_AWS_ID    = 'AWS-NWL-001';
    private static final String S37_AWS_ID    = 'AWS-S37-001';

    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();
        Database.insert(new List<Case__c>{
            new Case__c(Name = NWL_CASE_NAME, AWS_Application_Id__c = NWL_AWS_ID),
            new Case__c(Name = S37_CASE_NAME, AWS_Application_Id__c = S37_AWS_ID)
        }, AccessLevel.SYSTEM_MODE);
        CaseTriggerHelper.enableProcessing();
    }

    private static Id caseId(String awsId) {
        return [SELECT Id FROM Case__c WHERE AWS_Application_Id__c = :awsId WITH SYSTEM_MODE LIMIT 1].Id;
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
    static void testPublisherReadsCaseForUserWithoutAwsFieldAccess() {
        Profile profile = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' WITH SYSTEM_MODE LIMIT 1];
        User restrictedUser = new User(
            ProfileId = profile.Id,
            Username = 'fir.publisher.' + Crypto.getRandomLong() + '@example.com',
            LastName = 'FIR Publisher Test',
            Email = 'fir.publisher@example.com',
            Alias = 'firtest',
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Database.insert(restrictedUser, AccessLevel.SYSTEM_MODE);
        }

        Case__c application = new Case__c(
            Name = 'NWL-RESTRICTED',
            AWS_Application_Id__c = 'AWS-RESTRICTED',
            OwnerId = restrictedUser.Id
        );
        Database.insert(application, AccessLevel.SYSTEM_MODE);
        Database.insert(new Case__Share(
            ParentId = application.Id,
            UserOrGroupId = restrictedUser.Id,
            AccessLevel = 'Read',
            RowCause = Schema.Case__Share.RowCause.Manual
        ), AccessLevel.SYSTEM_MODE);

        System.runAs(restrictedUser) {
            Assert.isFalse(Schema.SObjectType.Case__c.fields.AWS_Application_Id__c.isAccessible());
            Test.startTest();
            FurtherInfoRequestedEventPublisher.publishEvents(
                new List<Further_Information_Requested__c>{ fir(application.Id, 'Applicant', 'Request') },
                null
            );
            Test.stopTest();
            Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size());
            Assert.areEqual('AWS-RESTRICTED', FurtherInfoRequestedEventPublisher.publishedEvents[0].AWS_Application_Id__c);
        }
    }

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
        Database.insert(rec, AccessLevel.SYSTEM_MODE);   // after insert trigger publishes the event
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
        Database.insert(fir(nwlCaseId, 'Applicant', 'New request'), AccessLevel.SYSTEM_MODE);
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
        Database.insert(rec, AccessLevel.SYSTEM_MODE);

        // Ignore the event from the insert; only check the update
        FurtherInfoRequestedEventPublisher.publishedEvents.clear();
        Date newDeadline = Date.today().addDays(30);

        Test.startTest();
        rec.Further_Information_Requested_Deadline__c = newDeadline;
        Database.update(rec, AccessLevel.SYSTEM_MODE);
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
        Database.insert(rec, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Additional_Information_Required__c = 'After';   // deadline unchanged
        Database.update(rec, AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Update without a deadline change should not publish');
    }

    @IsTest
    static void testDeadlineClearedSendsNullFirRequestedDeadline() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Clear deadline');
        Database.insert(rec, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Further_Information_Requested_Deadline__c = null;   // deadline removed
        Database.update(rec, AccessLevel.SYSTEM_MODE);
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
        Database.insert(recs, AccessLevel.SYSTEM_MODE);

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
        Database.update(recs, AccessLevel.SYSTEM_MODE);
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
    // Resolved requests (Date_Further_Info_Request_Resolved__c populated)
    // ------------------------------------------------------------------
    @IsTest
    static void testResolvedRecordPublishesNothingOnDirectCall() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Already resolved');
        rec.Date_Further_Info_Request_Resolved__c = Date.today();

        Test.startTest();
        FurtherInfoRequestedEventPublisher.publishEvents(
            new List<Further_Information_Requested__c>{ rec },
            null
        );
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Resolved request should not be sent to AWS');
    }

    @IsTest
    static void testInsertResolvedRecordPublishesNothing() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Resolved on insert');
        rec.Date_Further_Info_Request_Resolved__c = Date.today();

        Test.startTest();
        Database.insert(rec, AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Inserting a resolved request should not publish');
    }

    @IsTest
    static void testResolvingRecordPublishesNothing() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'To be resolved');
        Database.insert(rec, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Date_Further_Info_Request_Resolved__c = Date.today();   // resolved, deadline unchanged
        Database.update(rec, AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Resolving a request should not publish');
    }

    @IsTest
    static void testResolvedRecordWithDeadlineChangePublishesNothing() {
        Id nwlCaseId = caseId(NWL_AWS_ID);
        Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Resolve and move deadline');
        Database.insert(rec, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        rec.Date_Further_Info_Request_Resolved__c     = Date.today();
        rec.Further_Information_Requested_Deadline__c = Date.today().addDays(60);
        Database.update(rec, AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Resolved request should not publish even if the deadline changed');
    }

    @IsTest
    static void testBulkInsertSkipsResolvedRecords() {
        Id nwlCaseId = caseId(NWL_AWS_ID);

        List<Further_Information_Requested__c> recs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 10; i++) {
            Further_Information_Requested__c rec = fir(nwlCaseId, 'Applicant', 'Msg ' + i);
            if (Math.mod(i, 2) == 0) {
                rec.Date_Further_Info_Request_Resolved__c = Date.today();
            }
            recs.add(rec);
        }

        Test.startTest();
        Database.insert(recs, AccessLevel.SYSTEM_MODE);
        Test.stopTest();

        Assert.areEqual(5, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Only unresolved records should publish');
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

    @IsTest
    static void testShouldNotPublishWhenResolvedOnInsert() {
        Further_Information_Requested__c rec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 15),
            Date_Further_Info_Request_Resolved__c     = Date.newInstance(2026, 12, 2)
        );
        Assert.isFalse(FurtherInfoRequestedEventPublisher.shouldPublish(rec, null),
            'Resolved request should not publish on insert');
    }

    @IsTest
    static void testShouldNotPublishWhenResolvedAndDeadlineChanged() {
        Further_Information_Requested__c oldRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1)
        );
        Further_Information_Requested__c newRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 15),
            Date_Further_Info_Request_Resolved__c     = Date.newInstance(2026, 12, 2)
        );
        Assert.isFalse(FurtherInfoRequestedEventPublisher.shouldPublish(newRec, oldRec),
            'Resolved request should not publish even if the deadline changed');
    }

    @IsTest
    static void testShouldPublishWhenResolvedDateCleared() {
        Further_Information_Requested__c oldRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 1),
            Date_Further_Info_Request_Resolved__c     = Date.newInstance(2026, 12, 2)
        );
        Further_Information_Requested__c newRec = new Further_Information_Requested__c(
            Further_Information_Requested_Deadline__c = Date.newInstance(2026, 12, 15)
        );
        Assert.isTrue(FurtherInfoRequestedEventPublisher.shouldPublish(newRec, oldRec),
            'Reopened request with a changed deadline should publish');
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