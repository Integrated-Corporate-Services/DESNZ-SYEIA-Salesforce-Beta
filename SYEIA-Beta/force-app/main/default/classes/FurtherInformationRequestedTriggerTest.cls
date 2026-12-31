@IsTest
private class FurtherInformationRequestedTriggerTest {

    // ------------------------------------------------------------------
    // SETUP
    // Adjust the Case__c / Further_Information_Requested__c fields below
    // if your org has extra required fields or validation rules.
    // ------------------------------------------------------------------
    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();   // don't fire the status-update callout logic
        Database.insert(new Case__c(
            Name                  = 'FIR Test Application',
            AWS_Application_Id__c = 'AWS-FIR-001'
        ), AccessLevel.SYSTEM_MODE);
        CaseTriggerHelper.enableProcessing();
    }

    private static Case__c getApplication() {
        return [SELECT Id FROM Case__c WHERE AWS_Application_Id__c = 'AWS-FIR-001' WITH SYSTEM_MODE LIMIT 1];
    }

    private static Further_Information_Requested__c newFir(Id caseId, String recipient) {
        return new Further_Information_Requested__c(
            Case__c                           = caseId,      // lookup to the application
            FIR_to_Applicant_or_Landowner__c  = recipient    // 'Applicant' or 'Landowner'
        );
    }

    private static Map<String, Object> payloadAt(Integer index) {
        Further_Information_Request_Event__e evt =
            FurtherInfoRequestedEventPublisher.publishedEvents[index];
        return (Map<String, Object>) JSON.deserializeUntyped(evt.Payload__c);
    }

    private static String firIdFromEvent(Integer index) {
        return (String) payloadAt(index).get('firId');
    }

    // ------------------------------------------------------------------
    // AFTER INSERT  ->  publishEvents(Trigger.new, null)
    // ------------------------------------------------------------------
    @IsTest
    static void testAfterInsertPublishesEvents() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        fir.Further_Information_Requested_Deadline__c = Date.today().addDays(14);

        Test.startTest();
        Database.insert(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();   // deliver any published platform events
        Test.stopTest();

        Assert.areEqual(1,
            [SELECT COUNT() FROM Further_Information_Requested__c WHERE Case__c = :app.Id WITH SYSTEM_MODE],
            'FIR record should be inserted and trigger should run without errors');

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'One event should be published on insert');
        Assert.areEqual(String.valueOf(fir.Id), firIdFromEvent(0),
            'Insert event payload should contain the FIR Id');
        Assert.isTrue(payloadAt(0).containsKey('FIR_Requested_Deadline'),
            'Insert should send FIR_Requested_Deadline');
        Assert.areEqual(String.valueOf(Date.today().addDays(14)),
            payloadAt(0).get('FIR_Requested_Deadline'));
        Assert.isFalse(payloadAt(0).containsKey('responseDueDate'),
            'responseDueDate is no longer sent');
    }

    @IsTest
    static void testAfterInsertBulk() {
        Case__c app = getApplication();

        List<Further_Information_Requested__c> firs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 200; i++) {
            firs.add(newFir(app.Id, Math.mod(i, 2) == 0 ? 'Applicant' : 'Landowner'));
        }

        Test.startTest();
        Database.insert(firs, AccessLevel.SYSTEM_MODE);                    // trigger must handle a full 200-record batch
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(200,
            [SELECT COUNT() FROM Further_Information_Requested__c WHERE Case__c = :app.Id WITH SYSTEM_MODE]);
        Assert.areEqual(200, FurtherInfoRequestedEventPublisher.publishedEvents.size());

        // Every event should carry one of the inserted FIR Ids
        Set<String> insertedIds = new Set<String>();
        for (Further_Information_Requested__c f : firs) {
            insertedIds.add(String.valueOf(f.Id));
        }
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(insertedIds.contains(firIdFromEvent(i)));
        }
    }

    // ------------------------------------------------------------------
    // AFTER UPDATE  ->  publishEvents(Trigger.new, Trigger.oldMap)
    // ------------------------------------------------------------------
    @IsTest
    static void testAfterUpdatePublishesEvents() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        // Ignore the insert event; only check the update
        FurtherInfoRequestedEventPublisher.publishedEvents.clear();
        Date newDeadline = Date.today().addDays(21);

        Test.startTest();
        fir.Further_Information_Requested_Deadline__c = newDeadline;   // change deadline
        Database.update(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(1, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'One event should be published on update');
        Assert.areEqual(String.valueOf(fir.Id), firIdFromEvent(0),
            'Update event payload should contain the FIR Id');
        Assert.areEqual(String.valueOf(newDeadline), payloadAt(0).get('FIR_Requested_Deadline'),
            'Changed deadline should be sent as FIR_Requested_Deadline');
    }

    @IsTest
    static void testAfterUpdateWithoutDeadlineChangePublishesNothing() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        fir.FIR_to_Applicant_or_Landowner__c = 'Landowner';   // not the deadline
        Database.update(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Update without a deadline change should not publish');
    }

    @IsTest
    static void testAfterUpdateBulk() {
        Case__c app = getApplication();

        List<Further_Information_Requested__c> firs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 50; i++) {
            firs.add(newFir(app.Id, 'Applicant'));
        }
        Database.insert(firs, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        for (Further_Information_Requested__c f : firs) {
            f.Further_Information_Requested_Deadline__c = Date.today().addDays(21);
        }

        Test.startTest();
        Database.update(firs, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(50, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Each updated record should publish an event');
        for (Integer i = 0; i < 50; i++) {
            Assert.isTrue(payloadAt(i).containsKey('FIR_Requested_Deadline'));
        }
    }

    // ------------------------------------------------------------------
    // RESOLVED  ->  Date_Further_Info_Request_Resolved__c populated
    //               nothing is sent to AWS
    // ------------------------------------------------------------------
    @IsTest
    static void testAfterInsertResolvedPublishesNothing() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        fir.Further_Information_Requested_Deadline__c = Date.today().addDays(14);
        fir.Date_Further_Info_Request_Resolved__c     = Date.today();

        Test.startTest();
        Database.insert(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(1,
            [SELECT COUNT() FROM Further_Information_Requested__c WHERE Case__c = :app.Id WITH SYSTEM_MODE],
            'Resolved FIR record should still be inserted');
        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Inserting a resolved request should not publish');
    }

    @IsTest
    static void testAfterUpdateResolvingPublishesNothing() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        fir.Date_Further_Info_Request_Resolved__c = Date.today();   // resolve only
        Database.update(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Resolving a request should not publish');
    }

    @IsTest
    static void testAfterUpdateResolvedWithDeadlineChangePublishesNothing() {
        Case__c app = getApplication();
        Further_Information_Requested__c fir = newFir(app.Id, 'Applicant');
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        Test.startTest();
        fir.Date_Further_Info_Request_Resolved__c     = Date.today();
        fir.Further_Information_Requested_Deadline__c = Date.today().addDays(21);
        Database.update(fir, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(0, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Resolved request should not publish even if the deadline changed');
    }

    @IsTest
    static void testAfterUpdateBulkSkipsResolvedRecords() {
        Case__c app = getApplication();

        List<Further_Information_Requested__c> firs = new List<Further_Information_Requested__c>();
        for (Integer i = 0; i < 50; i++) {
            firs.add(newFir(app.Id, 'Applicant'));
        }
        Database.insert(firs, AccessLevel.SYSTEM_MODE);

        FurtherInfoRequestedEventPublisher.publishedEvents.clear();

        // All deadlines change; half the records are also resolved
        for (Integer i = 0; i < firs.size(); i++) {
            firs[i].Further_Information_Requested_Deadline__c = Date.today().addDays(21);
            if (Math.mod(i, 2) == 0) {
                firs[i].Date_Further_Info_Request_Resolved__c = Date.today();
            }
        }

        Test.startTest();
        Database.update(firs, AccessLevel.SYSTEM_MODE);
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(25, FurtherInfoRequestedEventPublisher.publishedEvents.size(),
            'Only unresolved records with a changed deadline should publish');
    }
}