@IsTest
private class AdditionalPaymentResponseHandlerTest {
    private static final String APPLICATION_ID = '8f0cd7a0-4a62-43d7-84cd-1b548ef1986d';
    private static final String REQUEST_KEY = '58fc4671-3396-401f-9aac-d698c68d17b5';
    private static final String OTHER_KEY = '11111111-2222-4333-8444-555555555555';

    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();
        Payment__c applicationFee = new Payment__c(Status__c = 'success', Total_Amount__c = 100);
        insert applicationFee;
        Case__c caseRecord = new Case__c(
            Name = 'S3700045',
            Case_Type__c = 'Section 37',
            Status__c = 'In-Progress',
            AWS_Application_Id__c = APPLICATION_ID,
            Payment__c = applicationFee.Id
        );
        insert caseRecord;
        applicationFee.Case__c = caseRecord.Id;
        update applicationFee;
        insert new List<Payment__c>{
            newRequest(caseRecord.Id, REQUEST_KEY, 462.50),
            newRequest(caseRecord.Id, OTHER_KEY, 1250.00)
        };
        CaseTriggerHelper.enableProcessing();
    }

    private static Payment__c newRequest(Id caseId, String key, Decimal amount) {
        return new Payment__c(
            Case__c = caseId,
            Payment_Type__c = AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL,
            Status__c = AdditionalPaymentService.STATUS_REQUESTED,
            Applicant_Contact_Email__c = 'alex.smith@applicant.co.uk',
            Total_Amount__c = amount,
            Requested_Date__c = Date.newInstance(2026, 9, 8),
            Submission_Key__c = key
        );
    }

    private static Payment__c getRequest(String key) {
        return [
            SELECT
                Id,
                OwnerId,
                Status__c,
                Payment_Method__c,
                Transaction_Number__c,
                Invoice_Reference__c,
                Invoice_Document_Id__c,
                Proof_Of_Payment__c,
                Amount_Received__c,
                Date_Received__c
            FROM Payment__c
            WHERE Submission_Key__c = :key
        ];
    }

    private static Case__c getCase() {
        return [SELECT Id, Status__c, Payment__c FROM Case__c WHERE AWS_Application_Id__c = :APPLICATION_ID];
    }

    // AWS sample: S37 bank transfer
    private static String bacsPayload(String key, String applicationId, String paymentStatus) {
        return '{"eventId":"b8ac1a92-d4b0-4254-b368-7c74be061e29",' +
            '"payment":{"amountReceived":"£462.50","currency":"GBP","invoiceReference":"INV02/S3700045",' +
            '"description":"PINS charged DESNZ £462.50","paymentMethod":"BACS",' +
            '"paymentStatus":"' +
            paymentStatus +
            '","dateReceived":"2026-12-17T10:32:54.272Z",' +
            '"proofOfPayment":{"documents":[{"title":"doc1.pdf","fileId":"433d8989-49f4-4205-9b89-cbe2781594d0"}],' +
            '"transactionNumber":"trx-1234"},"invoiceDocumentId":"da18bc1e-67e9-4a71-8ec8-8822a33ed049"},' +
            '"desnzRef":"S3700045","requestId":"a8d76e83-5497-4d03-97c0-864b83f67b54",' +
            '"event_type":"ADDITIONAL_PAYMENT_RESPONSE","occurredAt":"2026-12-17T10:32:54.272Z",' +
            '"applicationId":"' +
            applicationId +
            '","correlationId":"' +
            key +
            '","schemaVersion":"1.0",' +
            '"salesforceRequestId":"' +
            key +
            '"}';
    }

    // AWS sample: card payment
    private static String cardPayload(String key, String paymentStatus) {
        return '{"eventId":"df80ecbf-e75a-4c35-b0a1-83d259d658e6",' +
            '"payment":{"amountReceived":"£1,250.00","currency":"GBP","invoiceReference":"INV02/S3700047",' +
            '"description":"PINS charged DESNZ £1,250.00","paymentMethod":"CARD","paymentStatus":"' +
            paymentStatus +
            '","dateReceived":"2026-12-16T21:14:24.922Z","invoiceDocumentId":"42e6a1a4-e55e-4f7a-a049-4df19d1a3dd1"},' +
            '"desnzRef":"S3700047","event_type":"ADDITIONAL_PAYMENT_RESPONSE","occurredAt":"2026-12-16T21:14:24.922Z",' +
            '"applicationId":"' +
            APPLICATION_ID +
            '","correlationId":"' +
            key +
            '","schemaVersion":"1.0",' +
            '"salesforceRequestId":"' +
            key +
            '"}';
    }

    // InboundForm_Processor marks a result with errors as Failed and one with warnings as Partial Success
    private static InboundForm_Processor.ProcessingResult receive(String payload) {
        InboundForm_Processor.ProcessingResult result = new InboundForm_Processor.ProcessingResult(null);
        Test.startTest();
        AdditionalPaymentResponseHandler.handle(new InboundForm_JSONParser(payload), result);
        Test.stopTest();
        Assert.areEqual(AdditionalPaymentResponseHandler.EVENT_TYPE, result.formType);
        return result;
    }

    private static void assertProcessed(InboundForm_Processor.ProcessingResult result) {
        Assert.isTrue(result.success, String.join(result.errors, '; '));
        Assert.isFalse(result.hasWarnings(), String.join(result.warnings, '; '));
    }

    private static String errorsOf(InboundForm_Processor.ProcessingResult result) {
        Assert.isFalse(result.success, 'Expected the inbound request to be marked Failed');
        return String.join(result.errors, '; ');
    }

    private static void setStatus(String key, String status) {
        update new Payment__c(Id = getRequest(key).Id, Status__c = status);
    }

    @IsTest
    static void bacsSelectedMovesRequestToProcessingWithDetails() {
        Case__c caseBefore = getCase();
        Payment__c feeBefore = [SELECT Status__c, Total_Amount__c FROM Payment__c WHERE Id = :caseBefore.Payment__c];

        InboundForm_Processor.ProcessingResult inbound = receive(
            bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')
        );

        assertProcessed(inbound);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PROCESSING, request.Status__c);
        Assert.areEqual('BACS', request.Payment_Method__c);
        Assert.areEqual('trx-1234', request.Transaction_Number__c);
        Assert.areEqual('INV02/S3700045', request.Invoice_Reference__c);
        Assert.areEqual('da18bc1e-67e9-4a71-8ec8-8822a33ed049', request.Invoice_Document_Id__c);
        List<AdditionalPaymentService.ProofOfPaymentDocument> proof = AdditionalPaymentService.parseProofOfPayment(
            request.Proof_Of_Payment__c
        );
        Assert.areEqual(1, proof.size());
        Assert.areEqual('doc1.pdf', proof[0].title);
        Assert.areEqual('433d8989-49f4-4205-9b89-cbe2781594d0', proof[0].fileId);
        Assert.isNull(request.Amount_Received__c, 'Amount received is only stored once Paid');
        Assert.isNull(request.Date_Received__c, 'Date received is only stored once Paid');

        Assert.areEqual(
            AdditionalPaymentService.STATUS_REQUESTED,
            getRequest(OTHER_KEY).Status__c,
            'Only the matching request'
        );
        Case__c caseAfter = getCase();
        Assert.areEqual(caseBefore.Status__c, caseAfter.Status__c, 'Case status must not change');
        Payment__c feeAfter = [SELECT Status__c, Total_Amount__c FROM Payment__c WHERE Id = :caseBefore.Payment__c];
        Assert.areEqual(feeBefore.Status__c, feeAfter.Status__c, 'Application fee must not change');
        Assert.areEqual(feeBefore.Total_Amount__c, feeAfter.Total_Amount__c);
    }

    @IsTest
    static void bacsConfirmedMarksRequestPaidWithAmountAndDate() {
        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_PROCESSING);

        InboundForm_Processor.ProcessingResult inbound = receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Paid'));

        assertProcessed(inbound);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, request.Status__c);
        Assert.areEqual(462.50, request.Amount_Received__c);
        Assert.areEqual(Date.newInstance(2026, 12, 17), request.Date_Received__c);
        Assert.areEqual('BACS', request.Payment_Method__c);
    }

    @IsTest
    static void cardPaymentGoesStraightToPaid() {
        Case__c caseBefore = getCase();

        InboundForm_Processor.ProcessingResult inbound = receive(cardPayload(REQUEST_KEY, 'Paid'));

        assertProcessed(inbound);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, request.Status__c);
        Assert.areEqual('Card', request.Payment_Method__c);
        Assert.areEqual(1250.00, request.Amount_Received__c);
        Assert.areEqual(Date.newInstance(2026, 12, 16), request.Date_Received__c);
        Assert.areEqual('INV02/S3700047', request.Invoice_Reference__c);
        Assert.isNull(request.Transaction_Number__c);
        Assert.isNull(request.Proof_Of_Payment__c);
        Assert.areEqual(caseBefore.Status__c, getCase().Status__c, 'Case status must not change');
    }

    @IsTest
    static void unmatchedRequestIsMarkedFailed() {
        InboundForm_Processor.ProcessingResult inbound = receive(
            bacsPayload('99999999-0000-4000-8000-000000000000', APPLICATION_ID, 'Paid')
        );

        String errors = errorsOf(inbound);
        Assert.isTrue(errors.contains('No additional payment request found'), errors);
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getRequest(REQUEST_KEY).Status__c);
    }

    @IsTest
    static void applicationIdMismatchIsMarkedFailed() {
        InboundForm_Processor.ProcessingResult inbound = receive(
            bacsPayload(REQUEST_KEY, 'another-application', 'Paid')
        );

        String errors = errorsOf(inbound);
        Assert.isTrue(errors.contains('does not match'), errors);
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getRequest(REQUEST_KEY).Status__c);
    }

    @IsTest
    static void unsupportedStatusIsMarkedFailed() {
        InboundForm_Processor.ProcessingResult inbound = receive(
            cardPayload(REQUEST_KEY, 'Processing additional payment')
        );

        errorsOf(inbound);
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getRequest(REQUEST_KEY).Status__c);
    }

    @IsTest
    static void paymentAfterWithdrawalIsFlaggedForInvestigation() {
        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_WITHDRAWN);

        InboundForm_Processor.ProcessingResult inbound = receive(cardPayload(REQUEST_KEY, 'Paid'));

        // Success with a warning: the inbound request is marked Partial Success with the warning as its log text
        Assert.isTrue(inbound.success, String.join(inbound.errors, '; '));
        Assert.areEqual(1, inbound.warnings.size());
        String warning = inbound.warnings[0];
        Assert.isTrue(warning.startsWith(AdditionalPaymentResponseHandler.INVESTIGATE_PREFIX), warning);
        Assert.isTrue(warning.contains(REQUEST_KEY), warning);
        Assert.isTrue(warning.contains('£1,250.00'), warning);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(
            AdditionalPaymentService.STATUS_WITHDRAWN,
            request.Status__c,
            'A withdrawn request stays withdrawn'
        );
        Assert.isNull(request.Payment_Method__c);
    }

    @IsTest
    static void bankTransferChosenAfterWithdrawalIsIgnored() {
        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_WITHDRAWN);

        InboundForm_Processor.ProcessingResult inbound = receive(
            bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')
        );

        assertProcessed(inbound);
        Assert.areEqual(AdditionalPaymentService.STATUS_WITHDRAWN, getRequest(REQUEST_KEY).Status__c);
    }

    @IsTest
    static void paidRequestIsNeverDowngraded() {
        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_PAID);

        InboundForm_Processor.ProcessingResult inbound = receive(
            bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')
        );

        assertProcessed(inbound);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, request.Status__c);
        Assert.isNull(request.Payment_Method__c, 'A late event must not change a Paid request');
    }

    // Mirrors the AWS integration user: no edit access to requests owned by a Case Officer
    @IsTest
    static void integrationUserWithoutRecordEditAccessCanApplyResponse() {
        User owner = createUser('apown');
        grantRead(owner.Id, new List<String>{ 'Payment__c' });
        User integration = createUser('apint');
        Payment__c request = getRequest(REQUEST_KEY);
        request.OwnerId = owner.Id;
        update request;

        InboundForm_Processor.ProcessingResult inbound;
        System.runAs(integration) {
            Assert.isFalse(
                [
                    SELECT RecordId, HasEditAccess
                    FROM UserRecordAccess
                    WHERE UserId = :integration.Id AND RecordId = :request.Id
                ]
                .HasEditAccess,
                'The integration user has no edit access to the officer-owned request'
            );
            inbound = receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment'));
        }

        assertProcessed(inbound);
        Payment__c after = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PROCESSING, after.Status__c);
        Assert.areEqual(owner.Id, after.OwnerId, 'Ownership is unchanged');
    }

    // AWS now sends proof of payment as documentId (the id the download endpoint takes); older names still work
    @IsTest
    static void proofOfPaymentAcceptsDocumentIdFileIdAndFileUnderscoreId() {
        String json =
            '{"payment":{"proofOfPayment":{"documents":[' +
            '{"title":"2.pdf","documentId":"01137615-9a1c-462a-8936-f78c0c1e9f4d"},' +
            '{"title":"1.pdf","fileId":"file-1"},' +
            '{"title":"0.pdf","file_id":"file-0"},' +
            '{"title":"no-id.pdf"}' +
            ']}}}';

        List<AdditionalPaymentService.ProofOfPaymentDocument> documents = AdditionalPaymentService.parseProofOfPayment(
            AdditionalPaymentResponseHandler.buildProofOfPayment(new InboundForm_JSONParser(json))
        );

        Assert.areEqual(3, documents.size(), 'A document without any id is skipped');
        Assert.areEqual('2.pdf', documents[0].title);
        Assert.areEqual('01137615-9a1c-462a-8936-f78c0c1e9f4d', documents[0].fileId);
        Assert.areEqual('file-1', documents[1].fileId);
        Assert.areEqual('file-0', documents[2].fileId);
    }

    @IsTest
    static void parsesAmountsAndUkDates() {
        Assert.areEqual(1250.00, AdditionalPaymentResponseHandler.parseAmount('£1,250.00'));
        Assert.areEqual(60.00, AdditionalPaymentResponseHandler.parseAmount('£60'));
        Assert.isNull(AdditionalPaymentResponseHandler.parseAmount(''));
        Assert.isNull(AdditionalPaymentResponseHandler.parseAmount('£'));
        // 23:30 UTC in summer is already the next day in the UK
        Assert.areEqual(
            Date.newInstance(2026, 7, 1),
            AdditionalPaymentResponseHandler.toUkDate(Datetime.newInstanceGmt(2026, 6, 30, 23, 30, 0))
        );
        Assert.isNull(AdditionalPaymentResponseHandler.toUkDate(null));
    }

    private static User createUser(String alias) {
        User user = new User(
            ProfileId = [
                SELECT Id
                FROM Profile
                WHERE Name IN ('Minimum Access - Salesforce', 'Standard User')
                ORDER BY Name
                LIMIT 1
            ]
            .Id,
            Username = alias + '.' + UserInfo.getOrganizationId() + '@example.com.syeia',
            Email = alias + '@example.com',
            LastName = alias,
            Alias = alias,
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert user;
        }
        return user;
    }

    // Read on the given objects only, so the user can own records (as a Case Officer does)
    private static void grantRead(Id userId, List<String> objectNames) {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
            PermissionSet holder = new PermissionSet(
                Name = 'Test_Payment_Read_' + unique,
                Label = 'Test Payment Read ' + unique
            );
            insert holder;
            List<ObjectPermissions> permissions = new List<ObjectPermissions>();
            for (String objectName : objectNames) {
                permissions.add(
                    new ObjectPermissions(
                        ParentId = holder.Id,
                        SobjectType = objectName,
                        PermissionsRead = true,
                        PermissionsCreate = false,
                        PermissionsEdit = false,
                        PermissionsDelete = false,
                        PermissionsViewAllRecords = false,
                        PermissionsModifyAllRecords = false
                    )
                );
            }
            insert permissions;
            insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = holder.Id);
        }
    }

    // Assigns the Case to a new active user, as when a Case Officer takes the Case from the queue
    private static User assignCaseOfficer(String alias) {
        User officer = createUser(alias);
        grantRead(officer.Id, new List<String>{ 'Case__c' });
        CaseTriggerHelper.disableProcessing();
        update new Case__c(Id = getCase().Id, OwnerId = officer.Id);
        CaseTriggerHelper.enableProcessing();
        return officer;
    }

    // Runs the handler again in the same test (receive() uses the single startTest/stopTest)
    private static InboundForm_Processor.ProcessingResult receiveAgain(String payload) {
        InboundForm_Processor.ProcessingResult result = new InboundForm_Processor.ProcessingResult(null);
        AdditionalPaymentResponseHandler.handle(new InboundForm_JSONParser(payload), result);
        return result;
    }

    private static void assertNotified(User officer, Integer expectedCount) {
        List<AdditionalPaymentResponseHandler.SentNotification> sent = AdditionalPaymentResponseHandler.sentNotifications;
        Assert.areEqual(expectedCount, sent.size(), 'Notifications sent');
        for (AdditionalPaymentResponseHandler.SentNotification notification : sent) {
            Assert.areEqual(officer.Id, notification.recipientId, 'Only the assigned Case Officer is notified');
            Assert.areEqual(getCase().Id, notification.targetId, 'The notification opens the Case');
            Assert.areEqual('Payment information updated: S3700045', notification.title);
            Assert.areEqual(
                'The payment information has been updated. Please check the Case for full details.',
                notification.body
            );
        }
    }

    // SYEIA-2466 AC2: bank transfer chosen, then confirmed - one notification per status change
    @IsTest
    static void bacsStatusChangesNotifyAssignedCaseOfficer() {
        User officer = assignCaseOfficer('apco1');
        String caseStatusBefore = getCase().Status__c;

        assertProcessed(receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')));
        assertNotified(officer, 1);

        assertProcessed(receiveAgain(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Paid')));
        assertNotified(officer, 2);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, getRequest(REQUEST_KEY).Status__c);
        Assert.areEqual(caseStatusBefore, getCase().Status__c, 'Case status must not change');
    }

    // SYEIA-2466 AC2: BACS confirmed without a Processing event first - one notification
    @IsTest
    static void bacsPaidDirectlyFromRequestedNotifiesOnce() {
        User officer = assignCaseOfficer('apco5');
        Assert.areEqual(AdditionalPaymentService.STATUS_REQUESTED, getRequest(REQUEST_KEY).Status__c);

        assertProcessed(receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Paid')));

        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, request.Status__c, 'Requested -> Paid for BACS');
        Assert.areEqual('BACS', request.Payment_Method__c);
        assertNotified(officer, 1);
    }

    // SYEIA-2466 AC1: card payment goes straight to Paid - one notification
    @IsTest
    static void cardPaymentNotifiesAssignedCaseOfficer() {
        User officer = assignCaseOfficer('apco2');

        assertProcessed(receive(cardPayload(REQUEST_KEY, 'Paid')));

        assertNotified(officer, 1);
    }

    // Repeated, late and withdrawn-request events change no status, so they never notify again
    @IsTest
    static void eventsWithoutStatusChangeDoNotNotify() {
        User officer = assignCaseOfficer('apco3');

        assertProcessed(receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')));
        assertProcessed(receiveAgain(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')));
        assertNotified(officer, 1);

        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_PAID);
        assertProcessed(receiveAgain(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Paid')));
        assertNotified(officer, 1);

        setStatus(OTHER_KEY, AdditionalPaymentService.STATUS_WITHDRAWN);
        receiveAgain(cardPayload(OTHER_KEY, 'Paid'));
        errorsOf(receiveAgain(bacsPayload('99999999-0000-4000-8000-000000000000', APPLICATION_ID, 'Paid')));
        assertNotified(officer, 1);
    }

    @IsTest
    static void queueOwnedOrInactiveOwnerIsNotNotified() {
        Group newCasesQueue = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'New_Cases' LIMIT 1];
        CaseTriggerHelper.disableProcessing();
        update new Case__c(Id = getCase().Id, OwnerId = newCasesQueue.Id);
        CaseTriggerHelper.enableProcessing();
        Assert.areEqual(newCasesQueue.Id, getCaseOwner(), 'Case is unassigned (queue owned)');
        assertProcessed(receive(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Processing additional payment')));
        Assert.areEqual(0, AdditionalPaymentResponseHandler.sentNotifications.size(), 'No assigned Case Officer');
        Assert.areEqual(AdditionalPaymentService.STATUS_PROCESSING, getRequest(REQUEST_KEY).Status__c);

        User officer = assignCaseOfficer('apco4');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            update new User(Id = officer.Id, IsActive = false);
        }
        assertProcessed(receiveAgain(bacsPayload(REQUEST_KEY, APPLICATION_ID, 'Paid')));
        Assert.areEqual(0, AdditionalPaymentResponseHandler.sentNotifications.size(), 'Inactive owner');
        Assert.areEqual(
            AdditionalPaymentService.STATUS_PAID,
            getRequest(REQUEST_KEY).Status__c,
            'Update still applied'
        );
    }

    private static Id getCaseOwner() {
        return [SELECT OwnerId FROM Case__c WHERE Id = :getCase().Id].OwnerId;
    }

    // AWS sample: BACS auto-reconciliation (amount in pence; invoiceNumber saved from the earlier response)
    private static String bacsReconciledPayload(String invoiceNumber) {
        return '{"payment":{"amount":46200,"status":"PAID","currency":"GBP","receivedAt":"2026-12-24T11:57:51.692Z",' +
            '"paymentDate":"2026-10-07","bacsReference":"TRF202610071017","paymentReference":"' +
            invoiceNumber +
            '"},"formType":"S37","event_type":"BACS_PAYMENT_EVENT","applicationId":"' +
            APPLICATION_ID +
            '","invoiceNumber":"' +
            invoiceNumber +
            '","desnzReference":"S3700446","paymentVariance":{"varianceType":"UNDERPAID",' +
            '"expectedAmount":"£1950.00","receivedAmount":"£462.00","differenceAmount":"-£1488.00"}}';
    }

    private static void awaitingBacs(String key, String invoiceReference) {
        update new Payment__c(
            Id = getRequest(key).Id,
            Status__c = AdditionalPaymentService.STATUS_PROCESSING,
            Payment_Method__c = 'BACS',
            Transaction_Number__c = 'trx-987654321',
            Invoice_Reference__c = invoiceReference
        );
    }

    private static Map<Id, InboundForm_Processor.ProcessingResult> process(String payload) {
        Inbound_Request__c request = new Inbound_Request__c(Payload__c = payload, Status__c = 'Received');
        InboundRequestTriggerHelper.disableProcessing();
        insert request;
        InboundRequestTriggerHelper.enableProcessing();
        return InboundForm_Processor.processRequests(
            new List<Inbound_Request__c>{ [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id] }
        );
    }

    @IsTest
    static void bacsReconciliationMarksAdditionalPaymentPaidAndLeavesApplicationFeeAlone() {
        awaitingBacs(REQUEST_KEY, 'INV04/S3700446');
        User officer = assignCaseOfficer('apco5');
        Case__c caseBefore = [SELECT Payment_Date__c, Payment__c FROM Case__c WHERE Id = :getCase().Id];
        Payment__c feeBefore = [
            SELECT Status__c, Total_Amount__c, Payment_Date__c
            FROM Payment__c
            WHERE Id = :caseBefore.Payment__c
        ];

        Test.startTest();
        InboundForm_Processor.ProcessingResult result = process(bacsReconciledPayload('INV04/S3700446')).values()[0];
        Test.stopTest();

        assertProcessed(result);
        Assert.areEqual(AdditionalPaymentResponseHandler.BACS_EVENT_TYPE, result.formType);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_PAID, request.Status__c);
        Assert.areEqual(Decimal.valueOf('462.00'), request.Amount_Received__c, 'Amount arrives in pence');
        Assert.areEqual(Date.newInstance(2026, 12, 24), request.Date_Received__c, 'Date AWS reconciled it');
        Assert.areEqual('trx-987654321', request.Transaction_Number__c, 'bacsReference is not the transaction number');
        Assert.areEqual(1, AdditionalPaymentResponseHandler.sentNotifications.size());
        Assert.areEqual(officer.Id, AdditionalPaymentResponseHandler.sentNotifications[0].recipientId);

        Payment__c feeAfter = [
            SELECT Status__c, Total_Amount__c, Payment_Date__c
            FROM Payment__c
            WHERE Id = :feeBefore.Id
        ];
        Assert.areEqual(feeBefore, feeAfter, 'The application fee payment must not change');
        Assert.areEqual(caseBefore.Payment_Date__c, getCaseRecord().Payment_Date__c, 'The Case must not change');
        Assert.areEqual(
            AdditionalPaymentService.STATUS_REQUESTED,
            getRequest(OTHER_KEY).Status__c,
            'Other requests are untouched'
        );

        // A repeat of the same event changes nothing and does not notify again
        assertProcessed(process(bacsReconciledPayload('INV04/S3700446')).values()[0]);
        Assert.areEqual(1, AdditionalPaymentResponseHandler.sentNotifications.size());
    }

    @IsTest
    static void bacsEventForUnknownInvoiceIsLeftToTheApplicationFeeHandler() {
        awaitingBacs(REQUEST_KEY, 'INV04/S3700446');
        InboundForm_Processor.ProcessingResult result = new InboundForm_Processor.ProcessingResult(null);

        Boolean handled = AdditionalPaymentResponseHandler.handleBacsPayment(
            new InboundForm_JSONParser(bacsReconciledPayload('INV01/S3700446')),
            result
        );

        Assert.isFalse(handled);
        Assert.isTrue(result.success);
        Assert.areEqual(AdditionalPaymentService.STATUS_PROCESSING, getRequest(REQUEST_KEY).Status__c);
    }

    @IsTest
    static void bacsReconciliationForWithdrawnRequestIsFlaggedNotApplied() {
        awaitingBacs(REQUEST_KEY, 'INV04/S3700446');
        setStatus(REQUEST_KEY, AdditionalPaymentService.STATUS_WITHDRAWN);
        InboundForm_Processor.ProcessingResult result = new InboundForm_Processor.ProcessingResult(null);

        Assert.isTrue(
            AdditionalPaymentResponseHandler.handleBacsPayment(
                new InboundForm_JSONParser(bacsReconciledPayload('INV04/S3700446')),
                result
            )
        );

        Assert.isTrue(result.success);
        Assert.isTrue(result.hasWarnings());
        Assert.isTrue(result.warnings[0].startsWith(AdditionalPaymentResponseHandler.INVESTIGATE_PREFIX));
        Assert.isTrue(result.warnings[0].contains('bacsReference=TRF202610071017'), result.warnings[0]);
        Payment__c request = getRequest(REQUEST_KEY);
        Assert.areEqual(AdditionalPaymentService.STATUS_WITHDRAWN, request.Status__c);
        Assert.isNull(request.Amount_Received__c);
    }

    @IsTest
    static void bacsReconciliationRejectsUnsupportedStatus() {
        awaitingBacs(REQUEST_KEY, 'INV04/S3700446');
        InboundForm_Processor.ProcessingResult result = new InboundForm_Processor.ProcessingResult(null);

        AdditionalPaymentResponseHandler.handleBacsPayment(
            new InboundForm_JSONParser(bacsReconciledPayload('INV04/S3700446').replace('"PAID"', '"FAILED"')),
            result
        );

        Assert.isTrue(errorsOf(result).contains('Unsupported BACS payment status'));
        Assert.areEqual(AdditionalPaymentService.STATUS_PROCESSING, getRequest(REQUEST_KEY).Status__c);
    }

    private static Case__c getCaseRecord() {
        return [SELECT Payment_Date__c FROM Case__c WHERE Id = :getCase().Id];
    }
}
