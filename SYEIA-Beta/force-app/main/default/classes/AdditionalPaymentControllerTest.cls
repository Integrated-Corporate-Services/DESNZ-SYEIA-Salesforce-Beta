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

    private class CountingWithdrawalSender implements AdditionalPaymentGateway.WithdrawalSender {
        public Integer calls = 0;
        public AdditionalPaymentGateway.Withdrawal lastWithdrawal;
        public AdditionalPaymentGateway.Result send(AdditionalPaymentGateway.Withdrawal withdrawal) {
            calls++;
            lastWithdrawal = withdrawal;
            return new AdditionalPaymentGateway.Result();
        }
    }

    private class FailingWithdrawalSender implements AdditionalPaymentGateway.WithdrawalSender {
        public AdditionalPaymentGateway.Result send(AdditionalPaymentGateway.Withdrawal withdrawal) {
            throw new AdditionalPaymentGateway.GatewayException('Event was not queued');
        }
    }

    // Stands in for the AWS document download callout
    private class StubDocumentUrlProvider implements AdditionalPaymentService.DocumentUrlProvider {
        public String url = 'https://example.com/presigned';
        public String lastApplicationId;
        public String lastDocumentId;
        public String getDownloadUrl(String applicationId, String documentId) {
            lastApplicationId = applicationId;
            lastDocumentId = documentId;
            return url;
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
            // Granted directly so the tests don't depend on the custom permissions and permission set
            // being linked when both are deployed in the same transaction
            grantCustomPermissions(
                officer.Id,
                new List<String>{
                    AdditionalPaymentService.REQUEST_PERMISSION,
                    AdditionalPaymentService.VIEW_PERMISSION
                }
            );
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
            Additional_Payment_Event__e event = AdditionalPaymentGateway.publishedEvents[0];

            Map<String, Object> envelope = (Map<String, Object>) System.JSON.deserializeUntyped(event.Payload__c);
            Assert.areEqual(String.valueOf(caseId), envelope.get('caseId'));
            Assert.areEqual('APP-ADDPAY-001', envelope.get('applicationId'));
            Assert.areEqual('NWL', envelope.get('applicationType'));
            Map<String, Object> payload = (Map<String, Object>) envelope.get('payload');
            Assert.areEqual(SUBMISSION_KEY, payload.get('paymentRequestId'));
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

    // Has the request permission but no record or field access: refused with a friendly message
    @IsTest
    static void userWithoutAccessGetsSafeMessage() {
        Id caseId = getCase().Id;
        User noAccess = createLowAccessUser(new List<String>{ AdditionalPaymentService.REQUEST_PERMISSION }, null);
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

    // No access: neither permission
    @IsTest
    static void userWithoutPermissionCannotCreateOrPublishRequests() {
        Case__c caseRecord = getCase();
        Id caseId = caseRecord.Id;
        User unauthorised = createLowAccessUser(new List<String>(), null);
        CountingSender sender = useCountingSender();

        System.runAs(unauthorised) {
            try {
                AdditionalPaymentController.submitRequest(caseId, 50.00, 'Fee', SUBMISSION_KEY);
                Assert.fail('Expected a user without the permission to be refused');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.NOT_AUTHORISED_MESSAGE, e.getMessage());
            }

            AdditionalPaymentService.RequestContext context = AdditionalPaymentController.getRequestContext(caseId);
            Assert.isFalse(context.isAuthorised);
            Assert.isFalse(context.isAvailable);
            Assert.isNull(context.applicantEmail, 'No case data is returned without the permission');

            Assert.isTrue(
                AdditionalPaymentController.getAdditionalPayments(caseId).isEmpty(),
                'No error and no data without the view permission'
            );

            try {
                AdditionalPaymentController.withdrawRequest(caseId, caseRecord.Payment__c, 'Not needed');
                Assert.fail('Expected a user without the permission to be refused');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.WITHDRAW_NOT_AUTHORISED_MESSAGE, e.getMessage());
            }
        }

        Assert.areEqual(0, sender.calls, 'Nothing must be sent to AWS');
        Assert.isTrue(AdditionalPaymentGateway.publishedEvents.isEmpty(), 'No event must be published');
        Assert.areEqual(0, countAdditionalPayments(), 'No payment record must be created');
    }

    // Request access: Case Officers and Decision Managers
    @IsTest
    static void caseOfficerIsAuthorised() {
        System.runAs(officer()) {
            Assert.isTrue(AdditionalPaymentService.hasPermission());
            Assert.isTrue(AdditionalPaymentService.hasViewPermission());
            Assert.isTrue(AdditionalPaymentController.getRequestContext(getCase().Id).isAuthorised);
        }
    }

    // Read-only access: PINS and PEDW (PS_Additional_Payment_Read)
    @IsTest
    static void readOnlyUserCanViewButNotRequest() {
        Id caseId = getCase().Id;
        User viewer = createLowAccessUser(
            new List<String>{ AdditionalPaymentService.VIEW_PERMISSION },
            'PS_Additional_Payment_Read'
        );
        // Case__c read only, as PINS/PEDW users get from PS_PINS_PEDW_Permissions in their group; the user-mode
        // query filters Payment__c by its Case__c lookup, which needs read access to Case__c
        System.runAs(new User(Id = UserInfo.getUserId())) {
            grantObjectRead(viewer.Id, 'Case__c');
        }

        AdditionalPaymentService.SubmissionResult raised;
        System.runAs(officer()) {
            useCountingSender();
            raised = AdditionalPaymentController.submitRequest(caseId, 1250.00, 'PINS hearing fee', SUBMISSION_KEY);
        }
        // Payment__c is private; in an org PINS/PEDW users get record access through sharing
        insert new Payment__Share(ParentId = raised.paymentId, UserOrGroupId = viewer.Id, AccessLevel = 'Read');
        CountingSender sender = useCountingSender();
        Integer publishedBefore = AdditionalPaymentGateway.publishedEvents.size();

        System.runAs(viewer) {
            Assert.isFalse(AdditionalPaymentService.hasPermission());
            Assert.isTrue(AdditionalPaymentService.hasViewPermission());

            List<AdditionalPaymentService.AdditionalPaymentRequest> requests = AdditionalPaymentController.getAdditionalPayments(
                caseId
            );
            Assert.areEqual(1, requests.size());
            Assert.areEqual('alex.smith@applicant.co.uk', requests[0].applicantEmail);
            Assert.areEqual(1250.00, requests[0].amount);
            Assert.areEqual('PINS hearing fee', requests[0].description);
            Assert.areEqual(Date.today(), requests[0].requestedDate);
            Assert.areEqual('Additional payment requested', requests[0].status);

            try {
                AdditionalPaymentController.submitRequest(caseId, 10.00, 'Fee', SUBMISSION_KEY + 'viewer');
                Assert.fail('Read-only users must not be able to request a payment');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.NOT_AUTHORISED_MESSAGE, e.getMessage());
            }
            Assert.isFalse(AdditionalPaymentController.getRequestContext(caseId).isAuthorised);
            Assert.isFalse(requests[0].canWithdraw, 'Read-only users never see the withdraw button');

            try {
                AdditionalPaymentController.withdrawRequest(caseId, raised.paymentId, 'Not needed');
                Assert.fail('Read-only users must not be able to withdraw a request');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.WITHDRAW_NOT_AUTHORISED_MESSAGE, e.getMessage());
            }
        }

        Assert.areEqual(
            'Additional payment requested',
            [SELECT Status__c FROM Payment__c WHERE Id = :raised.paymentId].Status__c,
            'A read-only user must not change the request'
        );

        Assert.areEqual(0, sender.calls, 'Nothing must be sent to AWS by a read-only user');
        Assert.areEqual(publishedBefore, AdditionalPaymentGateway.publishedEvents.size(), 'No new event');
        Assert.areEqual(1, countAdditionalPayments(), 'Only the officer request exists');
    }

    // Covers the controller's unexpected-error handling: user-mode queries on Payment__c fail for a user
    // who has the permission but no field access
    @IsTest
    static void unexpectedErrorOnSubmitReturnsGenericMessage() {
        Id caseId = getCase().Id;
        User noAccess = createLowAccessUser(new List<String>{ AdditionalPaymentService.REQUEST_PERMISSION }, null);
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
        User noAccess = createLowAccessUser(new List<String>{ AdditionalPaymentService.VIEW_PERMISSION }, null);

        System.runAs(noAccess) {
            try {
                AdditionalPaymentController.getAdditionalPayments(caseId);
                Assert.fail('Expected listing to fail for a user without access');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentController.UNEXPECTED_ERROR, e.getMessage());
            }
        }
    }

    private static CountingWithdrawalSender useCountingWithdrawalSender() {
        CountingWithdrawalSender sender = new CountingWithdrawalSender();
        AdditionalPaymentGateway.withdrawalSenderOverride = sender;
        return sender;
    }

    // Raised by the setup officer, who therefore owns the Payment__c record
    private static Id raiseRequest(String submissionKey) {
        Id paymentId;
        System.runAs(officer()) {
            useCountingSender();
            paymentId = AdditionalPaymentController.submitRequest(
                    getCase().Id,
                    1250.00,
                    'PINS hearing fee',
                    submissionKey
                )
                .paymentId;
        }
        return paymentId;
    }

    private static Payment__c getPayment(Id paymentId) {
        return [
            SELECT Status__c, Withdrawal_Reason__c, Withdrawn_Date__c
            FROM Payment__c
            WHERE Id = :paymentId
        ];
    }

    @IsTest
    static void withdrawUpdatesOnlySelectedRequestAndKeepsCaseStatus() {
        Id first = raiseRequest(SUBMISSION_KEY);
        Id second = raiseRequest(SUBMISSION_KEY + '-2');
        Case__c caseBefore = getCase();

        System.runAs(officer()) {
            CountingWithdrawalSender sender = useCountingWithdrawalSender();

            Test.startTest();
            AdditionalPaymentController.withdrawRequest(caseBefore.Id, first, '  Amount raised in error  ');
            Test.stopTest();

            Assert.areEqual(1, sender.calls, 'One withdrawal is sent to AWS');
            Assert.areEqual(SUBMISSION_KEY, sender.lastWithdrawal.paymentRequestId);
            Assert.areEqual(caseBefore.Id, sender.lastWithdrawal.caseId);
            Assert.areEqual('Necessary Wayleaves', sender.lastWithdrawal.caseType);
            Assert.areEqual('APP-ADDPAY-001', sender.lastWithdrawal.awsApplicationId);
            Assert.areEqual('alex.smith@applicant.co.uk', sender.lastWithdrawal.applicantEmail);
            Assert.areEqual(Date.today(), sender.lastWithdrawal.withdrawnDate);
            Assert.areEqual(UserInfo.getUserId(), sender.lastWithdrawal.createdById, 'The withdrawing user');
            Assert.isNotNull(sender.lastWithdrawal.createdDate);

            List<AdditionalPaymentService.AdditionalPaymentRequest> requests = AdditionalPaymentController.getAdditionalPayments(
                caseBefore.Id
            );
            Assert.areEqual('Request withdrawn', requests[0].status);
            Assert.isTrue(requests[0].isWithdrawn);
            Assert.areEqual('Amount raised in error', requests[0].withdrawalReason);
            Assert.isFalse(requests[0].canWithdraw);
            Assert.isFalse(requests[1].isWithdrawn);
            Assert.isNull(requests[1].withdrawalReason, 'The reason is only shown once withdrawn');
            Assert.isTrue(requests[1].canWithdraw);
        }

        Payment__c withdrawn = getPayment(first);
        Assert.areEqual(AdditionalPaymentService.STATUS_WITHDRAWN, withdrawn.Status__c);
        Assert.areEqual('Amount raised in error', withdrawn.Withdrawal_Reason__c);
        Assert.areEqual(Date.today(), withdrawn.Withdrawn_Date__c);

        Payment__c untouched = getPayment(second);
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, untouched.Status__c, 'Only the selected request');
        Assert.isNull(untouched.Withdrawal_Reason__c);

        Case__c caseAfter = getCase();
        Assert.areEqual(caseBefore.Status__c, caseAfter.Status__c, 'Case status must not change');
        Assert.areEqual(caseBefore.Payment__c, caseAfter.Payment__c, 'Application fee link must not change');
    }

    // Covers a payment that progressed (or was withdrawn by someone else) after the page loaded
    @IsTest
    static void withdrawRefusedOnceStatusHasMovedOn() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        CountingWithdrawalSender sender = useCountingWithdrawalSender();

        for (String status : new List<String>{ 'Processing additional payment', 'PAID', 'Request withdrawn' }) {
            update new Payment__c(Id = paymentId, Status__c = status);

            System.runAs(officer()) {
                Assert.isFalse(AdditionalPaymentController.getAdditionalPayments(caseId)[0].canWithdraw, status);
                try {
                    AdditionalPaymentController.withdrawRequest(caseId, paymentId, 'Not needed');
                    Assert.fail('Expected withdrawal to be refused for status ' + status);
                } catch (AuraHandledException e) {
                    Assert.areEqual(AdditionalPaymentService.CANNOT_WITHDRAW_MESSAGE, e.getMessage());
                }
            }

            Payment__c payment = getPayment(paymentId);
            Assert.areEqual(status, payment.Status__c, 'Status must be unchanged');
            Assert.isNull(payment.Withdrawal_Reason__c);
        }
        Assert.areEqual(0, sender.calls, 'Nothing must be sent to AWS');
    }

    @IsTest
    static void withdrawRequiresReason() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        CountingWithdrawalSender sender = useCountingWithdrawalSender();

        System.runAs(officer()) {
            for (String reason : new List<String>{ null, '', '   ' }) {
                try {
                    AdditionalPaymentController.withdrawRequest(caseId, paymentId, reason);
                    Assert.fail('Expected a blank reason to be rejected');
                } catch (AuraHandledException e) {
                    Assert.areEqual('Enter a reason for withdrawing this request', e.getMessage());
                }
            }
        }

        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getPayment(paymentId).Status__c);
        Assert.areEqual(0, sender.calls);
    }

    @IsTest
    static void withdrawRejectsPaymentFromAnotherCaseOrNotAdditional() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Case__c caseRecord = getCase();
        CountingWithdrawalSender sender = useCountingWithdrawalSender();

        System.runAs(officer()) {
            // The application fee payment is linked to the Case but is not an additional payment
            for (Id target : new List<Id>{ caseRecord.Payment__c, null }) {
                try {
                    AdditionalPaymentController.withdrawRequest(caseRecord.Id, target, 'Not needed');
                    Assert.fail('Expected the payment to be rejected');
                } catch (AuraHandledException e) {
                    Assert.isTrue(e.getMessage().contains('could not be found'), e.getMessage());
                }
            }
        }

        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getPayment(paymentId).Status__c);
        Assert.areEqual(0, sender.calls);
    }

    @IsTest
    static void withdrawRolledBackWhenEventNotQueued() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;

        System.runAs(officer()) {
            AdditionalPaymentGateway.withdrawalSenderOverride = new FailingWithdrawalSender();
            try {
                AdditionalPaymentController.withdrawRequest(caseId, paymentId, 'Not needed');
                Assert.fail('Expected the withdrawal to fail');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('could not be withdrawn'), e.getMessage());
            }
        }

        Payment__c payment = getPayment(paymentId);
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, payment.Status__c, 'Withdrawal must be undone');
        Assert.isNull(payment.Withdrawal_Reason__c);
        Assert.isNull(payment.Withdrawn_Date__c);
    }

    // Strict user mode: another Case Officer with read-only record access (View All) cannot withdraw a request
    // they do not own. Decision Managers get edit access through the role hierarchy.
    @IsTest
    static void caseOfficerWithoutRecordEditAccessCannotWithdraw() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        User otherOfficer = createCaseOfficer('apoff2');
        CountingWithdrawalSender sender = useCountingWithdrawalSender();

        System.runAs(otherOfficer) {
            try {
                AdditionalPaymentController.withdrawRequest(caseId, paymentId, 'Not needed');
                Assert.fail('Expected withdrawal to be refused without record edit access');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.WITHDRAW_NO_ACCESS_MESSAGE, e.getMessage());
            }
        }

        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getPayment(paymentId).Status__c);
        Assert.areEqual(0, sender.calls);
    }

    // Decision Managers sit above Case Officers in the role hierarchy, which gives them edit access to the
    // Case Officer's request without any sharing rule or system-mode update
    @IsTest
    static void decisionManagerCanWithdrawCaseOfficerRequestViaRoleHierarchy() {
        User decisionManager = createCaseOfficer('apdm1');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Map<String, Id> roleIds = new Map<String, Id>();
            for (UserRole role : [
                SELECT Id, DeveloperName
                FROM UserRole
                WHERE DeveloperName IN ('Case_Officers', 'Decision_Managers_Team_Leaders')
            ]) {
                roleIds.put(role.DeveloperName, role.Id);
            }
            Assert.areEqual(2, roleIds.size(), 'Case Officer and Decision Manager roles must exist');
            update new List<User>{
                new User(Id = officer().Id, UserRoleId = roleIds.get('Case_Officers')),
                new User(Id = decisionManager.Id, UserRoleId = roleIds.get('Decision_Managers_Team_Leaders'))
            };
        }
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        CountingWithdrawalSender sender = useCountingWithdrawalSender();

        System.runAs(decisionManager) {
            AdditionalPaymentController.withdrawRequest(caseId, paymentId, 'Raised in error');
        }

        Assert.areEqual(AdditionalPaymentService.STATUS_WITHDRAWN, getPayment(paymentId).Status__c);
        Assert.areEqual(1, sender.calls);
    }

    // SYEIA-2465: payment details received from AWS are shown on the request; PAID is shown as "Paid"
    @IsTest
    static void paymentDetailsAreReturnedForDisplay() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        update new Payment__c(
            Id = paymentId,
            Status__c = 'PAID',
            Payment_Method__c = 'BACS',
            Transaction_Number__c = 'trx-1234',
            Invoice_Reference__c = 'INV02/NWL00004',
            Invoice_Document_Id__c = 'inv-doc-1',
            Proof_Of_Payment__c = '[{"title":"doc1.pdf","fileId":"file-1"}]',
            Amount_Received__c = 1250.00,
            Date_Received__c = Date.newInstance(2026, 9, 12)
        );

        System.runAs(officer()) {
            AdditionalPaymentService.AdditionalPaymentRequest request = AdditionalPaymentController.getAdditionalPayments(
                caseId
            )[0];
            Assert.areEqual('Paid', request.status, 'Additional payments show Paid; the PAID label is unchanged');
            Assert.isTrue(request.hasPaymentResponse);
            Assert.isTrue(request.isBacs);
            Assert.isTrue(request.isPaid);
            Assert.isFalse(request.canWithdraw, 'A paid request cannot be withdrawn');
            Assert.areEqual('BACS', request.paymentMethod);
            Assert.areEqual('trx-1234', request.transactionNumber);
            Assert.areEqual('INV02/NWL00004', request.invoiceReference);
            Assert.areEqual('inv-doc-1', request.invoiceDocumentId);
            Assert.areEqual(1, request.proofOfPayment.size());
            Assert.areEqual('doc1.pdf', request.proofOfPayment[0].title);
            Assert.areEqual(1250.00, request.amountReceived);
            Assert.areEqual(Date.newInstance(2026, 9, 12), request.dateReceived);
        }
        for (Schema.PicklistEntry entry : Payment__c.Status__c.getDescribe().getPicklistValues()) {
            if (entry.getValue() == 'PAID') {
                Assert.areEqual('PAID', entry.getLabel(), 'The shared PAID picklist label is unchanged');
            }
        }
    }

    @IsTest
    static void documentDownloadOnlyForDocumentsStoredOnTheRequest() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        update new Payment__c(
            Id = paymentId,
            Invoice_Document_Id__c = 'inv-doc-1',
            Proof_Of_Payment__c = '[{"title":"doc1.pdf","fileId":"file-1"}]'
        );
        StubDocumentUrlProvider provider = new StubDocumentUrlProvider();
        AdditionalPaymentService.documentUrlProvider = provider;

        System.runAs(officer()) {
            Assert.areEqual(
                provider.url,
                AdditionalPaymentController.getDocumentDownloadUrl(caseId, paymentId, 'inv-doc-1')
            );
            Assert.areEqual('APP-ADDPAY-001', provider.lastApplicationId);
            Assert.areEqual(
                provider.url,
                AdditionalPaymentController.getDocumentDownloadUrl(caseId, paymentId, 'file-1')
            );
            Assert.areEqual('file-1', provider.lastDocumentId);

            for (String documentId : new List<String>{ 'someone-elses-file', '', null }) {
                try {
                    AdditionalPaymentController.getDocumentDownloadUrl(caseId, paymentId, documentId);
                    Assert.fail('Only documents stored on the request can be downloaded');
                } catch (AuraHandledException e) {
                    Assert.areEqual(AdditionalPaymentService.DOCUMENT_NOT_FOUND_MESSAGE, e.getMessage());
                }
            }

            provider.url = null;
            try {
                AdditionalPaymentController.getDocumentDownloadUrl(caseId, paymentId, 'file-1');
                Assert.fail('A missing download URL must be reported');
            } catch (AuraHandledException e) {
                Assert.areEqual(AdditionalPaymentService.DOCUMENT_DOWNLOAD_FAILED_MESSAGE, e.getMessage());
            }
        }
    }

    @IsTest
    static void documentDownloadRequiresViewPermission() {
        Id paymentId = raiseRequest(SUBMISSION_KEY);
        Id caseId = getCase().Id;
        update new Payment__c(Id = paymentId, Invoice_Document_Id__c = 'inv-doc-1');
        StubDocumentUrlProvider provider = new StubDocumentUrlProvider();
        AdditionalPaymentService.documentUrlProvider = provider;
        User unauthorised = createLowAccessUser(new List<String>(), null);

        System.runAs(unauthorised) {
            try {
                AdditionalPaymentController.getDocumentDownloadUrl(caseId, paymentId, 'inv-doc-1');
                Assert.fail('Users without the view permission cannot download');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('permission'), e.getMessage());
            }
        }
        Assert.isNull(provider.lastDocumentId, 'No callout without permission');
    }

    @IsTest
    static void caseOfficerPermissionSetsAllowWithdrawalFields() {
        System.runAs(officer()) {
            Assert.isTrue(Schema.SObjectType.Payment__c.isUpdateable(), 'Payment__c edit');
            Assert.isTrue(Schema.SObjectType.Payment__c.fields.Status__c.isUpdateable(), 'Status__c edit');
            Assert.isTrue(Schema.SObjectType.Payment__c.fields.Withdrawal_Reason__c.isUpdateable(), 'Reason edit');
            Assert.isTrue(Schema.SObjectType.Payment__c.fields.Withdrawn_Date__c.isUpdateable(), 'Date edit');
        }
    }

    // Case Officer with the same permission sets as the setup officer
    private static User createCaseOfficer(String alias) {
        User caseOfficer;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            caseOfficer = new User(
                ProfileId = [SELECT Id FROM Profile WHERE Name = 'Base Employee' LIMIT 1]
                .Id,
                Username = alias + '.' + UserInfo.getOrganizationId() + '@example.com.syeia',
                Email = alias + '@example.com',
                LastName = 'Officer',
                Alias = alias,
                TimeZoneSidKey = 'Europe/London',
                LocaleSidKey = 'en_GB',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );
            insert caseOfficer;
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
            for (PermissionSet permissionSet : [
                SELECT Id
                FROM PermissionSet
                WHERE Name IN :CASE_OFFICER_PERMISSION_SETS
            ]) {
                assignments.add(
                    new PermissionSetAssignment(AssigneeId = caseOfficer.Id, PermissionSetId = permissionSet.Id)
                );
            }
            insert assignments;
            grantCustomPermissions(
                caseOfficer.Id,
                new List<String>{
                    AdditionalPaymentService.REQUEST_PERMISSION,
                    AdditionalPaymentService.VIEW_PERMISSION
                }
            );
        }
        return caseOfficer;
    }

    // Low-access user with only the given custom permissions and, optionally, one permission set
    private static User createLowAccessUser(List<String> customPermissions, String permissionSetName) {
        User lowAccess;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            List<Profile> profiles = [
                SELECT Id
                FROM Profile
                WHERE Name IN ('Minimum Access - Salesforce', 'Standard User')
                ORDER BY Name
                LIMIT 1
            ];
            Assert.isFalse(profiles.isEmpty(), 'A low-access profile is required for this test');
            String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
            lowAccess = new User(
                ProfileId = profiles[0].Id,
                Username = 'low.access.' + unique + '@example.com.syeia',
                Email = 'low.access@example.com',
                LastName = 'LowAccess',
                Alias = 'lowacc',
                TimeZoneSidKey = 'Europe/London',
                LocaleSidKey = 'en_GB',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );
            insert lowAccess;
            if (permissionSetName != null) {
                insert new PermissionSetAssignment(
                    AssigneeId = lowAccess.Id,
                    PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :permissionSetName LIMIT 1]
                    .Id
                );
            }
            grantCustomPermissions(lowAccess.Id, customPermissions);
        }
        return lowAccess;
    }

    // Grants read on one object only (no fields, no View All); call within a System.runAs block
    private static void grantObjectRead(Id userId, String objectName) {
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        PermissionSet holder = new PermissionSet(
            Name = 'Test_Object_Read_' + unique,
            Label = 'Test Object Read ' + unique
        );
        insert holder;
        insert new ObjectPermissions(
            ParentId = holder.Id,
            SobjectType = objectName,
            PermissionsRead = true,
            PermissionsCreate = false,
            PermissionsEdit = false,
            PermissionsDelete = false,
            PermissionsViewAllRecords = false,
            PermissionsModifyAllRecords = false
        );
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = holder.Id);
    }
    // Grants custom permissions through a permission set created in the test; call within a System.runAs block
    private static void grantCustomPermissions(Id userId, List<String> customPermissions) {
        if (customPermissions.isEmpty()) {
            return;
        }
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        PermissionSet holder = new PermissionSet(
            Name = 'Test_Additional_Payment_' + unique,
            Label = 'Test Additional Payment ' + unique
        );
        insert holder;
        List<SetupEntityAccess> grants = new List<SetupEntityAccess>();
        for (CustomPermission permission : [
            SELECT Id
            FROM CustomPermission
            WHERE DeveloperName IN :customPermissions
        ]) {
            grants.add(new SetupEntityAccess(ParentId = holder.Id, SetupEntityId = permission.Id));
        }
        Assert.areEqual(customPermissions.size(), grants.size(), 'All custom permissions must exist');
        insert grants;
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = holder.Id);
    }
}
