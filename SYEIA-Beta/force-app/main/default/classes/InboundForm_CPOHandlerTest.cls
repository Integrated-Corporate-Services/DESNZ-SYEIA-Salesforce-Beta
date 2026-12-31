/**
 * Tests for the CPO inbound form type - InboundForm_CPOConfig and
 * InboundForm_CPOHandler. Drives the real processor with the Applicant Portal
 * CPO payload and asserts the Case plus every child record it should produce.
 */
@IsTest
private class InboundForm_CPOHandlerTest {

    private static final String APPLICATION_ID = '39f86323-107f-49f6-9b0d-89cd8abeedd5';
    private static final String DESNZ_REF = 'CPO09998';

    /**
     * Moving a new CPO case to Pre-application is a status change, which makes
     * CaseTriggerHelper enqueue Application_StatusUpdateQueueable to notify the
     * Applicant Portal. These settings and the mock below keep that outbound
     * callout working inside the test context.
     */
    @TestSetup
    static void setupData() {
        insert new SalesforceSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Endpoint_Url__c = 'https://example.my.salesforce.com/services/oauth2/token',
            client_id__c = 'CLIENT_ID_SAMPLE',
            client_secret__c = 'CLIENT_SECRET_SAMPLE',
            grant_type__c = 'client_credentials'
        );
    }

    private class MockHttpResponseGenerator implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            if (req.getEndpoint().contains('/oauth2/token')) {
                res.setBody('{"access_token":"mock_token"}');
            } else {
                res.setBody('{"success":true}');
            }
            return res;
        }
    }

    // ========================================================================
    // TEST DATA
    // ========================================================================

    private static String getCpoJson() {
        return getCpoJson('request-meeting');
    }

    /**
     * The pre-submission (DRAFT) payload, shaped as the Applicant Portal sends
     * it. It carries the same desnzRef as the SUBMITTED payload above, which is
     * what ties the two together, and differs from it in every way that matters
     * to the mapping: the organisation is in organisationName rather than
     * applicantName, the contact and its address are nested under "contact"
     * with line1/townCity rather than addressLine1/city, and the meeting answer
     * is a sentence rather than a kebab-case token.
     */
    private static String getDraftJson() {
        return getDraftJson('Yes, I’ve had this meeting');
    }

    private static String getDraftJson(String meetingAnswer) {
        return '{' +
            '"status": "DRAFT",' +
            '"eventId": "c6b24921-53c0-4c08-920c-9f6127ed96c1",' +
            '"desnzRef": "' + DESNZ_REF + '",' +
            '"formType": "CPO",' +
            '"sections": {' +
              '"applicantDetails": {' +
                '"email": null,' +
                '"phone": null,' +
                '"address": {"line1": null, "line2": null, "county": null,' +
                  '"postcode": null, "townCity": null},' +
                '"contact": {' +
                  '"name": "Vinoth Durairaj",' +
                  '"email": "vinoth.d@example.gov.uk",' +
                  '"phone": null,' +
                  '"address": {"line1": "Address Line 1", "line2": "Address Line 2",' +
                    '"county": null, "postcode": "CV24ZT", "townCity": "Coventry"}},' +
                '"applicantName": null,' +
                '"organisationId": "33333333-3333-3333-3333-333333333333",' +
                '"organisationName": "National Grid Electricity Transmission",' +
                '"additionalContacts": ["legal@example.gov.uk"],' +
                '"contactDetailsConfirmed": true},' +
              '"preSubmissionMeeting": {"answer": "' + meetingAnswer + '",' +
                '"reason": null, "requested": false}},' +
            '"eventType": "CPO_PRE_SUBMISSION_MEETING_COMPLETED",' +
            '"occurredAt": "2026-12-10T09:59:13.488Z",' +
            '"applicationId": "' + APPLICATION_ID + '",' +
            '"correlationId": "fd4c7262-840e-47b5-9f1c-5fcf87244589"' +
        '}';
    }

    private static String getCpoJson(String meetingAnswer) {
        String answerJson = meetingAnswer == null
            ? 'null'
            : '"' + meetingAnswer + '"';

        return '{' +
            '"status": "SUBMITTED",' +
            '"desnzRef": "' + DESNZ_REF + '",' +
            '"formType": "CPO",' +
            '"metadata": {"source": "SYEIA", "schemaVersion": 1},' +
            '"sections": {' +
                '"orderDetails": {"purpose": "TestCPO", "orderName": "34123"},' +
                '"recordNotices": {' +
                    '"siteNotice": {' +
                        '"documents": [{' +
                            '"category": "CPO_SITE_NOTICES",' +
                            '"filename": "SiteNotice.docx",' +
                            '"documentId": "4933fc36-46ce-481e-b701-6219d156f1b3",' +
                            '"fileSizeBytes": "677126",' +
                            '"fileContentType": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"' +
                        '}],' +
                        '"mostRecentDisplayedOn": "2026-03-27"' +
                    '},' +
                    '"orderMapsUrl": "https://www.test.com",' +
                    '"statementOfService": {' +
                        '"documents": [{' +
                            '"category": "CPO_QUALIFYING_PERSON_NOTICES",' +
                            '"filename": "Served.png",' +
                            '"documentId": "53bf8e5d-9652-404d-8f04-8a5127e2bfc1",' +
                            '"fileSizeBytes": "97344",' +
                            '"fileContentType": "image/png"' +
                        '}],' +
                        '"lastPersonServedOn": "2026-03-27"' +
                    '},' +
                    '"inspectionAddresses": [' +
                        '{' +
                            '"address": {"line1": "TestCPO", "line2": null, "county": null,' +
                                '"postcode": "BN14JZ", "townCity": "brighton"},' +
                            '"displayOrder": 0,' +
                            '"availableFrom": "2026-03-27"' +
                        '},' +
                        '{' +
                            '"address": {"line1": "TestCPO2", "line2": null, "county": null,' +
                                '"postcode": "BN14JZ", "townCity": "London"},' +
                            '"displayOrder": 1,' +
                            '"availableFrom": "2026-03-27"' +
                        '}' +
                    '],' +
                    '"newspaperPublications": [' +
                        '{' +
                            '"documents": {' +
                                '"category": "CPO_NEWSPAPER_NOTICES",' +
                                '"filename": "first.png",' +
                                '"documentId": "e0bb8607-148c-41f2-8f22-44b77ad02649",' +
                                '"fileSizeBytes": "1952337",' +
                                '"fileContentType": "image/png"' +
                            '},' +
                            '"publishedOn": "2026-03-27",' +
                            '"publicationNumber": 1' +
                        '},' +
                        '{' +
                            '"documents": {' +
                                '"category": "CPO_NEWSPAPER_NOTICES",' +
                                '"filename": "second.docx",' +
                                '"documentId": "6482a2f3-08a7-43c8-96dc-11b0a6dec434",' +
                                '"fileSizeBytes": "677126",' +
                                '"fileContentType": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"' +
                            '},' +
                            '"publishedOn": "2026-04-03",' +
                            '"publicationNumber": 2' +
                        '}' +
                    ']' +
                '},' +
                '"orderDocuments": [' +
                    '{"category": "CPO_ORDER_DOCUMENTS", "filename": "order1.docx",' +
                        '"documentId": "1c830f9b-35cd-4ac7-9600-d1a5c7f5fc6d",' +
                        '"fileSizeBytes": "677126", "fileContentType": "application/msword"},' +
                    '{"category": "CPO_ORDER_DOCUMENTS", "filename": "order2.png",' +
                        '"documentId": "b8053611-2cc6-48a9-b2a6-ae3a86531588",' +
                        '"fileSizeBytes": "1952337", "fileContentType": "image/png"},' +
                    '{"category": "CPO_STATEMENT_OF_REASONS", "filename": "reasons.pdf",' +
                        '"documentId": "362f8cd5-4913-42e0-8a83-15965a6c6f7d",' +
                        '"fileSizeBytes": "117982", "fileContentType": "application/pdf"},' +
                    '{"category": "CPO_ADDITIONAL_DOCUMENTS", "filename": "extra.png",' +
                        '"documentId": "be5b3ef0-0857-440e-9a3b-d8a043cb6920",' +
                        '"fileSizeBytes": "92077", "fileContentType": "image/png"}' +
                '],' +
                '"projectOverview": {"projectName": "TestCPO", "projectSummary": "TestCPO summary"},' +
                '"applicantDetails": {' +
                    '"role": "APPLICANT",' +
                    '"email": "applicant@example.gov.uk",' +
                    '"phone": null,' +
                    '"address": {"city": "Brighton", "county": "East sussex", "postcode": "BN14JZ",' +
                        '"addressLine1": "brunswick row", "addressLine2": null},' +
                    '"operatorRef": "TestCPO",' +
                    '"applicantName": "Electricity North West test",' +
                    '"organisationId": "11111111-1111-1111-1111-111111111111",' +
                    '"contactPersonId": "dff1f147-131c-4510-b17c-752188891e0a",' +
                    '"additionalContacts": [],' +
                    '"applicantContactName": "Test Contact"' +
                '},' +
                '"executiveSummary": {' +
                    '"documents": [{' +
                        '"category": "CPO_EXECUTIVE_SUMMARY",' +
                        '"filename": "exec.png",' +
                        '"documentId": "a026b40b-5b66-4925-8528-601624fe65a5",' +
                        '"fileSizeBytes": "1952337",' +
                        '"fileContentType": "image/png"' +
                    '}]' +
                '},' +
                '"preSubmissionMeeting": {"answer": ' + answerJson + ', "reason": null}' +
            '},' +
            '"eventType": "SUBMITTED",' +
            '"submittedAt": "2026-11-13T10:30:02.688Z",' +
            '"submittedBy": {"email": "applicant@example.gov.uk",' +
                '"userId": "79efaeb7-5dab-456e-9ade-5cac0b75430b",' +
                '"fullName": "Test Contact", "lastName": "Contact", "firstName": "Test"},' +
            '"applicationId": "' + APPLICATION_ID + '"' +
        '}';
    }

    /**
     * Insert the request with the trigger disabled, then run the processor
     * directly so the payload is not processed twice.
     */
    private static InboundForm_Processor.ProcessingResult process(String payload) {
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = payload,
            Status__c = 'Received'
        );

        InboundRequestTriggerHelper.disableProcessing();
        insert request;
        InboundRequestTriggerHelper.enableProcessing();

        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();

        Test.setMock(HttpCalloutMock.class, new MockHttpResponseGenerator());

        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(new List<Inbound_Request__c>{ request });
        Test.stopTest();

        return results.values()[0];
    }

    /**
     * Run two payloads for the same application one after the other, the way
     * they arrive in life.
     */
    private static void processSequentially(String firstPayload, String secondPayload) {
        Inbound_Request__c first = new Inbound_Request__c(
            Payload__c = firstPayload,
            Status__c = 'Received'
        );
        Inbound_Request__c second = new Inbound_Request__c(
            Payload__c = secondPayload,
            Status__c = 'Received'
        );

        InboundRequestTriggerHelper.disableProcessing();
        insert new List<Inbound_Request__c>{ first, second };
        InboundRequestTriggerHelper.enableProcessing();

        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();

        Test.setMock(HttpCalloutMock.class, new MockHttpResponseGenerator());

        Test.startTest();
        InboundForm_Processor.processRequests(new List<Inbound_Request__c>{ first });
        InboundForm_Processor.processRequests(new List<Inbound_Request__c>{ second });
        Test.stopTest();
    }

    private static List<Case__c> getAllCpoCases() {
        return [
            SELECT Id, Name, Status__c, DNO_Name__c, Applicant_Reference__c,
                   Pre_Application_Meeting_Status__c, Pre_Application_Date__c,
                   Date_of_Application__c
            FROM Case__c
            WHERE Name = :DESNZ_REF
        ];
    }

    private static Case__c getCpoCase() {
        return [
            SELECT Id, Name, AWS_Application_Id__c, Case_Type__c, Status__c,
                   Project_name__c, Project_Description__c, DNO__c, DNO_Name__c,
                   Applicant_Reference__c, Newspaper_First_Published_Date__c,
                   Newspaper_Second_Published_Date__c, Order_Title__c,
                   Order_Purpose__c, Public_Notice_Website_URL__c,
                   Site_Notice_Date__c, Statement_of_Service_Date__c
            FROM Case__c
            WHERE AWS_Application_Id__c = :APPLICATION_ID
            LIMIT 1
        ];
    }

    // ========================================================================
    // REGISTRY
    // ========================================================================

    @IsTest
    static void cpoFormTypeIsRegisteredAndActive() {
        InboundForm_ConfigRegistry.clearCache();

        Test.startTest();
        InboundForm_MappingConfig.FormTypeConfig config =
            InboundForm_ConfigRegistry.getConfig('CPO');
        Test.stopTest();

        Assert.isNotNull(config, 'CPO should be registered in the config registry');
        Assert.isTrue(
            InboundForm_ConfigRegistry.isFormTypeSupported('CPO'),
            'CPO should be an active form type'
        );
        Assert.areEqual('Case__c', config.primaryObject, 'CPO primary object should be Case__c');
        Assert.areEqual(
            'Compulsory_Purchase_Order',
            config.primaryRecordType,
            'CPO should use the Compulsory_Purchase_Order record type'
        );
        Assert.areEqual(9, config.collections.size(), 'CPO should define 9 collections');
    }

    // ========================================================================
    // CASE
    // ========================================================================

    @IsTest
    static void createsCaseFromPayload() {
        InboundForm_Processor.ProcessingResult result = process(getCpoJson());

        Assert.isTrue(result.success, 'Processing should succeed. Errors: ' + result.errors);
        Assert.areEqual('CPO', result.formType, 'Form type should resolve to CPO');

        Case__c cpoCase = getCpoCase();
        Assert.areEqual(DESNZ_REF, cpoCase.Name, 'Case name should come from desnzRef');
        Assert.areEqual(
            'Compulsory Purchase Order',
            cpoCase.Case_Type__c,
            'Case type should be set by the handler'
        );
        Assert.areEqual('TestCPO', cpoCase.Project_name__c, 'Project name should be mapped');
        Assert.areEqual(
            'TestCPO summary',
            cpoCase.Project_Description__c,
            'Project summary should be mapped'
        );
        Assert.areEqual(
            'Electricity North West test',
            cpoCase.DNO_Name__c,
            'Applicant name should be mapped to DNO_Name__c'
        );
        Assert.areEqual(
            'TestCPO',
            cpoCase.Applicant_Reference__c,
            'operatorRef should be mapped to Applicant_Reference__c'
        );
        Assert.isNotNull(cpoCase.DNO__c, 'DNO__c should point at the applicant organisation');
    }

    @IsTest
    static void setsNewspaperPublishedDatesOnCase() {
        process(getCpoJson());

        Case__c cpoCase = getCpoCase();
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            cpoCase.Newspaper_First_Published_Date__c,
            'First published date should come from publication 1'
        );
        Assert.areEqual(
            Date.newInstance(2026, 4, 3),
            cpoCase.Newspaper_Second_Published_Date__c,
            'Second published date should come from publication 2'
        );
    }

    /**
     * The order and public notice details are held on CPO_Order_Details__c and
     * CPO_Record_Notices__c, but the Project Information and Public Notices
     * sections of the CPO case page read them as Case fields, so they are
     * copied onto the Case as well.
     */
    @IsTest
    static void copiesOrderAndNoticeDetailsOntoCase() {
        process(getCpoJson());

        Case__c cpoCase = getCpoCase();
        Assert.areEqual('34123', cpoCase.Order_Title__c, 'Order name should reach the Case');
        Assert.areEqual(
            'TestCPO',
            cpoCase.Order_Purpose__c,
            'Order purpose should reach the Case'
        );
        Assert.areEqual(
            'https://www.test.com',
            cpoCase.Public_Notice_Website_URL__c,
            'Order maps URL should reach the Case as the public notice website'
        );
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            cpoCase.Site_Notice_Date__c,
            'Site notice date should reach the Case'
        );
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            cpoCase.Statement_of_Service_Date__c,
            'Statement of service date should reach the Case'
        );
    }

    // ========================================================================
    // STATUS
    // ========================================================================

    @IsTest
    static void usesPreApplicationStatusForDraftPayload() {
        process(getDraftJson());

        Assert.areEqual(
            'Pre-application',
            getCpoCase().Status__c,
            'A DRAFT payload should start the case at Pre-application'
        );
    }

    @IsTest
    static void usesApplicationReceivedStatusWhenMeetingNotNeeded() {
        process(getCpoJson('not-needed'));

        Assert.areEqual(
            'Application Received',
            getCpoCase().Status__c,
            'With no meeting the case should start at Application Received'
        );
    }

    /**
     * The status comes from the payload's own "status", not from the meeting
     * answer. A live submission routinely reports that the applicant had a
     * pre-submission meeting - the real CPO00139 payload does - and that must
     * not open the case at Pre-application.
     */
    @IsTest
    static void submittedPayloadIsApplicationReceivedEvenAfterAMeeting() {
        process(getCpoJson('had-meeting'));

        Assert.areEqual(
            'Application Received',
            getCpoCase().Status__c,
            'A SUBMITTED payload is a live application whatever the meeting answer says'
        );
    }

    // ========================================================================
    // PRE-SUBMISSION MEETING
    // ========================================================================

    @IsTest
    static void translatesMeetingAnswerToPicklistValue() {
        process(getCpoJson('request-meeting'));

        List<CPO_Pre_Submission_Meeting__c> meetings = [
            SELECT Answer__c, Reason__c
            FROM CPO_Pre_Submission_Meeting__c
        ];

        Assert.areEqual(1, meetings.size(), 'One pre-submission meeting record is expected');
        Assert.areEqual(
            'Meeting Requested',
            meetings[0].Answer__c,
            'request-meeting should translate to the Meeting Requested picklist value'
        );
    }

    @IsTest
    static void leavesAnswerBlankForUnrecognisedValue() {
        InboundForm_Processor.ProcessingResult result = process(getCpoJson('something-new'));

        Assert.isTrue(
            result.success,
            'An unknown answer should not fail the payload. Errors: ' + result.errors
        );

        List<CPO_Pre_Submission_Meeting__c> meetings = [
            SELECT Answer__c FROM CPO_Pre_Submission_Meeting__c
        ];
        Assert.areEqual(1, meetings.size(), 'The meeting record should still be created');
        Assert.isNull(
            meetings[0].Answer__c,
            'An unrecognised answer should be left blank rather than rejected'
        );
    }

    @IsTest
    static void translatesAnswerVariants() {
        Assert.areEqual(
            'Meeting Requested',
            InboundForm_CPOHandler.translateMeetingAnswer('REQUEST_MEETING'),
            'Casing and underscores should be ignored'
        );
        Assert.areEqual(
            'Had Meeting',
            InboundForm_CPOHandler.translateMeetingAnswer('had-meeting'),
            'had-meeting should map to Had Meeting'
        );
        Assert.areEqual(
            'Not Needed',
            InboundForm_CPOHandler.translateMeetingAnswer('Not Needed'),
            'Picklist values should pass through'
        );
        Assert.isNull(
            InboundForm_CPOHandler.translateMeetingAnswer(null),
            'A null answer should translate to null'
        );
        Assert.isNull(
            InboundForm_CPOHandler.translateMeetingAnswer('unmapped'),
            'An unmapped answer should translate to null'
        );
    }

    // ========================================================================
    // ORDER DETAILS AND RECORD NOTICES
    // ========================================================================

    @IsTest
    static void createsOrderDetailsAndRecordNotices() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        List<CPO_Order_Details__c> orderDetails = [
            SELECT Order_Name__c, Purpose__c FROM CPO_Order_Details__c WHERE Case__c = :caseId
        ];
        Assert.areEqual(1, orderDetails.size(), 'One order details record is expected');
        Assert.areEqual('34123', orderDetails[0].Order_Name__c, 'Order name should be mapped');
        Assert.areEqual('TestCPO', orderDetails[0].Purpose__c, 'Purpose should be mapped');

        List<CPO_Record_Notices__c> recordNotices = [
            SELECT Order_Maps_URL__c, Site_Notice_Date__c, Statement_of_Service_Date__c
            FROM CPO_Record_Notices__c
            WHERE Case__c = :caseId
        ];
        Assert.areEqual(1, recordNotices.size(), 'One record notices record is expected');
        Assert.areEqual(
            'https://www.test.com',
            recordNotices[0].Order_Maps_URL__c,
            'Order maps URL should be mapped'
        );
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            recordNotices[0].Site_Notice_Date__c,
            'Site notice date should come from siteNotice.mostRecentDisplayedOn'
        );
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            recordNotices[0].Statement_of_Service_Date__c,
            'Statement of service date should come from statementOfService.lastPersonServedOn'
        );
    }

    // ========================================================================
    // INSPECTION LOCATIONS
    // ========================================================================

    @IsTest
    static void createsInspectionLocationsLinkedToAddresses() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        List<CPO_Inspection_Location__c> locations = [
            SELECT Id, Display_Order__c, Available_From__c, Record_Notices__c,
                   Address__c, Address__r.Address_Line1__c, Address__r.Town_City__c,
                   Address__r.Postcode__c
            FROM CPO_Inspection_Location__c
            WHERE Case__c = :caseId
            ORDER BY Display_Order__c ASC
        ];

        Assert.areEqual(2, locations.size(), 'Two inspection locations are expected');

        Assert.areEqual(0, locations[0].Display_Order__c, 'First location display order is 0');
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            locations[0].Available_From__c,
            'Available from should be mapped'
        );
        Assert.isNotNull(locations[0].Address__c, 'First location should link to an address');
        Assert.areEqual(
            'TestCPO',
            locations[0].Address__r.Address_Line1__c,
            'First location should link to the address with the matching display order'
        );
        Assert.areEqual(
            'brighton',
            locations[0].Address__r.Town_City__c,
            'Town/city should be mapped from address.townCity'
        );

        Assert.areEqual(1, locations[1].Display_Order__c, 'Second location display order is 1');
        Assert.areEqual(
            'TestCPO2',
            locations[1].Address__r.Address_Line1__c,
            'Second location should link to its own address'
        );
        Assert.areEqual(
            'London',
            locations[1].Address__r.Town_City__c,
            'Second address town/city should be mapped'
        );

        for (CPO_Inspection_Location__c location : locations) {
            Assert.isNotNull(
                location.Record_Notices__c,
                'Inspection locations should link to the record notices record'
            );
        }
    }

    // ========================================================================
    // NEWSPAPER PUBLICATIONS
    // ========================================================================

    @IsTest
    static void createsNewspaperPublicationsLinkedToRecordNotices() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        List<CPO_Newspaper_Notice_Publication__c> publications = [
            SELECT Id, Publication_Number__c, Published_On__c, Record_Notices__c,
                   Source_Publication_Id__c
            FROM CPO_Newspaper_Notice_Publication__c
            WHERE Case__c = :caseId
            ORDER BY Publication_Number__c ASC
        ];

        Assert.areEqual(2, publications.size(), 'Two newspaper publications are expected');
        Assert.areEqual(1, publications[0].Publication_Number__c, 'First publication number is 1');
        Assert.areEqual(
            Date.newInstance(2026, 3, 27),
            publications[0].Published_On__c,
            'First publication date should be mapped'
        );
        Assert.areEqual(
            'e0bb8607-148c-41f2-8f22-44b77ad02649',
            publications[0].Source_Publication_Id__c,
            'Source publication id should come from the nested document id'
        );
        Assert.areEqual(2, publications[1].Publication_Number__c, 'Second publication number is 2');

        for (CPO_Newspaper_Notice_Publication__c publication : publications) {
            Assert.isNotNull(
                publication.Record_Notices__c,
                'Publications should link to the record notices record'
            );
        }
    }

    // ========================================================================
    // DOCUMENTS
    // ========================================================================

    @IsTest
    static void capturesEveryDocumentGroup() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        List<CPO_Newspaper_Publication_Document__c> documents = [
            SELECT AWS_Document_Id__c, Category__c, File_Name__c, Content_Type__c,
                   File_Size_Bytes__c, Newspaper_Publication__c, Source_Publication_Number__c
            FROM CPO_Newspaper_Publication_Document__c
            WHERE Case__c = :caseId
        ];

        Assert.areEqual(
            9,
            documents.size(),
            '9 documents are expected: 1 site notice, 1 statement of service, ' +
            '4 order documents, 1 executive summary and 2 newspaper notices'
        );

        Map<String, Integer> countByCategory = new Map<String, Integer>();
        Integer linkedToPublication = 0;

        for (CPO_Newspaper_Publication_Document__c document : documents) {
            Integer running = countByCategory.containsKey(document.Category__c)
                ? countByCategory.get(document.Category__c)
                : 0;
            countByCategory.put(document.Category__c, running + 1);

            if (document.Newspaper_Publication__c != null) {
                linkedToPublication++;
            }

            Assert.isNotNull(
                document.AWS_Document_Id__c,
                'Every document must carry its AWS document id'
            );
        }

        Assert.areEqual(1, countByCategory.get('CPO_SITE_NOTICES'), 'One site notice document');
        Assert.areEqual(
            1,
            countByCategory.get('CPO_QUALIFYING_PERSON_NOTICES'),
            'One statement of service document'
        );
        Assert.areEqual(2, countByCategory.get('CPO_ORDER_DOCUMENTS'), 'Two order documents');
        Assert.areEqual(
            1,
            countByCategory.get('CPO_STATEMENT_OF_REASONS'),
            'One statement of reasons document'
        );
        Assert.areEqual(
            1,
            countByCategory.get('CPO_ADDITIONAL_DOCUMENTS'),
            'One additional document'
        );
        Assert.areEqual(
            1,
            countByCategory.get('CPO_EXECUTIVE_SUMMARY'),
            'One executive summary document'
        );
        Assert.areEqual(
            2,
            countByCategory.get('CPO_NEWSPAPER_NOTICES'),
            'Two newspaper notice documents'
        );

        Assert.areEqual(
            2,
            linkedToPublication,
            'Only the newspaper documents should be linked to a publication'
        );
    }

    @IsTest
    static void linksNewspaperDocumentsToTheRightPublication() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        for (CPO_Newspaper_Publication_Document__c document : [
            SELECT File_Name__c, Source_Publication_Number__c,
                   Newspaper_Publication__r.Publication_Number__c
            FROM CPO_Newspaper_Publication_Document__c
            WHERE Case__c = :caseId
            AND Newspaper_Publication__c != NULL
        ]) {
            Assert.areEqual(
                Decimal.valueOf(document.Source_Publication_Number__c),
                document.Newspaper_Publication__r.Publication_Number__c,
                'Document ' + document.File_Name__c +
                ' should be linked to the publication with the same number'
            );
        }
    }

    @IsTest
    static void skipsDocumentsWithoutADocumentId() {
        InboundForm_JSONParser parser = new InboundForm_JSONParser(
            '{"sections": {"orderDocuments": [' +
                '{"category": "CPO_ORDER_DOCUMENTS", "filename": "no-id.docx"},' +
                '{"category": "CPO_ORDER_DOCUMENTS", "filename": "has-id.docx",' +
                    '"documentId": "abc-123", "fileSizeBytes": "10"}' +
            ']}}'
        );

        Test.startTest();
        List<SObject> documents = InboundForm_CPOHandler.buildDocumentRecords(parser, null);
        Test.stopTest();

        Assert.areEqual(
            1,
            documents.size(),
            'A document with no documentId cannot be downloaded later, so it is skipped'
        );
        Assert.areEqual(
            'abc-123',
            ((CPO_Newspaper_Publication_Document__c) documents[0]).AWS_Document_Id__c,
            'The document with an id should be kept'
        );
    }

    // ========================================================================
    // APPLICANT PARTIES AND ADDRESS
    // ========================================================================

    @IsTest
    static void createsApplicantPartiesAndAddress() {
        process(getCpoJson());
        Id caseId = getCpoCase().Id;

        List<Party__c> parties = [
            SELECT Name, Party_Type__c, Email__c, Organisation__c,
                   Person_Identification__c, Application_Party_Id__c
            FROM Party__c
            WHERE Case__c = :caseId
            ORDER BY Party_Type__c ASC
        ];

        Assert.areEqual(2, parties.size(), 'An applicant organisation and a contact are expected');

        Party__c organisation = null;
        Party__c contact = null;
        for (Party__c party : parties) {
            if (party.Party_Type__c == 'DNO') {
                organisation = party;
            } else if (party.Party_Type__c == 'Representative') {
                contact = party;
            }
        }

        Assert.isNotNull(organisation, 'The applicant organisation should be created as a DNO party');
        Assert.areEqual(
            'Electricity North West test',
            organisation.Name,
            'Organisation name should come from applicantName'
        );

        Assert.isNotNull(contact, 'The applicant contact should be created');
        Assert.areEqual(
            'Test Contact',
            contact.Name,
            'Contact name should come from applicantContactName'
        );
        Assert.areEqual(
            'dff1f147-131c-4510-b17c-752188891e0a',
            contact.Person_Identification__c,
            'contactPersonId should be stored on the contact party'
        );

        List<Address__c> applicantAddresses = [
            SELECT Address_Line1__c, Town_City__c, County__c, Postcode__c
            FROM Address__c
            WHERE Party__c = :organisation.Id
        ];
        Assert.areEqual(1, applicantAddresses.size(), 'The applicant address is expected');
        Assert.areEqual(
            'brunswick row',
            applicantAddresses[0].Address_Line1__c,
            'Applicant address line 1 should be mapped from address.addressLine1'
        );
        Assert.areEqual(
            'Brighton',
            applicantAddresses[0].Town_City__c,
            'Applicant town/city should be mapped from address.city'
        );
        Assert.areEqual(
            'East sussex',
            applicantAddresses[0].County__c,
            'Applicant county should be mapped'
        );
    }

    // ========================================================================
    // VALIDATION
    // ========================================================================

    @IsTest
    static void rejectsPayloadWithoutApplicationId() {
        InboundForm_Processor.ProcessingResult result = process(
            '{"formType": "CPO", "desnzRef": "CPO1", "sections": {}}'
        );

        Assert.isFalse(result.success, 'A payload with no applicationId should fail');
        Assert.isTrue(
            String.join(result.errors, ' ').contains('applicationId'),
            'The error should name applicationId. Errors: ' + result.errors
        );
        Assert.areEqual(
            0,
            [SELECT COUNT() FROM Case__c WHERE Name = 'CPO1'],
            'No Case should be created when validation fails'
        );
    }

    @IsTest
    static void rejectsPayloadWithoutDesnzRef() {
        InboundForm_Processor.ProcessingResult result = process(
            '{"formType": "CPO", "applicationId": "' + APPLICATION_ID + '", "sections": {}}'
        );

        Assert.isFalse(result.success, 'A payload with no desnzRef should fail');
        Assert.isTrue(
            String.join(result.errors, ' ').contains('desnzRef'),
            'The error should name desnzRef. Errors: ' + result.errors
        );
    }

    @IsTest
    static void handlesPayloadWithOnlyMandatoryFields() {
        InboundForm_Processor.ProcessingResult result = process(
            '{"formType": "CPO", "desnzRef": "' + DESNZ_REF + '",' +
            '"applicationId": "' + APPLICATION_ID + '", "sections": {}}'
        );

        Assert.isTrue(
            result.success,
            'A minimal CPO payload should still create a Case. Errors: ' + result.errors
        );

        Case__c cpoCase = getCpoCase();
        Assert.areEqual(DESNZ_REF, cpoCase.Name, 'The Case should be created');
        Assert.areEqual(
            'Application Received',
            cpoCase.Status__c,
            'With no meeting section the status should default to Application Received'
        );
        Assert.areEqual(
            0,
            [SELECT COUNT() FROM CPO_Newspaper_Publication_Document__c],
            'No documents should be created from an empty sections object'
        );
    }

    // ========================================================================
    // TWO PAYLOADS, ONE CASE
    //
    // A CPO application arrives twice: a DRAFT at pre-submission and a
    // SUBMITTED one later. Both carry the same desnzRef and both must land on
    // a single Case, in whichever order they turn up.
    // ========================================================================

    @IsTest
    static void draftThenSubmittedProducesOneCase() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Assert.areEqual(
            1,
            getAllCpoCases().size(),
            'The two payloads for one application should produce a single Case'
        );
    }

    @IsTest
    static void submittedThenDraftProducesOneCase() {
        processSequentially(getCpoJson('had-meeting'), getDraftJson());

        Assert.areEqual(
            1,
            getAllCpoCases().size(),
            'Payload order should not matter - still one Case'
        );
    }

    @IsTest
    static void submissionAdvancesTheCaseOffPreApplication() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Assert.areEqual(
            'Application Received',
            getAllCpoCases()[0].Status__c,
            'The submission should move the case on from Pre-application'
        );
    }

    @IsTest
    static void lateDraftDoesNotPullTheStatusBack() {
        processSequentially(getCpoJson('had-meeting'), getDraftJson());

        Assert.areEqual(
            'Application Received',
            getAllCpoCases()[0].Status__c,
            'A DRAFT arriving after the submission must not regress the status'
        );
    }

    @IsTest
    static void secondPayloadDoesNotDuplicateChildRecords() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Id caseId = getAllCpoCases()[0].Id;

        Assert.areEqual(
            2,
            [SELECT COUNT() FROM Party__c WHERE Case__c = :caseId],
            'Only the applicant organisation and its contact should exist'
        );
        Assert.areEqual(
            1,
            [SELECT COUNT() FROM CPO_Pre_Submission_Meeting__c WHERE Case__c = :caseId],
            'The pre-submission meeting should not be created twice'
        );
    }

    /**
     * Neither payload is a superset of the other, so the second one has
     * something to add. It may only write where the field is empty.
     */
    @IsTest
    static void submissionFillsBlanksLeftByTheDraft() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Id caseId = getAllCpoCases()[0].Id;

        Party__c organisation = [
            SELECT Id, Name, Email__c
            FROM Party__c
            WHERE Case__c = :caseId
              AND Application_Party_Id__c = :InboundForm_CPOConfig.ORGANISATION_LINK_KEY
            LIMIT 1
        ];

        Assert.areEqual(
            'National Grid Electricity Transmission',
            organisation.Name,
            'The organisation named by the draft should be kept'
        );
        Assert.isNotNull(
            organisation.Email__c,
            'The submission carries an applicant email the draft did not, so it should be filled in'
        );
    }

    @IsTest
    static void submissionDoesNotOverwriteWhatTheDraftAlreadySet() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Id caseId = getAllCpoCases()[0].Id;

        Party__c contact = [
            SELECT Id, Name
            FROM Party__c
            WHERE Case__c = :caseId
              AND Application_Party_Id__c = :InboundForm_CPOConfig.CONTACT_LINK_KEY
            LIMIT 1
        ];

        Assert.areEqual(
            'Vinoth Durairaj',
            contact.Name,
            'The contact name recorded from the draft should survive the submission'
        );
    }

    /**
     * The draft brings nothing but applicant and meeting details. Everything
     * else on the application still has to be created when the submission
     * arrives, so the skip-on-merge rule must not swallow those collections.
     */
    @IsTest
    static void submissionStillCreatesTheApplicationDetail() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Id caseId = getAllCpoCases()[0].Id;

        Assert.areEqual(
            1,
            [SELECT COUNT() FROM CPO_Order_Details__c WHERE Case__c = :caseId],
            'Order details arrive with the submission and should be created on the merge'
        );
        Assert.areEqual(
            1,
            [SELECT COUNT() FROM CPO_Record_Notices__c WHERE Case__c = :caseId],
            'Record notices should be created on the merge'
        );
        Assert.isTrue(
            [SELECT COUNT() FROM CPO_Newspaper_Publication_Document__c
             WHERE Case__c = :caseId] > 0,
            'The submission documents should be created on the merge'
        );
    }

    @IsTest
    static void draftRecordsThePreApplicationDetailOnTheCase() {
        process(getDraftJson());

        Case__c cpoCase = getAllCpoCases()[0];

        Assert.areEqual(
            'Had Meeting',
            cpoCase.Pre_Application_Meeting_Status__c,
            'The meeting answer should be recorded on the case'
        );
        Assert.areEqual(
            Date.newInstance(2026, 12, 10),
            cpoCase.Pre_Application_Date__c,
            'The pre-application date should come from occurredAt'
        );
    }

    @IsTest
    static void submissionRecordsTheApplicationDate() {
        process(getCpoJson());

        Assert.areEqual(
            Date.newInstance(2026, 11, 13),
            getAllCpoCases()[0].Date_of_Application__c,
            'The application date should come from submittedAt'
        );
    }

    /**
     * A case still at Pre-application has no application date, because no
     * application has been made yet. The draft carries occurredAt, which is
     * the meeting date and belongs on Pre_Application_Date__c.
     */
    @IsTest
    static void draftLeavesTheApplicationDateEmpty() {
        process(getDraftJson());

        Assert.isNull(
            getAllCpoCases()[0].Date_of_Application__c,
            'A draft should not set an application date'
        );
    }

    @IsTest
    static void submissionFillsTheApplicationDateOnTheDraftCase() {
        processSequentially(getDraftJson(), getCpoJson());

        List<Case__c> cases = getAllCpoCases();
        Assert.areEqual(1, cases.size(), 'Both payloads should share one case');
        Assert.areEqual(
            Date.newInstance(2026, 11, 13),
            cases[0].Date_of_Application__c,
            'The submission should fill the application date left blank by the draft'
        );
        Assert.areEqual(
            Date.newInstance(2026, 12, 10),
            cases[0].Pre_Application_Date__c,
            'The pre-application date from the draft should survive the merge'
        );
    }

    /**
     * The draft words the answer as a sentence with a curly apostrophe, the
     * submission as a kebab-case token. Both mean the same thing.
     */
    @IsTest
    static void understandsTheSentenceFormOfTheMeetingAnswer() {
        process(getDraftJson());

        Assert.areEqual(
            'Had Meeting',
            [SELECT Answer__c FROM CPO_Pre_Submission_Meeting__c LIMIT 1].Answer__c,
            '"Yes, I had this meeting" should translate to Had Meeting'
        );
    }

    @IsTest
    static void draftCreatesTheContactFromTheNestedShape() {
        process(getDraftJson());

        Id caseId = getAllCpoCases()[0].Id;

        Party__c contact = [
            SELECT Id, Name, Email__c
            FROM Party__c
            WHERE Case__c = :caseId
              AND Application_Party_Id__c = :InboundForm_CPOConfig.CONTACT_LINK_KEY
            LIMIT 1
        ];

        Assert.areEqual('Vinoth Durairaj', contact.Name,
            'The contact name is nested under contact on the draft payload');
        Assert.areEqual('vinoth.d@example.gov.uk', contact.Email__c,
            'The contact email is nested under contact on the draft payload');
    }

    @IsTest
    static void draftCreatesTheAddressFromTheNestedShape() {
        process(getDraftJson());

        Address__c address = [
            SELECT Id, Address_Line1__c, Town_City__c, Postcode__c
            FROM Address__c
            LIMIT 1
        ];

        Assert.areEqual('Address Line 1', address.Address_Line1__c,
            'line1 on the draft payload maps to Address_Line1__c');
        Assert.areEqual('Coventry', address.Town_City__c,
            'townCity on the draft payload maps to Town_City__c');
        Assert.areEqual('CV24ZT', address.Postcode__c, 'The postcode should be mapped');
    }

    /**
     * Applicant_Reference__c defaults to "-", so a Case created by the draft
     * looks populated when nothing was ever supplied. The submission carries
     * the real operatorRef and should be allowed to put it in.
     */
    @IsTest
    static void submissionFillsAFieldLeftOnItsDefault() {
        processSequentially(getDraftJson(), getCpoJson('had-meeting'));

        Assert.areEqual(
            'TestCPO',
            getAllCpoCases()[0].Applicant_Reference__c,
            'A field sitting on its default value should still be fillable'
        );
    }

    @IsTest
    static void draftNamesTheApplicantOrganisationOnTheCase() {
        process(getDraftJson());

        Assert.areEqual(
            'National Grid Electricity Transmission',
            getAllCpoCases()[0].DNO_Name__c,
            'organisationName on the draft payload should name the applicant'
        );
    }
}
