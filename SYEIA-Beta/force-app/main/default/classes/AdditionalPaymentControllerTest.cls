@IsTest
private class AdditionalPaymentControllerTest {
    private static final String SUBMISSION_KEY = 'b2f1c0de-0000-4000-8000-000000000001';

    private class CountingSender implements AdditionalPaymentGateway.Sender {
        public Integer calls = 0;
        public AdditionalPaymentGateway.Request lastRequest;
        public AdditionalPaymentGateway.Result send(AdditionalPaymentGateway.Request request) {
            calls++;
            lastRequest = request;
            AdditionalPaymentGateway.Result result = new AdditionalPaymentGateway.Result();
            result.sourceEventId = 'REF-' + calls;
            return result;
        }
    }

    // Simulates the event not being queued (EventBus.publish rejected)
    private class FailingSender implements AdditionalPaymentGateway.Sender {
        public AdditionalPaymentGateway.Result send(AdditionalPaymentGateway.Request request) {
            throw new AdditionalPaymentGateway.GatewayException('Event was not queued');
        }
    }

    private static final String OFFICER_USERNAME_PREFIX = 'additional.payment.officer@';
    // The Case Officer permission sets this feature relies on (a subset of PSG_Case_Officer_Standard_User),
    // assigned individually because a group can't be assigned while it is recalculating after a deploy
    private static final Set<String> CASE_OFFICER_PERMISSION_SETS = new Set<String>{
        'PS_Case_Create_Edit',
        'PS_Case_Management_Suite',
        'PS_Case_Read',
        'PS_Additional_Payment_Request'
    };

    @TestSetup
    static void setupData() {
        User officer;
        // Setup objects (User, PermissionSetAssignment) must be inserted apart from data to avoid mixed DML
        System.runAs(new User(Id = UserInfo.getUserId())) {
            officer = new User(
                ProfileId = [SELECT Id FROM Profile WHERE Name = 'Base Employee' LIMIT 1]
                .Id,
                Username = OFFICER_USERNAME_PREFIX + UserInfo.getOrganizationId() + '.test',
                Email = 'additional.payment.officer@example.com',
                LastName = 'Officer',
                Alias = 'apoff',
                TimeZoneSidKey = 'Europe/London',
                LocaleSidKey = 'en_GB',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );
            insert officer;
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
            for (PermissionSet permissionSet : [
                SELECT Id
                FROM PermissionSet
                WHERE Name IN :CASE_OFFICER_PERMISSION_SETS
            ]) {
                assignments.add(
                    new PermissionSetAssignment(AssigneeId = officer.Id, PermissionSetId = permissionSet.Id)
                );
            }
            Assert.areEqual(
                CASE_OFFICER_PERMISSION_SETS.size(),
                assignments.size(),
                'All Case Officer permission sets must exist'
            );
            insert assignments;
        }

        CaseTriggerHelper.disableProcessing();

        Party__c representative = new Party__c(
            Name = 'Alex Smith',
            Party_Type__c = 'Representative',
            Email__c = 'alex.smith@applicant.co.uk'
        );
        insert representative;

        Party__c dno = new Party__c(Name = 'NGED', Party_Type__c = 'DNO', Representative__c = representative.Id);
        insert dno;

        Payment__c applicationFee = new Payment__c(Status__c = 'success', Total_Amount__c = 100);
        insert applicationFee;

        Case__c nwlCase = new Case__c(
            Name = 'NWL00004',
            Case_Type__c = 'Necessary Wayleaves',
            Status__c = 'In-Progress',
            DNO__c = dno.Id,
            Payment__c = applicationFee.Id,
            AWS_Application_Id__c = 'APP-ADDPAY-001'
        );
        insert nwlCase;
        assignToOfficer(new List<Case__c>{ nwlCase }, officer.Id);

        applicationFee.Case__c = nwlCase.Id;
        update applicationFee;
    }

    // Case_Before_Save gives new cases to the New_Cases queue; Case Officers work cases assigned to them
    private static void assignToOfficer(List<Case__c> cases, Id officerId) {
        for (Case__c c : cases) {
            c.OwnerId = officerId;
        }
        update cases;
    }

    // Runs as a Case Officer: Base Employee profile with the Case Officer permission sets above
    private static User officer() {
        return [SELECT Id FROM User WHERE Username LIKE :OFFICER_USERNAME_PREFIX + '%' LIMIT 1];
    }

    private static Case__c getCase() {
        return [
            SELECT Id, Status__c, Payment__c
            FROM Case__c
            WHERE Name = 'NWL00004'
            LIMIT 1
        ];
    }

    private static CountingSender useCountingSender() {
        CountingSender sender = new CountingSender();
        AdditionalPaymentGateway.senderOverride = sender;
        return sender;
    }

    private static Integer countAdditionalPayments() {
        return [
            SELECT COUNT()
            FROM Payment__c
            WHERE Payment_Type__c = :AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL
        ];
    }

    @IsTest
    static void submitCreatesRequestWithoutChangingCaseOrApplicationFee() {
        System.runAs(officer()) {
            Case__c caseBefore = getCase();
            Payment__c feeBefore = [
                SELECT Status__c, Total_Amount__c
                FROM Payment__c
                WHERE Id = :caseBefore.Payment__c
            ];
            CountingSender sender = useCountingSender();

            Test.startTest();
            AdditionalPaymentService.SubmissionResult result = AdditionalPaymentController.submitRequest(
                caseBefore.Id,
                1250.00,
                '  PINS hearing fee  ',
                SUBMISSION_KEY
            );
            Test.stopTest();

            Payment__c request = [
                SELECT
                    Case__c,
                    Payment_Type__c,
                    Status__c,
                    Applicant_Contact_Email__c,
                    Total_Amount__c,
                    Description__c,
                    Requested_Date__c,
                    Submission_Key__c
                FROM Payment__c
                WHERE Id = :result.paymentId
            ];
            Assert.isFalse(result.alreadySubmitted);
            Assert.areEqual(1, sender.calls);
            Assert.areEqual(SUBMISSION_KEY, sender.lastRequest.submissionKey, 'Key is sent to AWS for de-duplication');
            Assert.areEqual(caseBefore.Id, request.Case__c);
            Assert.areEqual('Additional payment', request.Payment_Type__c);
            Assert.areEqual('Additional payment requested', request.Status__c);
            Assert.areEqual('alex.smith@applicant.co.uk', request.Applicant_Contact_Email__c);
            Assert.areEqual(1250.00, request.Total_Amount__c);
            Assert.areEqual('PINS hearing fee', request.Description__c);
            Assert.areEqual(Date.today(), request.Requested_Date__c);

            Case__c caseAfter = getCase();
            Payment__c feeAfter = [
                SELECT Status__c, Total_Amount__c
                FROM Payment__c
                WHERE Id = :caseBefore.Payment__c
            ];
            Assert.areEqual(caseBefore.Status__c, caseAfter.Status__c, 'Case status must not change');
            Assert.areEqual(caseBefore.Payment__c, caseAfter.Payment__c, 'Application fee link must not change');
            Assert.areEqual(feeBefore.Status__c, feeAfter.Status__c, 'Application fee payment must not change');
            Assert.areEqual(feeBefore.Total_Amount__c, feeAfter.Total_Amount__c);
        }
    }

    @IsTest
    static void duplicateSubmissionIsNotSentOrSavedTwice() {
        System.runAs(officer()) {
            Id caseId = getCase().Id;
            CountingSender sender = useCountingSender();

            Test.startTest();
            AdditionalPaymentService.SubmissionResult first = AdditionalPaymentController.submitRequest(
                caseId,
                50,
                'Fee',
                SUBMISSION_KEY
            );
            AdditionalPaymentService.SubmissionResult second = AdditionalPaymentController.submitRequest(
                caseId,
                50,
                'Fee',
                SUBMISSION_KEY
            );
            Test.stopTest();

            Assert.areEqual(1, sender.calls, 'AWS must only be called once for the same submission');
            Assert.isTrue(second.alreadySubmitted);
            Assert.areEqual(first.paymentId, second.paymentId);
            Assert.areEqual(1, countAdditionalPayments());
        }
    }

    @IsTest
    static void failedSendDoesNotSaveRequest() {
        System.runAs(officer()) {
            Id caseId = getCase().Id;
            AdditionalPaymentGateway.senderOverride = new FailingSender();

            Test.startTest();
            try {
                AdditionalPaymentController.submitRequest(caseId, 50, 'Fee', SUBMISSION_KEY);
                Assert.fail('Expected an error when AWS rejects the request');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('could not be sent'), e.getMessage());
            }
            Test.stopTest();

            Assert.areEqual(0, countAdditionalPayments());
        }
    }

    @IsTest
    static void submitQueuesAdditionalPaymentEventForAws() {
        System.runAs(officer()) {
            Id caseId = getCase().Id;

            Test.startTest();
            AdditionalPaymentService.SubmissionResult result = AdditionalPaymentController.submitRequest(
                caseId,
                1250.00,
                'PINS hearing fee',
                SUBMISSION_KEY
            );
            Test.stopTest();

            Payment__c saved = [
                SELECT Applicant_Contact_Email__c, Total_Amount__c, Description__c, Requested_Date__c
                FROM Payment__c
                WHERE Id = :result.paymentId
            ];
            Assert.areEqual(1, AdditionalPaymentGateway.publishedEvents.size(), 'One event per request');
            Additional_Payment_Request_Event__e event = AdditionalPaymentGateway.publishedEvents[0];
            Assert.areEqual(SUBMISSION_KEY, event.Payment_Request_Id__c);
            Assert.areEqual(String.valueOf(caseId), event.Case__c);
            Assert.areEqual('APP-ADDPAY-001', event.AWS_Application_Id__c);

            Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(event.Payload__c);
            Assert.areEqual('NWL', envelope.get('applicationType'));
            Map<String, Object> payload = (Map<String, Object>) envelope.get('payload');
            Assert.areEqual(saved.Applicant_Contact_Email__c, payload.get('applicantContactEmail'));
            Assert.areEqual(saved.Total_Amount__c, (Decimal) payload.get('amountPayable'));
            Assert.areEqual(saved.Description__c, payload.get('invoiceDescription'));
            Assert.areEqual(String.valueOf(saved.Requested_Date__c), payload.get('requestedDate'));
            Assert.areEqual('ADDITIONAL_PAYMENT_REQUESTED', payload.get('paymentStatus'));
        }
    }

    @IsTest
    static void blockedStatusesPreventRequests() {
        // Cases are created and assigned by the system user; the officer only works them
        User caseOfficer = officer();
        Case__c template = [
            SELECT DNO__c
            FROM Case__c
            WHERE Name = 'NWL00004'
            LIMIT 1
        ];
        List<Case__c> blockedCases = new List<Case__c>();
        for (String status : AdditionalPaymentService.BLOCKED_CASE_STATUSES) {
            blockedCases.add(
                new Case__c(
                    Name = 'BLOCKED-' + status,
                    Case_Type__c = 'Section 37',
                    Status__c = 'In-Progress',
                    DNO__c = template.DNO__c
                )
            );
        }
        CaseTriggerHelper.disableProcessing();
        insert blockedCases;
        // Move into the blocked statuses via update, as the case lock validation rules also evaluate on insert
        List<String> statuses = new List<String>(AdditionalPaymentService.BLOCKED_CASE_STATUSES);
        for (Integer i = 0; i < blockedCases.size(); i++) {
            blockedCases[i].Status__c = statuses[i];
            blockedCases[i].OwnerId = caseOfficer.Id;
        }
        update blockedCases;

        System.runAs(caseOfficer) {
            CountingSender sender = useCountingSender();

            Test.startTest();
            for (Case__c blocked : blockedCases) {
                AdditionalPaymentService.RequestContext context = AdditionalPaymentController.getRequestContext(
                    blocked.Id
                );
                Assert.isFalse(context.isAvailable, blocked.Status__c + ' must block requests');
                Assert.areEqual(blocked.Status__c, context.caseStatus);

                try {
                    AdditionalPaymentController.submitRequest(
                        blocked.Id,
                        50,
                        'Fee',
                        SUBMISSION_KEY + blocked.Status__c
                    );
                    Assert.fail('Expected ' + blocked.Status__c + ' to block submission');
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('in ' + blocked.Status__c + ' status'), e.getMessage());
                }
            }
            Test.stopTest();

            Assert.areEqual(0, sender.calls);
            Assert.areEqual(0, countAdditionalPayments());
        }
    }

    @IsTest
    static void contextReturnsApplicantEmailForEligibleCase() {
        System.runAs(officer()) {
            AdditionalPaymentService.RequestContext context = AdditionalPaymentController.getRequestContext(
                getCase().Id
            );

            Assert.isTrue(context.isAvailable);
            Assert.areEqual('alex.smith@applicant.co.uk', context.applicantEmail);
        }
    }

    @IsTest
    static void invalidInputIsRejectedBeforeSending() {
        System.runAs(officer()) {
            Id caseId = getCase().Id;
            CountingSender sender = useCountingSender();
            String tooLong = 'x'.repeat(AdditionalPaymentService.DESCRIPTION_MAX_LENGTH + 1);

            List<List<Object>> invalidInputs = new List<List<Object>>{
                new List<Object>{ null, 'Fee' },
                new List<Object>{ 50.00, '   ' },
                new List<Object>{ 0.00, 'Fee' },
                new List<Object>{ 10.555, 'Fee' },
                new List<Object>{ 50.00, tooLong }
            };
            Integer index = 0;
            for (List<Object> input : invalidInputs) {
                try {
                    AdditionalPaymentController.submitRequest(
                        caseId,
                        (Decimal) input[0],
                        (String) input[1],
                        SUBMISSION_KEY + index++
                    );
                    Assert.fail('Expected invalid input to be rejected: ' + input);
                } catch (AuraHandledException e) {
                    Assert.isNotNull(e.getMessage());
                }
            }

            Assert.areEqual(0, sender.calls);
            Assert.areEqual(0, countAdditionalPayments());
        }
    }

    @IsTest
    static void getAdditionalPaymentsReturnsOnlyAdditionalRequestsInOrder() {
        System.runAs(officer()) {
            Id caseId = getCase().Id;
            useCountingSender();
            AdditionalPaymentController.submitRequest(caseId, 10, 'First', SUBMISSION_KEY + 'a');
            AdditionalPaymentController.submitRequest(caseId, 20, 'Second', SUBMISSION_KEY + 'b');

            List<AdditionalPaymentService.AdditionalPaymentRequest> requests = AdditionalPaymentController.getAdditionalPayments(
                caseId
            );

            Assert.areEqual(2, requests.size(), 'The application fee payment must not be listed');
            Assert.areEqual(1, requests[0].requestNumber);
            Assert.areEqual('First', requests[0].description);
            Assert.areEqual(2, requests[1].requestNumber);
            Assert.areEqual('Additional payment requested', requests[1].status);
        }
    }

    @IsTest
    static void cardPaidAdditionalPaymentNeverChangesCase() {
        System.runAs(officer()) {
            Case__c caseBefore = [
                SELECT Id, Status__c, Payment__c, Application_Fee_Paid__c
                FROM Case__c
                WHERE Name = 'NWL00004'
            ];
            Payment__c additional = new Payment__c(
                Case__c = caseBefore.Id,
                Payment_Type__c = AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL,
                Status__c = AdditionalPaymentService.STATUS_REQUESTED,
                Total_Amount__c = 1250
            );
            insert additional;

            Test.startTest();
            additional.Payment_Method__c = 'Credit Card';
            update additional;
            additional.Payment_Method__c = 'Debit Card';
            update additional;
            Test.stopTest();

            Case__c caseAfter = [
                SELECT Status__c, Payment__c, Application_Fee_Paid__c
                FROM Case__c
                WHERE Id = :caseBefore.Id
            ];
            Assert.areEqual(caseBefore.Status__c, caseAfter.Status__c, 'Case status must not change');
            Assert.areEqual(caseBefore.Payment__c, caseAfter.Payment__c, 'Application fee link must not change');
            Assert.areEqual(
                caseBefore.Application_Fee_Paid__c,
                caseAfter.Application_Fee_Paid__c,
                'A card-paid additional payment must not mark the application fee as paid'
            );
        }
    }

    @IsTest
    static void unsupportedCaseTypeIsRejected() {
        User caseOfficer = officer();
        Case__c template = [SELECT DNO__c FROM Case__c WHERE Name = 'NWL00004' LIMIT 1];
        Case__c treeLopping = new Case__c(
            Name = 'TL00001',
            Case_Type__c = 'Tree Lopping',
            Status__c = 'In-Progress',
            DNO__c = template.DNO__c
        );
        CaseTriggerHelper.disableProcessing();
        insert treeLopping;
        assignToOfficer(new List<Case__c>{ treeLopping }, caseOfficer.Id);

        System.runAs(caseOfficer) {
            CountingSender sender = useCountingSender();

            try {
                AdditionalPaymentController.submitRequest(treeLopping.Id, 50.00, 'Fee', SUBMISSION_KEY);
                Assert.fail('Expected unsupported case types to be rejected');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('not available for this type of Case'), e.getMessage());
            }
            Assert.areEqual(0, sender.calls);
            Assert.areEqual(0, countAdditionalPayments());
        }
    }

    @IsTest
    static void invalidOrReusedSubmissionKeysAreRejected() {
        User caseOfficer = officer();
        Id caseId = getCase().Id;
        Case__c otherCase = new Case__c(
            Name = 'NWL00005',
            Case_Type__c = 'Necessary Wayleaves',
            Status__c = 'In-Progress',
            DNO__c = [SELECT DNO__c FROM Case__c WHERE Id = :caseId]
            .DNO__c
        );
        CaseTriggerHelper.disableProcessing();
        insert otherCase;
        assignToOfficer(new List<Case__c>{ otherCase }, caseOfficer.Id);

        System.runAs(caseOfficer) {
            CountingSender sender = useCountingSender();
            AdditionalPaymentController.submitRequest(caseId, 50.00, 'Fee', SUBMISSION_KEY);

            List<String> badKeys = new List<String>{
                '',
                'k'.repeat(AdditionalPaymentService.SUBMISSION_KEY_MAX_LENGTH + 1)
            };
            for (String badKey : badKeys) {
                try {
                    AdditionalPaymentController.submitRequest(caseId, 50.00, 'Fee', badKey);
                    Assert.fail('Expected an invalid key to be rejected');
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('could not be sent'), e.getMessage());
                }
            }

            try {
                AdditionalPaymentController.submitRequest(otherCase.Id, 50.00, 'Fee', SUBMISSION_KEY);
                Assert.fail('Expected a key already used on another Case to be rejected');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('could not be sent'), e.getMessage());
            }

            Assert.areEqual(1, sender.calls, 'Rejected keys must never reach AWS');
            Assert.areEqual(1, countAdditionalPayments());
        }
    }

    @IsTest
    static void userWithoutAccessGetsSafeMessage() {
        Id caseId = getCase().Id;
        User noAccess = createNoAccessUser();
        CountingSender sender = useCountingSender();

        System.runAs(noAccess) {
            try {
                AdditionalPaymentController.getRequestContext(caseId);
                Assert.fail('Expected a user without access to be refused');
            } catch (AuraHandledException e) {
                Assert.isTrue(
                    e.getMessage().contains('do not have access') || e.getMessage().contains('could not be found'),
                    'Message must be user-friendly, not a system error: ' + e.getMessage()
                );
                Assert.isFalse(e.getMessage().contains('Exception'), e.getMessage());
            }
        }

        Assert.areEqual(0, sender.calls);
    }

    // Covers the controller's unexpected-error handling: user-mode queries on Payment__c fail for a user without access
    @IsTest
    static void unexpectedErrorOnSubmitReturnsGenericMessage() {
        Id caseId = getCase().Id;
        User noAccess = createNoAccessUser();
        CountingSender sender = useCountingSender();

        System.runAs(noAccess) {
            try {
                AdditionalPaymentController.submitRequest(caseId, 50.00, 'Fee', SUBMISSION_KEY);
                Assert.fail('Expected the request to fail for a user without access');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentController.UNEXPECTED_ERROR, e.getMessage());
            }
        }

        Assert.areEqual(0, sender.calls, 'Nothing must be sent to AWS');
        Assert.areEqual(0, countAdditionalPayments());
    }

    @IsTest
    static void unexpectedErrorOnListReturnsGenericMessage() {
        Id caseId = getCase().Id;
        User noAccess = createNoAccessUser();

        System.runAs(noAccess) {
            try {
                AdditionalPaymentController.getAdditionalPayments(caseId);
                Assert.fail('Expected listing to fail for a user without access');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentController.UNEXPECTED_ERROR, e.getMessage());
            }
        }
    }

    private static User createNoAccessUser() {
        List<Profile> profiles = [
            SELECT Id
            FROM Profile
            WHERE Name IN ('Minimum Access - Salesforce', 'Standard User')
            ORDER BY Name
            LIMIT 1
        ];
        Assert.isFalse(profiles.isEmpty(), 'A low-access profile is required for this test');
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User noAccess = new User(
            ProfileId = profiles[0].Id,
            Username = 'no.access.' + unique + '@example.com.syeia',
            Email = 'no.access@example.com',
            LastName = 'NoAccess',
            Alias = 'noacc',
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert noAccess;
        return noAccess;
    }
}
