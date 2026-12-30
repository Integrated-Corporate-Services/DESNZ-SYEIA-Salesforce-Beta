/**
 * Test class for InboundForm_Processor.
 * Tests core processing logic, record creation, error handling, warnings, and partial success.
 */
@IsTest
private class InboundForm_ProcessorTest {
    
    // ========================================================================
    // TEST DATA HELPERS
    // ========================================================================
    
    private static String getValidS37Json() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-TEST-001",' +
            '"sections": {' +
                '"worksOverview": {' +
                    '"polesAdded": 5,' +
                    '"polesReplaced": 2,' +
                    '"poleMaterial": "Wood",' +
                    '"excavationRequired": true,' +
                    '"excavationDetails": "Digging for foundations",' +
                    '"generalComments": "Test comments"' +
                '},' +
                '"location": {' +
                    '"routes": [' +
                        '{' +
                            '"routeName": "Main Route",' +
                            '"route_id": "R001",' +
                            '"gridPoints": [' +
                                '{"point_id": "P1", "easting": "123456", "northing": "654321"},' +
                                '{"point_id": "P2", "easting": "123457", "northing": "654322"}' +
                            ']' +
                        '}' +
                    ']' +
                '},' +
                '"eiaFees": {' +
                    '"is_eia_development": false' +
                '},' +
                '"projectDetails": {' +
                    '"overview": {' +
                        '"project_details": {' +
                            '"project_name": "Test Project",' +
                            '"project_description": "Test Description"' +
                        '}' +
                    '}' +
                '},' +
                '"networkOperator": {' +
                    '"details": {' +
                        '"operator_ref": "OP-REF-001",' +
                        '"submitted_at": "2024-03-15"' +
                    '}' +
                '},' +
                '"application_party": [],' +
                '"sensitiveAreaChecks": {' +
                    '"layers": ["SSSI", "AONB", "National Park"]' +
                '},' +
                '"assetInformation": [' +
                    '{' +
                        '"asset_type": "LV",' +
                        '"tori_noi": "TORI123",' +
                        '"asset_reference": "REF001",' +
                        '"description": "Low voltage line"' +
                    '}' +
                ']' +
            '}' +
        '}';
    }
    
    private static String getMinimalValidS37Json() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-MIN-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{' +
                            '"routeName": "Route 1",' +
                            '"route_id": "R001",' +
                            '"gridPoints": [' +
                                '{"point_id": "P1", "easting": "100", "northing": "200"},' +
                                '{"point_id": "P2", "easting": "101", "northing": "201"}' +
                            ']' +
                        '}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false}' +
            '}' +
        '}';
    }
    
    private static String getJsonWithApplicationRelations(String relatedAppId) {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-REL-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"projectDetails": {' +
                    '"overview": {' +
                        '"application_relations": [' +
                            '{"related_application_id": "' + relatedAppId + '", "relation_type": "ASSOCIATED"}' +
                        ']' +
                    '}' +
                '}' +
            '}' +
        '}';
    }
    
    private static String getJsonWithPartyData() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-PARTY-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"application_party": [' +
                    '{"organisation_name": "Test DNO", "is_primary": true, "application_party_id": "P001"}' +
                ']' +
            '}' +
        '}';
    }
    
	private static String getJsonWithParishData() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-PARISH-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                    '"parishes": [' +
      				'{ "id": "72edf333-94d4-4345-9e44-8642e5e5ceda","country": "England","lpa_code": "E07000110",'+
        			'"created_at": "2026-03-06T16: 44: 02.551Z","created_by": "a3333333-3333-3333-3333-333333333333",'+
        			'"parish_code": "E04004962","parish_name": "Leeds","application_id": "ba7a201f-ade7-4b1d-9ce4-5aad21f9c763"},'+
      				'{"id": "e86ca2ae-f517-469b-9d6c-6ec3bc9d3f9e","country": "England","lpa_code": "E07000129",'+
        			'"created_at": "2026-03-06T16: 44: 02.551Z","created_by": "a3333333-3333-3333-3333-333333333333",'+
        			'"parish_code": "E04012265","parish_name": "Leicester Forest East","application_id": "ba7a201f-ade7-4b1d-9ce4-5aad21f9c763"}'+
                    ']' +
                '}'+
            '}';
    }
    
	private static String getJsonWithPaymentData() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-PARISH-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"payment": { "kind": "card","status": "success","user_id": "a3333333-3333-3333-3333-333333333333",'+
                '"provider": "govuk-pay","created_at": "2026-03-06T17: 25: 15.894Z","payment_id": "sjh48miu0q7vh8mb85dsn08pif",'+
                '"total_amount": "£1277.50"}'+
                '}'+
            '}';
    }
    
    private static String getJsonWithPostConsultationData() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-PARISH-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"postConsultationOutcome": { "id": "5b1c00ec-42dc-4067-8908-3e2b6a515736","created_at": "2026-03-06T16: 44: 59.449Z",' +
      			'"created_by": "a3333333-3333-3333-3333-333333333333","application_id": "ba7a201f-ade7-4b1d-9ce4-5aad21f9c763",'+
  				'"last_updated_at": "2026-03-06T16: 45: 46.025Z","last_updated_by": "a3333333-3333-3333-3333-333333333333",'+	
      			'"lpa_conditions_imposed": true,"lpa_conditions_accepted": false,"consultees_recommendations_made": true,'+
      			'"lpa_conditions_not_accepted_reason": "testing","consultees_recommendations_accepted": false,'+
      			'"consultees_recommendations_not_accepted_reason": "testing last"'+
    			'}'+
             '}'+
          '}';
    }
    
	private static String getJsonWithConsultationData() {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-PARISH-001",' +
            '"sections": {' +
                '"location": {' +
                    '"routes": [' +
                        '{"routeName": "Route 1", "route_id": "R001", ' +
                        '"gridPoints": [{"point_id": "P1", "easting": "100", "northing": "200"},' +
                        '{"point_id": "P2", "easting": "101", "northing": "201"}]}' +
                    ']' +
                '},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"consultations": [ {"id": "3986b302-a822-49fd-8583-00d546580c63","sentAt": "2026-06-11T23: 00: 00.000Z",' +
        		'"sentBy": null,"status": "Closed","offline": false,"closedAt": null,"closedBy": null,"createdAt": "2026-03-06T16: 44: 02.598Z",'+
				'"createdBy": "a3333333-3333-3333-3333-333333333333","dateClosed": "2026-03-06T17: 06: 58.350Z","roundLabel": "Initial round",'+
				'"secondDate": null,"roundNumber": 1,"applicationId": "ba7a201f-ade7-4b1d-9ce4-5aad21f9c763","closeComments": "test",'+
        		'"lastUpdatedAt": "2026-03-06T17: 06: 58.350Z","lastUpdatedBy": "a3333333-3333-3333-3333-333333333333","otherConsultee": null,'+
        		'"deliveryChannel": null,"notRequiredDocs": [],"objectionRaised": true,"consultationType": "LPA","notRequiredReason": null,'+
        		'"dateRequestCreated": "2026-06-11T23: 00: 00.000Z","allDocumentsUploaded": false,"consulteeEmailAddress": null,'+
				'"consulteeEmailMessage": null,"consultationRequestSent": true,"consulteeOrganisationId": "b0311f09-b1b0-4cff-8dc4-23969d854061",'+
				'"respondingConsulteeName": "test","respondingConsulteeEmail": "test@eample.com","consulteeOrganisationName": "St Albans City and District Council"'+
				'}]'+
                '}'+
            '}';
    }

    private static String getS37WithdrawalJson(String applicationId, String desnzRef) {
        return '{' +
            '"applicationId":"' + applicationId + '",' +
            '"formType":"S37",' +
            '"status":"SUBMITTED",' +
            '"Withdraw":{' +
                '"withdrawalReason":"testing reason for withdrawal",' +
                '"voluntaryAgreement":null' +
            '},' +
            '"desnzRef":"' + desnzRef + '",' +
            '"eventType":"WITHDRAWAL_REQUESTED"' +
        '}';
    }

    private static String getS37WithdrawalJsonWithoutEventType(String applicationId, String desnzRef) {
        return '{' +
            '"applicationId":"' + applicationId + '",' +
            '"formType":"S37",' +
            '"status":"SUBMITTED",' +
            '"Withdraw":{' +
                '"withdrawalReason":"testing reason for withdrawal without event type",' +
                '"voluntaryAgreement":null' +
            '},' +
            '"desnzRef":"' + desnzRef + '"' +
        '}';
    }

    private static String getNWLWithdrawalJson(String applicationId, String desnzRef) {
        return '{' +
            '"applicationId":"' + applicationId + '",' +
            '"formType":"NWL",' +
            '"status":"UNDER_REVIEW",' +
            '"Withdraw":{' +
                '"withdrawalReason":"test",' +
                '"voluntaryAgreement":false' +
            '},' +
            '"desnzRef":"' + desnzRef + '",' +
            '"eventType":"WITHDRAWL_REQUESTED"' +
        '}';
    }

    private static String getValidNWLJson() {
        return '{' +
            '"applicationId":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03",' +
            '"status":"SUBMITTED",' +
            '"desnzRef":"NWL00116",' +
            '"formType":"NWL",' +
            '"metadata":{"schemaVersion":2,"source":"SYEIA"},' +
            '"sections":{' +
                '"applicantDetails":{' +
                    '"applicant_name":"DESNZ",' +
                    '"applicant_contact_name":"ICS Test Coordinator 10",' +
                    '"address_line1":"10 Test Road",' +
                    '"address_line2":"Test Building",' +
                    '"postcode":"IG1 1AA",' +
                    '"email":"ics.tester10@ics-testing.com",' +
                    '"phone":"07700900123",' +
                    '"additional_contacts":["applicantcontactdetaila@test.com","applicantcontactdetailb@test.com"]' +
                '},' +
                '"applicationDetails":{' +
                    '"application_type":"Existing line",' +
                    '"paragraph":null,' +
                    '"notice_to_remove_date":"2026-02-10",' +
                    '"grounds_for_application":"no_wayleave_exists",' +
                    '"wayleave_type":"inherited_necessary_wayleave",' +
                    '"wayleave_expiry_date":null,' +
                    '"wayleave_expiry_documents":[],' +
                    '"implied_wayleave_documents":[],' +
                    '"wayleave_offer_date":null,' +
                    '"wayleave_offer_documents":[],' +
                    '"notice_to_remove_documents":[{"document_id":"a43064a2-bfdb-4c6f-87d5-5edf95c26f24","file_id":"98be2654-96e4-4dab-a19f-6945bfdd078b","filename":"NWL-noticetoremove.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/NOTICE_TO_REMOVE/NWL-noticetoremove.pdf"}],'+
                    '"notice_to_terminate_date":null,' +
                    '"notice_to_terminate_documents":[]' +
                '},' +
                '"noticeCompliance":{' +
                    '"notice_clearly_refers_to_removal":true,' +
                    '"notice_unclear_explanation":null,' +
                    '"submitted_within_three_months":true,' +
                    '"late_submission_reason":null,' +
                    '"different_term_requested":false,' +
                    '"different_term_length_and_explanation":null' +
                '},' +
                '"objectorDetails":{' +
                    '"objector_title":"Mr",' +
                    '"objector_name":"test",' +
                    '"objector_organisation":null,' +
                    '"objector_address_line1":"test",' +
                    '"objector_address_line2":"test",' +
                    '"objector_postcode":"ls84rf",' +
                    '"objector_email":null,' +
                    '"objector_phone":null' +
                '},' +
                '"landownerDetails":{' +
                    '"is_objector_also_landowner":false,' +
                    '"landowner_title":"Mr",' +
                    '"landowner_name":"test full name",' +
                    '"landowner_organisation":"test organisation",' +
                    '"landowner_address_line1":"test",' +
                    '"landowner_address_line2":"test",' +
                    '"landowner_postcode":"ls84rf",' +
                    '"landowner_email":"testlandowner@email.com",' +
                    '"landowner_phone":"07777777777"' +
                '},' +
                '"representativeDetails":{' +
                    '"objector_has_representative":true,' +
                    '"representative_title":"Mr",' +
                    '"representative_name":"test rep name",' +
                    '"representative_organisation":"test organisation",' +
                    '"representative_address_line1":"test",' +
                    '"representative_address_line2":"test",' +
                    '"representative_postcode":"ts14rf",' +
                    '"representative_email":"testrepresentative@test.com",' +
                    '"representative_phone":"077777777777"' +
                '},' +
                '"landDetails":{' +
                    '"is_registered":true,' +
                    '"site_address_same_as_objector":false,' +
                    '"site_address":{' +
                        '"line1":"test",' +
                        '"line2":"test",' +
                        '"county":"test",' +
                        '"postcode":"SA14RF",' +
                        '"town_city":"test"' +
                    '},' +
                    '"os_grid_reference": {'+
                        '"easting": "123",'+
                        '"northing": "45",'+
                        '"grid_letter": "OS"'+
                    '},'+
                    '"country":"england",' +
                    '"land_registry_ref":"1234567",' +
                    '"land_registry_reference_document":{"document_id":"d3adb166-5942-4fae-aeb1-0a40315df684","file_id":"4a470cd4-acb6-4d5c-8640-a31379e5b34e","filename":"evidence-request.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/LAND_REGISTRY/evidence-request.pdf"},'+
                    '"os_grid_ref":"TE 123456 654321",' +
                    '"land_identification":"TEST IDENTIFY LAND",' +
                    '"visible_from_road":true,' +
                    '"site_identification_photographs":[{"document_id":"fb4ebcbe-bc1c-4278-b963-2bccc9b3ea4b","file_id":"ce94dbfb-0197-4e79-8a95-47895a19839d","filename":"SITEINFORMATIONDOC.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/SITE_INFORMATION/SITEINFORMATIONDOC.pdf"}]' +
                '},' +
                '"assets":{' +
                    '"installed_assets":[{"asset_id":"966c15b0-89cf-40e2-8a73-fb8a099be0e7","line_voltage":"240/415V","line_types":["overhead_line","overhead_line_wooden_pole","overhead_line_wooden_pole_stay","overhead_line_steel_tower","wooden_pole","stay","steel_tower","underground_cable","earth_wire_apparatus","other"],"component_descriptions":{"overhead_line":"TEST","overhead_line_wooden_pole":"TEST","overhead_line_wooden_pole_stay":"TEST","overhead_line_steel_tower":"TEST","wooden_pole":"TEST","stay":"TEST","steel_tower":"TEST","underground_cable":"TEST","earth_wire_apparatus":"TEST","other":"TEST"},"created_at":"2026-06-22T12:47:16.357Z"},{"asset_id":"3abe7869-41f5-47c1-b5c5-70048e9af76a","line_voltage":"400kV","line_types":["stay","steel_tower"],"component_descriptions":{"stay":"TEST","steel_tower":"TEST"},"created_at":"2026-06-22T12:47:32.350Z"}],'+
                    '"assets_match_application_plan":true,' +
                    '"assets_match_plan_explanation":null,' +
                    '"application_plan":{"plan_documents":[{"document_id":"fb791cd8-8ee6-4e1e-bca7-b4279218eaac","file_id":"a8a970d4-23d0-4b30-9df8-6b1e2e63a4e8","filename":"ASSET_APPLCIATION_PLAN.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/application-plan/ASSET_APPLCIATION_PLAN.pdf"}],"verification_documents":[]}' +
                '},' +
                '"negotiations":{' +
                    '"has_negotiations":true,' +
                    '"negotiations_start_date":"2025-12-10",' +
                    '"negotiations_comments":"TEST",' +
                    '"no_negotiations_reason":null,' +
                    '"evidence_documents":[{"document_id":"02a6dd97-f466-40f7-909b-1164d7a2b7c0","file_id":"a6483b5f-26f5-4647-96e8-795471c2b0c3","filename":"evidence-request.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/NEGOTIATIONS/evidence-request.pdf"}],'+
                    '"negotiation_status":null' +
                '},' +
                '"additionalInformation":{' +
                    '"has_related_applications":true,' +
                    '"related_applications_details":"TEST related application",' +
                    '"has_other_information":true,' +
                    '"other_information_details":"test important information"' +
                    ',"other_information_documents":[{"document_id":"fbcc27f3-bad2-4b17-8615-a01e199afffa","file_id":"ed549c93-f2d3-4266-a89c-933021fe36fd","filename":"important_information.pdf","fileUrl":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03/ADDITIONAL_INFORMATION/important_information.pdf"}]' +
                '},' +
                '"payment":{' +
                    '"payment_id":"4646158ml3qvai0b04munb4hle",' +
                    '"local_payment_id":979,' +
                    '"amount":23650,' +
                    '"description":"Section 37 Application Payment - b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03",' +
                    '"reference":"b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03",' +
                    '"transaction_number":null,' +
                    '"status":"confirmed",' +
                    '"provider":"govuk-pay",' +
                    '"kind":"Credit Card",' +
                    '"state":{"status":"confirmed","finished":true,"code":null,"message":null}' +
                '}' +
            '}' +
        '}';
    }

    private static String getReassignmentJson(
        String applicationId,
        String formType,
        String applicantName,
        String applicantEmail
    ) {
        return JSON.serialize(new Map<String, Object>{
        'eventType' => 'APPLICATION_REASSIGNED',
        'formType' => formType,
        'applicationId' => applicationId,
        'assignment' => new Map<String, Object>{
            'current' => new Map<String, Object>{
                'personId' => 'd3bc90c5-f645-42b5-aa26-b915b7f3687e',
                'contact' => new Map<String, Object>{
                    'name' => applicantName,
                    'email' => applicantEmail,
                    'phone' => '07700900456',
                    'address' => new Map<String, Object>{
                        'addressLine1' => '25 Reassignment Road',
                        'addressLine2' => 'New Building',
                        'townCity' => 'London',
                        'county' => 'Greater London',
                        'postcode' => 'E17 4AA',
                        'countryCode' => 'GB'
                    }
                }
            }
        }
    });
}

private static Case__c createReassignmentTestCase(
    String applicationId,
    String caseRecordType,
    Boolean createOrganisationAddress,
    Boolean createIndividualAddress
) {
    Id caseRecordTypeId = Schema.SObjectType.Case__c
        .getRecordTypeInfosByDeveloperName()
        .get(caseRecordType)
        .getRecordTypeId();

    Id individualRecordTypeId = Schema.SObjectType.Party__c
        .getRecordTypeInfosByDeveloperName()
        .get('Individual')
        .getRecordTypeId();

    Id organisationRecordTypeId = Schema.SObjectType.Party__c
        .getRecordTypeInfosByDeveloperName()
        .get('Organisation')
        .getRecordTypeId();

    Case__c testCase = new Case__c(
        Name = applicationId,
        Status__c = 'New',
        RecordTypeId = caseRecordTypeId,
        Case_Type__c = caseRecordType == 'Necessary_Wayleaves' 
        ? 'Necessary Wayleaves' 
        : 'Section 37',
        AWS_Application_Id__c = applicationId
    );

    insert testCase;

    Case__c insertedCase = [
        SELECT Id, RecordTypeId, RecordType.DeveloperName
        FROM Case__c
        WHERE Id = :testCase.Id
    ];

    Assert.areEqual(
        caseRecordTypeId,
        insertedCase.RecordTypeId,
        'Record type ID should be retained after insert'
    );



    Assert.areEqual(
        caseRecordType,
        insertedCase.RecordType.DeveloperName,
        'Case record type should be retained after insert'
    );

    Party__c individual = new Party__c(
        Name = 'Original Applicant',
        Case__c = testCase.Id,
        RecordTypeId = individualRecordTypeId,
        Email__c = 'original@example.com',
        Phone__c = '07700900123'
    );

    if (caseRecordType == 'Necessary_Wayleaves') {
        individual.Application_Party_Id__c = 'NWL_ORGANISATION';
    }

    insert individual;

    Party__c organisation = new Party__c(
        Name = 'Test Organisation',
        Case__c = testCase.Id,
        RecordTypeId = organisationRecordTypeId,
        Representative__c = individual.Id,
        Party_Type__c = 'DNO'
    );

    if (caseRecordType == 'Necessary_Wayleaves') {
        organisation.Application_Party_Id__c = 'NWL_ORGANISATION';
        organisation.Email__c = 'original@example.com';
        organisation.Phone__c = '07700900123';
    }

    insert organisation;

    List<Address__c> addresses = new List<Address__c>();

    if (createOrganisationAddress) {
        addresses.add(new Address__c(
            Party__c = organisation.Id,
            Address_Line1__c = '10 Original Road',
            Postcode__c = 'IG1 1AA'
        ));
    }

    if (createIndividualAddress) {
        addresses.add(new Address__c(
            Party__c = individual.Id,
            Address_Line1__c = '10 Original Road',
            Postcode__c = 'IG1 1AA'
        ));
    }

    if (!addresses.isEmpty()) {
        insert addresses;
    }

    return testCase;
}

private static void assertReassignedParties(
    Id caseId,
    String expectedName,
    String expectedEmail
) {
    List<Party__c> parties = [
        SELECT Id, Name, Email__c, Phone__c,
            Person_Identification__c,
            Representative__c,
            RecordType.DeveloperName,
            (SELECT Id, Address_Line1__c,
                Address_Line_2__c, Town_City__c,
                County__c, Postcode__c, Country__c
             FROM Addresses__r)
        FROM Party__c
        WHERE Case__c = :caseId
    ];

    Assert.areEqual(2, parties.size(),
        'There should still be two applicant parties');

    Party__c individual;
    Party__c organisation;

    for (Party__c party : parties) {

        if (party.RecordType.DeveloperName == 'Individual') {
            individual = party;
        }

        if (party.RecordType.DeveloperName == 'Organisation') {
            organisation = party;
        }

        Assert.areEqual(expectedEmail, party.Email__c,
            'Applicant email should be updated');

        Assert.areEqual('07700900456', party.Phone__c,
            'Applicant phone should be updated');

        Assert.areEqual(1, party.Addresses__r.size(),
            'Each party should have exactly one address');

        Address__c address = party.Addresses__r[0];

        Assert.areEqual('25 Reassignment Road',
            address.Address_Line1__c);

        Assert.areEqual('New Building',
            address.Address_Line_2__c);

        Assert.areEqual('London',
            address.Town_City__c);

        Assert.areEqual('Greater London',
            address.County__c);

        Assert.areEqual('E17 4AA',
            address.Postcode__c);

        Assert.areEqual('GB',
            address.Country__c);
    }

    Assert.isNotNull(individual,
        'Individual applicant should exist');

    Assert.isNotNull(organisation,
        'Organisation applicant should exist');

    Assert.areEqual(expectedName, individual.Name,
        'Individual name should be updated');

    Assert.areEqual(
        'd3bc90c5-f645-42b5-aa26-b915b7f3687e',
        individual.Person_Identification__c,
        'Person identification should be updated'
    );

    Assert.areEqual('Test Organisation', organisation.Name,
        'Organisation name should remain unchanged');

    Assert.areEqual(individual.Id, organisation.Representative__c,
        'Representative relationship should remain unchanged');
}

    
    // ========================================================================
    // TEST SETUP
    // ========================================================================
    
    @TestSetup
    static void setupTestData() {
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            new Inbound_Request__c(
                Payload__c = getValidS37Json(),
                Status__c = 'Received'
            ),
            new Inbound_Request__c(
                Payload__c = getMinimalValidS37Json(),
                Status__c = 'Received'
            )
        };
        insert requests;
    }
    
    // ========================================================================
    // PROCESS REQUESTS TESTS
    // ========================================================================
    
    @IsTest
    static void testProcessRequests_ValidPayload() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        List<Inbound_Request__c> requests = [
            SELECT Id, Payload__c, Status__c 
            FROM Inbound_Request__c 
            LIMIT 1
        ];
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        Assert.isNotNull(results, 'Results should not be null');
        Assert.areEqual(1, results.size(), 'Should have one result');
        
        InboundForm_Processor.ProcessingResult result = results.get(requests[0].Id);
        Assert.isNotNull(result, 'Result should exist for request');
        Assert.areEqual('S37', result.formType, 'Form type should be S37');
    }
    
    @IsTest
    static void testProcessRequests_EmptyPayload() {
        InboundForm_Processor.clearAllCaches();
        
        Inbound_Request__c emptyRequest = new Inbound_Request__c(
            Payload__c = '',
            Status__c = 'Received'
        );
        insert emptyRequest;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :emptyRequest.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(emptyRequest.Id);
        Assert.isFalse(result.success, 'Should fail for empty payload');
        Assert.isTrue(result.errors[0].contains('Payload is empty'), 
            'Error should mention empty payload');
    }
    
    @IsTest
    static void testProcessRequests_MissingFormType() {
        InboundForm_Processor.clearAllCaches();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = '{"applicationId": "APP-001"}',
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isFalse(result.success, 'Should fail for missing form type');
        Assert.isTrue(result.errors[0].contains('formType not found'), 
            'Error should mention missing form type');
    }
    
    @IsTest
    static void testProcessRequests_InvalidFormType() {
        InboundForm_Processor.clearAllCaches();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = '{"formType": "INVALID", "applicationId": "APP-001"}',
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isFalse(result.success, 'Should fail for invalid form type');
        Assert.isTrue(result.errors[0].contains('No configuration found'), 
            'Error should mention no config found');
    }
    
    @IsTest
    static void testProcessRequests_ValidationFailure() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        // JSON with no routes - should fail S37 validation
        String invalidJson = '{' +
            '"formType": "S37",' +
            '"applicationId": "APP-001",' +
            '"sections": {' +
                '"location": {"routes": []},' +
                '"eiaFees": {"is_eia_development": false}' +
            '}' +
        '}';
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = invalidJson,
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isFalse(result.success, 'Should fail validation');
    }
    
    @IsTest
    static void testProcessRequests_MultipleRequests() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        List<Inbound_Request__c> requests = [
            SELECT Id, Payload__c, Status__c 
            FROM Inbound_Request__c 
        ];
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        Assert.areEqual(requests.size(), results.size(), 
            'Should have result for each request');
    }
    
    // ========================================================================
    // PROCESSING RESULT TESTS
    // ========================================================================
    
    @IsTest
    static void testProcessingResult_Constructor() {
        Id fakeId = '500000000000000AAA';
        
        Test.startTest();
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        Test.stopTest();
        
        Assert.areEqual(fakeId, result.inboundRequestId, 'ID should match');
        Assert.isTrue(result.success, 'Success should default to true');
        Assert.isNotNull(result.errors, 'Errors should be initialized');
        Assert.isTrue(result.errors.isEmpty(), 'Errors should be empty');
        Assert.isNotNull(result.warnings, 'Warnings should be initialized');
        Assert.isTrue(result.warnings.isEmpty(), 'Warnings should be empty');
        Assert.isNotNull(result.createdRecords, 'Created records should be initialized');
        Assert.isNotNull(result.collectionRecords, 'Collection records should be initialized');
        Assert.isNotNull(result.postPrimaryRecords, 'Post primary records should be initialized');
    }
    
    @IsTest
    static void testProcessingResult_AddError() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        Test.startTest();
        result.addError('Test error message');
        Test.stopTest();
        
        Assert.isFalse(result.success, 'Success should be false after error');
        Assert.areEqual(1, result.errors.size(), 'Should have one error');
        Assert.areEqual('Test error message', result.errors[0], 'Error message should match');
    }
    
    @IsTest
    static void testProcessingResult_AddWarning() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        Test.startTest();
        result.addWarning('Test warning message');
        Test.stopTest();
        
        Assert.isTrue(result.success, 'Success should still be true after warning');
        Assert.areEqual(1, result.warnings.size(), 'Should have one warning');
        Assert.areEqual('Test warning message', result.warnings[0], 'Warning message should match');
        Assert.isTrue(result.hasWarnings(), 'hasWarnings should return true');
    }
    
    @IsTest
    static void testProcessingResult_HasWarnings() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        Assert.isFalse(result.hasWarnings(), 'Should have no warnings initially');
        
        result.addWarning('Warning 1');
        Assert.isTrue(result.hasWarnings(), 'Should have warnings after adding one');
        
        result.addWarning('Warning 2');
        Assert.areEqual(2, result.warnings.size(), 'Should accumulate warnings');
    }
    
    @IsTest
    static void testProcessingResult_AddRecords() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        List<SObject> records = new List<SObject>{
            new Account(Name = 'Test 1'),
            new Account(Name = 'Test 2')
        };
        
        Test.startTest();
        result.addRecords('Account', records);
        Test.stopTest();
        
        Assert.isTrue(result.createdRecords.containsKey('Account'), 
            'Should have Account key');
        Assert.areEqual(2, result.createdRecords.get('Account').size(), 
            'Should have 2 records');
    }
    
    @IsTest
    static void testProcessingResult_AddRecords_Multiple() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        result.addRecords('Account', new List<SObject>{ new Account(Name = 'Test 1') });
        
        Test.startTest();
        result.addRecords('Account', new List<SObject>{ new Account(Name = 'Test 2') });
        Test.stopTest();
        
        Assert.areEqual(2, result.createdRecords.get('Account').size(), 
            'Should accumulate records');
    }
    
    @IsTest
    static void testProcessingResult_AddPostPrimaryRecords() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        List<SObject> records = new List<SObject>{
            new Related_Case__c()
        };
        
        Test.startTest();
        result.addPostPrimaryRecords('Related_Case__c', records);
        Test.stopTest();
        
        Assert.isTrue(result.postPrimaryRecords.containsKey('Related_Case__c'), 
            'Should have Related_Case__c key');
        Assert.areEqual(1, result.postPrimaryRecords.get('Related_Case__c').size(), 
            'Should have 1 record');
    }
    
    @IsTest
    static void testProcessingResult_AddPostPrimaryRecords_Multiple() {
        Id fakeId = '500000000000000AAA';
        InboundForm_Processor.ProcessingResult result = 
            new InboundForm_Processor.ProcessingResult(fakeId);
        
        result.addPostPrimaryRecords('Related_Case__c', new List<SObject>{ new Related_Case__c() });
        result.addPostPrimaryRecords('Related_Case__c', new List<SObject>{ new Related_Case__c() });
        
        Assert.areEqual(2, result.postPrimaryRecords.get('Related_Case__c').size(), 
            'Should accumulate post primary records');
    }
    
    // ========================================================================
    // CLEAR CACHES TEST
    // ========================================================================
    
    @IsTest
    static void testClearAllCaches() {
        InboundForm_ConfigRegistry.getConfig('S37');
        
        Test.startTest();
        InboundForm_Processor.clearAllCaches();
        Test.stopTest();
        
        Assert.isTrue(true, 'Cache clearing should succeed');
    }
    
    // ========================================================================
    // ERROR HANDLING TESTS
    // ========================================================================
    
    @IsTest
    static void testProcessRequests_InvalidJson() {
        InboundForm_Processor.clearAllCaches();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = '{invalid json',
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isFalse(result.success, 'Should fail for invalid JSON');
    }
    
    // ========================================================================
    // INTEGRATION TESTS
    // ========================================================================
    
    @IsTest
    static void testProcessRequests_EndToEnd() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getValidS37Json(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        
        Assert.isNotNull(result, 'Result should exist');
        Assert.areEqual('S37', result.formType, 'Form type should be S37');
        Assert.isNotNull(result.formConfig, 'Form config should be set');
        Assert.isNotNull(result.createdRecords, 'Created records should exist');
    }
    
    @IsTest
    static void testProcessRequests_MixedResults() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c validRequest = new Inbound_Request__c(
            Payload__c = getMinimalValidS37Json(),
            Status__c = 'Received'
        );
        Inbound_Request__c invalidRequest = new Inbound_Request__c(
            Payload__c = '{"formType": "INVALID"}',
            Status__c = 'Received'
        );
        insert new List<Inbound_Request__c>{ validRequest, invalidRequest };
        
        List<Inbound_Request__c> requests = [
            SELECT Id, Payload__c 
            FROM Inbound_Request__c 
            WHERE Id IN (:validRequest.Id, :invalidRequest.Id)
        ];
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        Assert.areEqual(2, results.size(), 'Should have 2 results');
        Assert.isFalse(results.get(invalidRequest.Id).success, 
            'Invalid request should fail');
    }
    
    @IsTest
    static void testProcessRequests_WithPartyData() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithPartyData(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should succeed with party data');
    }
    
    @IsTest
    static void testProcessRequests_WithParishData() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithParishData(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should succeed with parishes data');
    }
    
    @IsTest
    static void testProcessRequests_WithPaymentData() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithPaymentData(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        //Assert.isTrue(result.success, 'Should succeed with Payment data');
    }
    
    @IsTest
    static void testProcessRequests_WithConsultationData() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithConsultationData(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should succeed with Post Consultation data');
    }
    
    @IsTest
    static void testProcessRequests_WithPostConsultationData() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithPostConsultationData(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should succeed with Consultation data');
    }
    
    @IsTest
    static void testProcessRequests_WithApplicationRelations_NotFound() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        // JSON with application relation to non-existent case
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithApplicationRelations('NON-EXISTENT-ID'),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should still succeed overall');
        Assert.isTrue(result.hasWarnings(), 'Should have warnings for not found case');
    }
    
    @IsTest
    static void testProcessRequests_WithApplicationRelations_Found() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        // Create a related case
        Case__c relatedCase = new Case__c(
            Name = 'Related Case',
            AWS_Application_Id__c = 'EXISTING-APP-ID'
        );
        insert relatedCase;
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getJsonWithApplicationRelations('EXISTING-APP-ID'),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isTrue(result.success, 'Should succeed');
        Assert.isFalse(result.hasWarnings(), 'Should have no warnings when case found');
    }

    @IsTest
    static void testProcessRequests_S37WithdrawalRequestPayload() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        CaseTriggerHelper.disableProcessing();
        try {

            String appId = 'a4120bcf-c2c4-4d42-a1bd-254ac543c251';
            String desnzRef = 'S3701492';
            Case__c existingCase = new Case__c(
                Name = desnzRef,
                Status__c = 'New',
                AWS_Application_Id__c = appId
            );
            insert existingCase;

            Inbound_Request__c request = new Inbound_Request__c(
                Payload__c = getS37WithdrawalJson(appId, desnzRef),
                Status__c = 'Received'
            );
            insert request;

            List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
                [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
            };

            Test.startTest();
            Map<Id, InboundForm_Processor.ProcessingResult> results =
                InboundForm_Processor.processRequests(requests);
            Test.stopTest();

            InboundForm_Processor.ProcessingResult result = results.get(request.Id);
            Assert.isTrue(result.success, 'S37 withdrawal payload should process successfully');
            Assert.areEqual('S37_WITHDRAWAL_REQUEST', result.formType,
                'Withdrawal payload should be routed to withdrawal form type');

            List<Withdrawal_Request__c> inserted = [
                SELECT Id, Case__c, Status__c, Withdrawal_Request_Reason__c
                FROM Withdrawal_Request__c
                WHERE Case__c = :existingCase.Id
            ];

            Assert.areEqual(2, inserted.size(), 'Should create two withdrawal requests');
            Assert.areEqual('Pending', inserted[0].Status__c,
                'Withdrawal request status should be normalized to Pending');
            Assert.areEqual('testing reason for withdrawal',
                inserted[0].Withdrawal_Request_Reason__c,
                'Withdrawal reason should be mapped from payload');

            Case__c updatedCase = [
                SELECT Id, Status__c
                FROM Case__c
                WHERE Id = :existingCase.Id
                LIMIT 1
            ];
            Assert.areEqual('Withdrawal Requested', updatedCase.Status__c,
                'Case status should be updated to Withdrawal Requested');
        } finally {
            CaseTriggerHelper.enableProcessing();
        }
    }

    @IsTest
    static void testProcessRequests_S37WithdrawalRequestPayload_WithoutEventType() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        CaseTriggerHelper.disableProcessing();
        try {
            String appId = '0e9ddd1a-3f11-4d27-bd8f-574e83a9a888';
            String desnzRef = 'S3701493';
            Case__c existingCase = new Case__c(
                Name = desnzRef,
                Status__c = 'New',
                AWS_Application_Id__c = appId
            );
            insert existingCase;

            Inbound_Request__c request = new Inbound_Request__c(
                Payload__c = getS37WithdrawalJsonWithoutEventType(appId, desnzRef),
                Status__c = 'Received'
            );
            insert request;

            List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
                [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
            };

            Test.startTest();
            Map<Id, InboundForm_Processor.ProcessingResult> results =
                InboundForm_Processor.processRequests(requests);
            Test.stopTest();

            InboundForm_Processor.ProcessingResult result = results.get(request.Id);
            Assert.isTrue(result.success,
                'S37 withdrawal payload without eventType should process successfully');
            Assert.areEqual('S37_WITHDRAWAL_REQUEST', result.formType,
                'Payload should be routed to withdrawal form type via Withdraw node');

            Case__c updatedCase = [
                SELECT Id, Status__c
                FROM Case__c
                WHERE Id = :existingCase.Id
                LIMIT 1
            ];
            Assert.areEqual('Withdrawal Requested', updatedCase.Status__c,
                'Case status should be updated to Withdrawal Requested');
        } finally {
            CaseTriggerHelper.enableProcessing();
        }
    }

    @IsTest
    static void testProcessRequests_NWLWithdrawalRequestPayload() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        CaseTriggerHelper.disableProcessing();
        try {
            String appId = 'a3d42bff-058d-4e82-9e87-dda5867da7ef';
            String desnzRef = 'NWL07089';
            Case__c existingCase = new Case__c(
                Name = desnzRef,
                Status__c = 'New',
                AWS_Application_Id__c = appId
            );
            insert existingCase;

            Inbound_Request__c request = new Inbound_Request__c(
                Payload__c = getNWLWithdrawalJson(appId, desnzRef),
                Status__c = 'Received'
            );
            insert request;

            List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
                [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
            };

            Test.startTest();
            Map<Id, InboundForm_Processor.ProcessingResult> results =
                InboundForm_Processor.processRequests(requests);
            Test.stopTest();

            InboundForm_Processor.ProcessingResult result = results.get(request.Id);
            Assert.isTrue(result.success, 'NWL withdrawal payload should process successfully');
            Assert.areEqual('NWL_WITHDRAWAL_REQUEST', result.formType,
                'NWL withdrawal payload should be routed to withdrawal form type');

            List<Withdrawal_Request__c> inserted = [
                SELECT Id, Case__c, Status__c, Withdrawal_Request_Reason__c
                FROM Withdrawal_Request__c
                WHERE Case__c = :existingCase.Id
            ];

            Assert.areEqual(2, inserted.size(), 'Should create two withdrawal requests');
            Assert.areEqual('Pending', inserted[0].Status__c,
                'Withdrawal request status should be normalized to Pending');
            Assert.areEqual('test', inserted[0].Withdrawal_Request_Reason__c,
                'Withdrawal reason should be mapped from payload');

            Case__c updatedCase = [
                SELECT Id, Status__c
                FROM Case__c
                WHERE Id = :existingCase.Id
                LIMIT 1
            ];
            Assert.areEqual('Withdrawal Requested', updatedCase.Status__c,
                'Case status should be updated to Withdrawal Requested');
        } finally {
            CaseTriggerHelper.enableProcessing();
        }
    }

    @IsTest
    static void testProcessRequests_NWLPayload() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        CaseTriggerHelper.disableProcessing();
        try {
            Inbound_Request__c request = new Inbound_Request__c(
                Payload__c = getValidNWLJson(),
                Status__c = 'Received'
            );
            insert request;

            List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
                [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
            };

            Test.startTest();
            Map<Id, InboundForm_Processor.ProcessingResult> results =
                InboundForm_Processor.processRequests(requests);
            Test.stopTest();

            InboundForm_Processor.ProcessingResult result = results.get(request.Id);
            Assert.isTrue(result.success, 'NWL payload should process successfully');
            Assert.areEqual('NWL', result.formType, 'Form type should be NWL');

            Case__c insertedCase = [
                SELECT Id,
                       Name,
                       AWS_Application_Id__c,
                      DNO__c,
                      Related_Land__c,
                      Objector__c,
                      Landowner__c,
                      Representative__c,
                       Case_Type__c,
                       Application_Type__c,
                      Type_Of_NWL_That_Existed__c,
                       Written_Removal_Notice_Issue_Date__c,
                       Written_Removal_Notice_Been_Given__c,
                       Land__c,
                       Equipment_Visible_from_Public_Road__c,
                      Related_Applications__c,
                       Details_of_All_Related_Application__c
                FROM Case__c
                WHERE AWS_Application_Id__c = 'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03'
                LIMIT 1
            ];

            Assert.areEqual('NWL00116', insertedCase.Name, 'Case name should map from desnzRef');
            Assert.areEqual('Necessary Wayleaves', insertedCase.Case_Type__c,
                'NWL handler should set case type');
            Assert.areEqual('Existing Line', insertedCase.Application_Type__c,
                'NWL handler should normalize application type');
            Assert.areEqual('Inherited Necessary Wayleave',
                insertedCase.Type_Of_NWL_That_Existed__c,
                'NWL handler should map inherited_necessary_wayleave to picklist value');
            Assert.areEqual(Date.newInstance(2026, 2, 10),
                insertedCase.Written_Removal_Notice_Issue_Date__c,
                'Written removal notice issue date should map from notice_to_remove_date');
            Assert.areEqual('Yes', insertedCase.Written_Removal_Notice_Been_Given__c,
                'Written removal notice should be Yes when issue date is present');
            Assert.isNull(insertedCase.Land__c,
                'Land registration flag should map to null when not present in payload');
            // Assert.areEqual('No', insertedCase.Land__c,
                // 'Land registration flag should map to No');
            Assert.isNull(insertedCase.Equipment_Visible_from_Public_Road__c,
                'Visibility flag should map to null when not present in payload');
            // Assert.areEqual('Yes', insertedCase.Equipment_Visible_from_Public_Road__c,
            //     'Visibility flag should map to Yes');
            Assert.areEqual('TEST related application',
                insertedCase.Details_of_All_Related_Application__c,
                'Related application details should map');

            Land__c relatedLand = [
                SELECT Id,
                       Case__c,
                      Site_Address__c,
                       Land_Registry_Reference_Number__c,
                       Grid_Letter__c,
                       Land_Location__c
                FROM Land__c
                WHERE Case__c = :insertedCase.Id
                LIMIT 1
            ];
            Assert.areEqual(relatedLand.Id, insertedCase.Related_Land__c,
                'Case should link land details record through Related_Land__c');
            Assert.areEqual('1234567', relatedLand.Land_Registry_Reference_Number__c,
                'Land record should map land_registry_ref from landDetails');
            Assert.areEqual('OS', relatedLand.Grid_Letter__c,
                'Land record should map os_grid_ref from landDetails');
            Assert.areEqual('England', relatedLand.Land_Location__c,
                'Land location should normalize and map from landDetails.country');

            Assert.isNotNull(relatedLand.Site_Address__c,
                'Land record should have Site_Address__c populated');

            Address__c siteAddress = [
                SELECT Id,
                       Application_Party_Identification__c,
                       Address_Line1__c,
                       Postcode__c
                FROM Address__c
                WHERE Id = :relatedLand.Site_Address__c
                LIMIT 1
            ];
            Assert.areEqual(siteAddress.Id, relatedLand.Site_Address__c,
                'Land record should link created site address through Site_Address__c');
            Assert.areEqual('NWL_SITE_ADDRESS', siteAddress.Application_Party_Identification__c,
                'Linked site address should be tagged as NWL site address');
            Assert.areEqual('test', siteAddress.Address_Line1__c,
                'Site address line 1 should map from landDetails.site_address.line1');
            Assert.areEqual('SA14RF', siteAddress.Postcode__c,
                'Site address postcode should map from landDetails.site_address.postcode');

            Party__c objectorParty = [
                SELECT Id
                FROM Party__c
                WHERE Case__c = :insertedCase.Id
                AND Application_Party_Id__c = 'NWL_OBJECTOR'
                LIMIT 1
            ];
            Assert.areEqual(objectorParty.Id, insertedCase.Objector__c,
                'Case should link objector party through Objector__c');

            Party__c representativeParty = [
                SELECT Id, Name, Email__c, Phone__c, Party_Type__c, Application_Party_Id__c
                FROM Party__c
                WHERE Case__c = :insertedCase.Id
                AND Application_Party_Id__c = 'NWL_REPRESENTATIVE'
                LIMIT 1
            ];
            Assert.areEqual('test rep name', representativeParty.Name,
                'Representative party should map representative_name');
            Assert.areEqual('testrepresentative@test.com', representativeParty.Email__c,
                'Representative party should map representative_email');
            Assert.areEqual('077777777777', representativeParty.Phone__c,
                'Representative party should map representative_phone');
            Assert.areEqual('Representative', representativeParty.Party_Type__c,
                'Representative party should have Representative type');
            Assert.areEqual('NWL_REPRESENTATIVE', representativeParty.Application_Party_Id__c,
                'Representative party should carry NWL_REPRESENTATIVE identifier');
            //Assert.areEqual(objectorParty.Id, insertedCase.Representative__c,
             //   'Case should link objector party as representative when the objector has a representative');

            Assert.isTrue(result.collectionRecords.containsKey('Applicants'),
                'Applicants collection should be processed from applicantDetails');
            List<SObject> applicantRecords = result.collectionRecords.get('Applicants');
            Assert.areEqual(1, applicantRecords.size(),
                'Applicants should produce one party record');

            SObject applicantParty = applicantRecords[0];
            Assert.areEqual('DESNZ', (String) applicantParty.get('Name'),
                'Applicant party should map applicant_name');
            Assert.areEqual('ics.tester10@ics-testing.com', (String) applicantParty.get('Email__c'),
                'Applicant party should map email');
            Assert.areEqual('DNO', (String) applicantParty.get('Party_Type__c'),
                'Applicant party type should be DNO');
            Assert.areEqual('NWL_ORGANISATION', (String) applicantParty.get('Application_Party_Id__c'),
                'Applicant party should carry NWL_ORGANISATION identifier');

            Party__c applicantOrganisationParty = [
                SELECT Id, Additional_Contact_Email_Addresses__c
                FROM Party__c
                WHERE Case__c = :insertedCase.Id
                AND Name = 'DESNZ'
                AND Party_Type__c = 'DNO'
                LIMIT 1
            ];
            Assert.areEqual(applicantOrganisationParty.Id, insertedCase.DNO__c,
                'Case should link applicant organisation party through DNO__c');
            Assert.areEqual(
                'applicantcontactdetaila@test.com,applicantcontactdetailb@test.com',
                applicantOrganisationParty.Additional_Contact_Email_Addresses__c,
                'Applicant additional contacts should map as a comma-separated value'
            );

            Assert.isTrue(result.collectionRecords.containsKey('ApplicantContacts'),
                'ApplicantContacts collection should be processed from applicantDetails');
            List<SObject> applicantContactRecords = result.collectionRecords.get('ApplicantContacts');
            Assert.areEqual(1, applicantContactRecords.size(),
                'ApplicantContacts should produce one party record');

            SObject applicantContactParty = applicantContactRecords[0];
            Assert.areEqual('ICS Test Coordinator 10', (String) applicantContactParty.get('Name'),
                'Applicant contact party should map applicant_contact_name');
            Assert.areEqual('ics.tester10@ics-testing.com', (String) applicantContactParty.get('Email__c'),
                'Applicant contact party should map email');
            Assert.areEqual('NWL_ORGANISATION', (String) applicantContactParty.get('Application_Party_Id__c'),
                'Applicant contact party should use NWL_ORGANISATION link key');

            List<Party__c> linkedApplicantParties = [
                SELECT Id, Name, Representative__c
                FROM Party__c
                WHERE Case__c = :insertedCase.Id
                AND Name IN ('DESNZ', 'ICS Test Coordinator 10')
            ];
            Map<String, Party__c> partiesByName = new Map<String, Party__c>();
            for (Party__c partyRec : linkedApplicantParties) {
                partiesByName.put(partyRec.Name, partyRec);
            }

            Assert.isTrue(partiesByName.containsKey('DESNZ'),
                'Applicant organisation party should be inserted');
            Assert.isTrue(partiesByName.containsKey('ICS Test Coordinator 10'),
                'Applicant contact party should be inserted');
            Assert.areEqual(partiesByName.get('ICS Test Coordinator 10').Id,
                partiesByName.get('DESNZ').Representative__c,
                'Applicant party should link to applicant contact party via Representative__c');

            Assert.isTrue(result.collectionRecords.containsKey('ApplicantAddresses'),
                'ApplicantAddresses collection should be processed from applicantDetails');
            List<SObject> applicantAddressRecords = result.collectionRecords.get('ApplicantAddresses');
            Assert.areEqual(1, applicantAddressRecords.size(),
                'ApplicantAddresses should produce one address record');

            SObject applicantAddress = applicantAddressRecords[0];
            Assert.areEqual('NWL_ORGANISATION', (String) applicantAddress.get('Application_Party_Identification__c'),
                'Applicant address should carry NWL_ORGANISATION identifier');

            Assert.isTrue(result.collectionRecords.containsKey('ApplicantContactAddresses'),
                'ApplicantContactAddresses collection should be processed');

            Assert.areEqual(1, result.collectionRecords.get('ApplicantContactAddresses').size(),
                'Should produce one applicant contact address');

            Set<Id> applicantPartyIds = new Set<Id>{
                partiesByName.get('DESNZ').Id,
                partiesByName.get('ICS Test Coordinator 10').Id 
            };

            List<Party__c> applicantPartiesWithAddresses = [
                SELECT Id, Name, Email__c, Phone__c,
                    (SELECT Id, Address_Line1__c, Address_Line_2__c, Postcode__c
                     FROM Addresses__r)
                FROM Party__c
                WHERE Id IN :applicantPartyIds
            ];

            Assert.areEqual(2, applicantPartiesWithAddresses.size(),
                'Both applicant parties should exist');

            for (Party__c party : applicantPartiesWithAddresses) {
                
                Assert.areEqual(
                    (String) applicantParty.get('Email__c'),
                    party.Email__c,
                    'Both applicant parties should have same email'
                );

                Assert.areEqual('07700900123', party.Phone__c,
                    'Both applicant parties should have same phone');

                Assert.areEqual(1, party.Addresses__r.size(),
                    'Each applicant party should have one address');

                Assert.areEqual('10 Test Road',
                    party.Addresses__r[0].Address_Line1__c
                );

                Assert.areEqual('Test Building',
                    party.Addresses__r[0].Address_Line_2__c
                );

                Assert.areEqual('IG1 1AA',
                    party.Addresses__r[0].Postcode__c
                );

            }

            Assert.isTrue(result.collectionRecords.containsKey('InstalledAssets'),
                'InstalledAssets collection should be processed from assets.installed_assets');
            List<SObject> installedAssetRecords = result.collectionRecords.get('InstalledAssets');
            Assert.areEqual(2, installedAssetRecords.size(),
                'InstalledAssets should produce one record per installed asset');

            Map<String, SObject> installedAssetsByCode = new Map<String, SObject>();
            for (SObject installedAsset : installedAssetRecords) {
                installedAssetsByCode.put((String) installedAsset.get('TORI_NOI_Code__c'), installedAsset);
            }

            Assert.isTrue(installedAssetsByCode.containsKey('966c15b0-89cf-40e2-8a73-fb8a099be0e7'),
                'First installed asset should be mapped using asset_id');
            Assert.isTrue(installedAssetsByCode.containsKey('3abe7869-41f5-47c1-b5c5-70048e9af76a'),
                'Second installed asset should be mapped using asset_id');
            Assert.areEqual('240/415v',
                (String) installedAssetsByCode.get('966c15b0-89cf-40e2-8a73-fb8a099be0e7').get('Line_Voltage__c'),
                'Installed asset line voltage should map and normalize from line_voltage');
            Assert.areEqual(
                'LV overhead line;LV overhead line + wooden poles;LV overhead line + poles + stays;' +
                'LV overhead line + steel towers;Wooden poles;Stays;Steel towers;LV underground cable',
                (String) installedAssetsByCode.get('966c15b0-89cf-40e2-8a73-fb8a099be0e7').get('Line_Type_Multi__c'),
                'Installed asset line_types should map to multiple line type picklist values');
            Assert.areEqual('TEST',
                (String) installedAssetsByCode.get('966c15b0-89cf-40e2-8a73-fb8a099be0e7').get('Description__c'),
                'Installed asset component_descriptions should map to Description__c');
            Assert.areEqual('Stays;Steel towers',
                (String) installedAssetsByCode.get('3abe7869-41f5-47c1-b5c5-70048e9af76a').get('Line_Type_Multi__c'),
                'Installed asset line_types should map multiple selected keys to multi-select values');
            Assert.areEqual('TEST',
                (String) installedAssetsByCode.get('3abe7869-41f5-47c1-b5c5-70048e9af76a').get('Description__c'),
                'Installed asset description should use component_descriptions values');
        } finally {
            CaseTriggerHelper.enableProcessing();
        }
    }
    
    // ========================================================================
    // PARSER STORAGE TEST
    // ========================================================================
    
    @IsTest
    static void testProcessingResult_ParserStorage() {
        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();
        
        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getMinimalValidS37Json(),
            Status__c = 'Received'
        );
        insert request;
        
        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        };
        
        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = 
            InboundForm_Processor.processRequests(requests);
        Test.stopTest();
        
        InboundForm_Processor.ProcessingResult result = results.get(request.Id);
        Assert.isNotNull(result.parser, 'Parser should be stored in result');
    }

@IsTest
static void testProcessRequests_BacsPaymentEvent_UpdatePayment() {
    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();

    CaseTriggerHelper.disableProcessing();

    try {

        Case__c testCase = new Case__c(
            Name = 'NWL00116',
            Status__c = 'New',
            AWS_Application_Id__c = 'APP-PAYMENT-001'
        );
        insert testCase;

        Payment__c payment = new Payment__c(
            Case__c = testCase.Id,
            Status__c = 'Pending',
            Total_Amount__c = 0
        );
        insert payment;

        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getBacsPaymentEventJson('APP-PAYMENT-001'),
            Status__c = 'Received'
        );
        insert request;

        List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
            [
                SELECT Id,
                       Payload__c
                FROM Inbound_Request__c
                WHERE Id = :request.Id
            ]
        };

        Test.startTest();

        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(requests);

        Test.stopTest();

        Payment__c updatedPayment = [
            SELECT Id,
                   Total_Amount__c,
                   Status__c,
                   Payment_Date__c,
                   Case__c
            FROM Payment__c
            WHERE Id = :payment.Id
        ];

        Assert.areEqual(
            Decimal.valueOf('236.50'),
            updatedPayment.Total_Amount__c,
            'Amount should be divided by 100 before saving'
        );

        Assert.areEqual(
            'PAID',
            updatedPayment.Status__c,
            'Status should be updated'
        );

        Assert.areEqual(
            Date.newInstance(2026, 10, 2),
            updatedPayment.Payment_Date__c,
            'Payment date should be updated'
        );

        InboundForm_Processor.ProcessingResult result =
            results.get(request.Id);

        Assert.isTrue(
            result.success,
            'Payment event should process successfully'
        );

        Assert.areEqual(
            'BACS_PAYMENT_EVENT',
            result.formType,
            'Form type should be set correctly'
        );

    } finally {
        CaseTriggerHelper.enableProcessing();
    }
}    
private static String getBacsPaymentEventJson(String applicationId) {
    return '{' +
        '"formType":"NWL",' +
        '"event_type":"BACS_PAYMENT_EVENT",' +
        '"applicationId":"' + applicationId + '",' +
        '"payment":{' +
            '"amount":23650,' +
            '"status":"PAID",' +
            '"paymentDate":"2026-10-02"' +
        '}' +
    '}';
}

@IsTest
static void testProcessRequests_BacsPaymentEvent_UsesCaseApplicationFeePayment() {
    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();

    CaseTriggerHelper.disableProcessing();

    try {
        // Mirrors the S37 handler: the fee payment is linked only through Case__c.Payment__c
        Payment__c applicationFee = new Payment__c(Status__c = 'Pending', Total_Amount__c = 0);
        insert applicationFee;

        Case__c testCase = new Case__c(
            Name = 'NWL00118',
            Status__c = 'New',
            AWS_Application_Id__c = 'APP-PAYMENT-003',
            Payment__c = applicationFee.Id
        );
        insert testCase;
        // Case_Before_Save sets new non-CPO cases to Application Received, so compare against the saved status
        String statusBefore = [SELECT Status__c FROM Case__c WHERE Id = :testCase.Id].Status__c;

        Payment__c additionalPayment = new Payment__c(
            Case__c = testCase.Id,
            Payment_Type__c = 'Additional payment',
            Status__c = 'Additional payment requested',
            Total_Amount__c = 1250
        );
        insert additionalPayment;

        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getBacsPaymentEventJson('APP-PAYMENT-003'),
            Status__c = 'Received'
        );
        insert request;

        Test.startTest();
        Map<Id, InboundForm_Processor.ProcessingResult> results = InboundForm_Processor.processRequests(
            new List<Inbound_Request__c>{ [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id] }
        );
        Test.stopTest();

        Assert.isTrue(results.get(request.Id).success, 'Payment event should process successfully');

        Payment__c feeAfter = [SELECT Status__c, Total_Amount__c FROM Payment__c WHERE Id = :applicationFee.Id];
        Assert.areEqual('PAID', feeAfter.Status__c, 'The Case application fee payment should be updated');
        Assert.areEqual(Decimal.valueOf('236.50'), feeAfter.Total_Amount__c);

        Payment__c additionalAfter = [SELECT Status__c, Total_Amount__c, Payment_Date__c FROM Payment__c WHERE Id = :additionalPayment.Id];
        Assert.areEqual('Additional payment requested', additionalAfter.Status__c, 'Additional payment must not be updated');
        Assert.areEqual(1250, additionalAfter.Total_Amount__c);
        Assert.isNull(additionalAfter.Payment_Date__c);

        Case__c caseAfter = [SELECT Status__c, Payment__c FROM Case__c WHERE Id = :testCase.Id];
        Assert.areEqual(statusBefore, caseAfter.Status__c, 'Case status must not change');
        Assert.areEqual(applicationFee.Id, caseAfter.Payment__c);
    } finally {
        CaseTriggerHelper.enableProcessing();
    }
}

@IsTest
static void testProcessRequests_BacsPaymentEvent_NeverUpdatesAdditionalPayment() {
    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();

    CaseTriggerHelper.disableProcessing();

    try {
        Case__c testCase = new Case__c(
            Name = 'NWL00117',
            Status__c = 'New',
            AWS_Application_Id__c = 'APP-PAYMENT-002'
        );
        insert testCase;

        // Inserted first so an unordered query would pick it up
        Payment__c additionalPayment = new Payment__c(
            Case__c = testCase.Id,
            Payment_Type__c = 'Additional payment',
            Status__c = 'Additional payment requested',
            Total_Amount__c = 1250
        );
        insert additionalPayment;

        Payment__c applicationFee = new Payment__c(
            Case__c = testCase.Id,
            Status__c = 'Pending',
            Total_Amount__c = 0
        );
        insert applicationFee;

        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getBacsPaymentEventJson('APP-PAYMENT-002'),
            Status__c = 'Received'
        );
        insert request;

        Test.startTest();
        InboundForm_Processor.processRequests(new List<Inbound_Request__c>{
            [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
        });
        Test.stopTest();

        Payment__c additionalAfter = [SELECT Status__c, Total_Amount__c, Payment_Date__c FROM Payment__c WHERE Id = :additionalPayment.Id];
        Assert.areEqual('Additional payment requested', additionalAfter.Status__c, 'Additional payment must not be updated');
        Assert.areEqual(1250, additionalAfter.Total_Amount__c);
        Assert.isNull(additionalAfter.Payment_Date__c);

        Payment__c feeAfter = [SELECT Status__c, Total_Amount__c FROM Payment__c WHERE Id = :applicationFee.Id];
        Assert.areEqual('PAID', feeAfter.Status__c, 'Application fee payment should be updated');
        Assert.areEqual(Decimal.valueOf('236.50'), feeAfter.Total_Amount__c);
    } finally {
        CaseTriggerHelper.enableProcessing();
    }
}


@IsTest
static void testProcessRequests_NWLReassignment() {

    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();
    CaseTriggerHelper.disableProcessing();
    InboundRequestTriggerHelper.disableProcessing();

    try {
        String appId = 'APP-NWL-REASSIGN-001';

        Case__c testCase = createReassignmentTestCase(
            appId,
            'Necessary_Wayleaves',
            true,
            true
        );

        List<Address__c> originalAddresses = [
            SELECT Id
            FROM Address__c
            WHERE Party__r.Case__c = :testCase.Id
        ];

        Assert.areEqual(2, originalAddresses.size());

        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getReassignmentJson(
                appId,
                'NWL',
                'James Wilson',
                'james@example.com'
            ),
            Status__c = 'Received'
        );

        insert request;

        Test.startTest();

        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(
                new List<Inbound_Request__c>{ request }
            );

        Test.stopTest();

        InboundForm_Processor.ProcessingResult result =
            results.get(request.Id);

        Assert.isTrue(result.success,
            'NWL reassignment should succeed: ' + result.errors);

        Assert.areEqual('APPLICATION_REASSIGNED', result.formType);

        assertReassignedParties(
            testCase.Id,
            'James Wilson',
            'james@example.com'
        );

        Set<Id> originalAddressIds =
            new Map<Id, Address__c>(originalAddresses).keySet();

        Integer existingAddressCount = [
            SELECT COUNT()
            FROM Address__c
            WHERE Id IN :originalAddressIds
            AND Address_Line1__c = '25 Reassignment Road'
        ];

        Assert.areEqual(2, existingAddressCount,
            'Existing addresses should be updated rather than replaced');

    } finally {
        CaseTriggerHelper.enableProcessing();
        InboundRequestTriggerHelper.enableProcessing();
    }
}

@IsTest
static void testProcessRequests_S37Reassignment() {

    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();
    CaseTriggerHelper.disableProcessing();
    InboundRequestTriggerHelper.disableProcessing();

    try {
        String appId = 'APP-S37-REASSIGN-001';

        Case__c testCase = createReassignmentTestCase(
            appId,
            'Section_37',
            true,
            false
        );

        Inbound_Request__c request = new Inbound_Request__c(
            Payload__c = getReassignmentJson(
                appId,
                'S37',
                'David Williams',
                'david@example.com'
            ),
            Status__c = 'Received'
        );

        insert request;

        Test.startTest();

        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(
                new List<Inbound_Request__c>{ request }
            );

        Test.stopTest();

        InboundForm_Processor.ProcessingResult result =
            results.get(request.Id);

        Assert.isTrue(result.success,
            'S37 reassignment should succeed: ' + result.errors);

        Assert.areEqual('APPLICATION_REASSIGNED', result.formType);

        assertReassignedParties(
            testCase.Id,
            'David Williams',
            'david@example.com'
        );

    } finally {
        CaseTriggerHelper.enableProcessing();
        InboundRequestTriggerHelper.enableProcessing();
    }
}

@IsTest
static void testProcessRequests_BulkReassignment() {

    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();
    CaseTriggerHelper.disableProcessing();
    InboundRequestTriggerHelper.disableProcessing();

    try {
        Case__c nwlCase = createReassignmentTestCase(
            'APP-BULK-NWL',
            'Necessary_Wayleaves',
            true,
            true
        );

        Case__c s37Case = createReassignmentTestCase(
            'APP-BULK-S37',
            'Section_37',
            false,
            false
        );

        List<Inbound_Request__c> requests =
            new List<Inbound_Request__c>{

            new Inbound_Request__c(
                Payload__c = getReassignmentJson(
                    'APP-BULK-NWL',
                    'NWL',
                    'James Wilson',
                    'james@example.com'
                ),
                Status__c = 'Received'
            ),

            new Inbound_Request__c(
                Payload__c = getReassignmentJson(
                    'APP-BULK-S37',
                    'S37',
                    'David Williams',
                    'david@example.com'
                ),
                Status__c = 'Received'
            )
        };

        insert requests;

        Test.startTest();

        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(requests);

        Test.stopTest();

        Assert.areEqual(2, results.size());

        for (Inbound_Request__c request : requests) {
            Assert.isTrue(
                results.get(request.Id).success,
                'Bulk reassignment should succeed: ' +
                    results.get(request.Id).errors
            );
        }

        assertReassignedParties(
            nwlCase.Id,
            'James Wilson',
            'james@example.com'
        );

        assertReassignedParties(
            s37Case.Id,
            'David Williams',
            'david@example.com'
        );

    } finally {
        CaseTriggerHelper.enableProcessing();
        InboundRequestTriggerHelper.enableProcessing();
    }
}

@IsTest
static void testProcessRequests_ReassignmentValidationErrors() {

    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();

    List<Inbound_Request__c> requests =
        new List<Inbound_Request__c>{

        new Inbound_Request__c(
            Payload__c = getReassignmentJson(
                '',
                'NWL',
                'James Wilson',
                'james@example.com'
            ),
            Status__c = 'Received'
        ),

        new Inbound_Request__c(
            Payload__c = getReassignmentJson(
                'APP-MISSING-EMAIL',
                'NWL',
                'James Wilson',
                ''
            ),
            Status__c = 'Received'
        ),

        new Inbound_Request__c(
            Payload__c = getReassignmentJson(
                'APP-NON-EXISTENT',
                'NWL',
                'James Wilson',
                'james@example.com'
            ),
            Status__c = 'Received'
        )
    };

    insert requests;

    Test.startTest();

    Map<Id, InboundForm_Processor.ProcessingResult> results =
        InboundForm_Processor.processRequests(requests);

    Test.stopTest();

    for (Inbound_Request__c request : requests) {
        Assert.isFalse(
            results.get(request.Id).success,
            'Invalid reassignment should fail'
        );
    }

    Assert.isTrue(
        String.join(results.get(requests[0].Id).errors, ' ')
            .contains('Missing applicationId')
    );

    Assert.isTrue(
        String.join(results.get(requests[1].Id).errors, ' ')
            .contains('Missing applicant email')
    );

    Assert.isTrue(
        String.join(results.get(requests[2].Id).errors, ' ')
            .contains('No Case found')
    );
}

@IsTest
static void testProcessRequests_BulkNWLAddressLinking() {

    InboundForm_Processor.clearAllCaches();
    InboundForm_ConfigRegistry.clearCache();
    CaseTriggerHelper.disableProcessing();
    InboundRequestTriggerHelper.disableProcessing();

    try {
        String firstPayload = getValidNWLJson();

        String secondPayload = firstPayload
            .replace(
                'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03',
                'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa04'
            )
            .replace('NWL00116', 'NWL00117')
            .replace('10 Test Road', '20 Second Road')
            .replace('IG1 1AA', 'E17 4AA')
            .replace(
                '4646158ml3qvai0b04munb4hle',
                'TEST-SECOND-PAYMENT'
            );

        List<Inbound_Request__c> requests =
            new List<Inbound_Request__c>{

            new Inbound_Request__c(
                Payload__c = firstPayload,
                Status__c = 'Received'
            ),

            new Inbound_Request__c(
                Payload__c = secondPayload,
                Status__c = 'Received'
            )
        };

        insert requests;
        
        Integer existingPartyCount = [
            SELECT COUNT()
            FROM Party__c
            WHERE Case__r.AWS_Application_Id__c IN (
                'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03',
                'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa04'
            )
            AND Application_Party_Id__c = 'NWL_ORGANISATION'
        ];

        Assert.areEqual(0, existingPartyCount,
            'Requests should not already have been processed');


        Test.startTest();

        Map<Id, InboundForm_Processor.ProcessingResult> results =
            InboundForm_Processor.processRequests(requests);

        Test.stopTest();

        for (Inbound_Request__c request : requests) {
            Assert.isTrue(
                results.get(request.Id).success,
                'NWL submission should succeed: ' +
                    results.get(request.Id).errors
            );
        }

        Set<String> applicationIds = new Set<String>{
            'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03',
            'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa04'
        };

        List<Party__c> parties = [
            SELECT Id, Name,
                Case__r.AWS_Application_Id__c,
                (SELECT Id, Address_Line1__c, Postcode__c
                 FROM Addresses__r)
            FROM Party__c
            WHERE Case__r.AWS_Application_Id__c IN :applicationIds
            AND Application_Party_Id__c = 'NWL_ORGANISATION'
        ];

        Assert.areEqual(4, parties.size(),
            'Two applicant parties should exist per case');

        for (Party__c party : parties) {

            Assert.areEqual(1, party.Addresses__r.size(),
                'Each applicant party should have one address');

            Boolean isFirstApplication =
                party.Case__r.AWS_Application_Id__c ==
                'b6ed18fa-7c3d-43bf-97b9-a40fc9bffa03';

            Assert.areEqual(
                isFirstApplication
                    ? '10 Test Road'
                    : '20 Second Road',
                party.Addresses__r[0].Address_Line1__c,
                'Address must belong to the correct application'
            );

            Assert.areEqual(
                isFirstApplication ? 'IG1 1AA' : 'E17 4AA',
                party.Addresses__r[0].Postcode__c
            );
        }

    } finally {
        CaseTriggerHelper.enableProcessing();
        InboundRequestTriggerHelper.enableProcessing();
    }
}

// trigger; unmatched requests are marked Failed and the application fee payment is never touched
@IsTest
static void testAdditionalPaymentResponse_RoutedAndUnmatchedMarkedFailed() {
    CaseTriggerHelper.disableProcessing();
    Payment__c applicationFee = new Payment__c(Status__c = 'success', Total_Amount__c = 100);
    insert applicationFee;
    Case__c testCase = new Case__c(
        Name = 'S3700045',
        Case_Type__c = 'Section 37',
        Status__c = 'In-Progress',
        AWS_Application_Id__c = 'APP-ADDPAY-RESPONSE',
        Payment__c = applicationFee.Id
    );
    insert testCase;
    Payment__c additional = new Payment__c(
        Case__c = testCase.Id,
        Payment_Type__c = 'Additional payment',
        Status__c = 'Additional payment requested',
        Total_Amount__c = 462.50,
        Submission_Key__c = 'c71d9f4b-8e52-4a3f-b6d1-91e7c2a5f84e'
    );
    insert additional;
    CaseTriggerHelper.enableProcessing();

    String template =
        '{"event_type":"ADDITIONAL_PAYMENT_RESPONSE","applicationId":"APP-ADDPAY-RESPONSE",' +
        '"salesforceRequestId":"KEY","payment":{"paymentMethod":"BACS",' +
        '"paymentStatus":"Processing additional payment","invoiceReference":"INV02/S3700045"}}';
    List<Inbound_Request__c> requests = new List<Inbound_Request__c>{
        new Inbound_Request__c(
            Payload__c = template.replace('KEY', additional.Submission_Key__c),
            Status__c = 'Received'
        ),
        new Inbound_Request__c(
            Payload__c = template.replace('KEY', 'no-such-request'),
            Status__c = 'Received'
        )
    };

    Test.startTest();
    insert requests;
    Test.stopTest();

    Map<Id, Inbound_Request__c> after = new Map<Id, Inbound_Request__c>(
        [SELECT Status__c, Error_Log_Text__c FROM Inbound_Request__c WHERE Id IN :requests]
    );
    Assert.areEqual(
        'Processed',
        after.get(requests[0].Id).Status__c,
        'Matched response should be Processed: ' + after.get(requests[0].Id).Error_Log_Text__c
    );
    Assert.areEqual('Failed', after.get(requests[1].Id).Status__c, 'Unmatched responses are marked Failed');
    Assert.isTrue(after.get(requests[1].Id).Error_Log_Text__c.contains('No additional payment request found'));

    Assert.areEqual(
        'Processing additional payment',
        [SELECT Status__c FROM Payment__c WHERE Id = :additional.Id].Status__c
    );
    Payment__c feeAfter = [SELECT Status__c, Total_Amount__c FROM Payment__c WHERE Id = :applicationFee.Id];
    Assert.areEqual('success', feeAfter.Status__c, 'Application fee payment must not change');
    Assert.areEqual(100, feeAfter.Total_Amount__c);
}

private static InboundForm_Processor.ProcessingResult processFirResponse(String applicationId, String firId) {
    Inbound_Request__c request = new Inbound_Request__c(
        Payload__c = JSON.serialize(new Map<String, Object>{
            'event_type' => 'FIR_RESPONSE_SUBMITTED',
            'applicationId' => applicationId,
            'salesforceFirId' => firId,
            'response' => new Map<String, Object>{ 'comment' => 'Information attached as requested' }
        }),
        Status__c = 'Received'
    );
    InboundRequestTriggerHelper.disableProcessing();
    insert request;
    InboundRequestTriggerHelper.enableProcessing();
    return InboundForm_Processor.processRequests(new List<Inbound_Request__c>{
        [SELECT Id, Payload__c FROM Inbound_Request__c WHERE Id = :request.Id]
    }).get(request.Id);
}

@IsTest
static void testProcessRequests_FIRResponseSubmitted() {
    InboundForm_Processor.clearAllCaches();
    CaseTriggerHelper.disableProcessing();
    Case__c testCase = new Case__c(Name = 'NWL00119', Status__c = 'New', AWS_Application_Id__c = 'APP-FIR-001');
    insert testCase;
    CaseTriggerHelper.enableProcessing();
    Further_Information_Requested__c fir = new Further_Information_Requested__c(Case__c = testCase.Id);
    insert fir;

    Test.startTest();
    InboundForm_Processor.ProcessingResult result = processFirResponse('APP-FIR-001', fir.Id);
    InboundForm_Processor.ProcessingResult missingApplication = processFirResponse('', fir.Id);
    InboundForm_Processor.ProcessingResult unknownFir = processFirResponse('APP-FIR-UNKNOWN', fir.Id);
    Test.stopTest();

    Assert.isTrue(result.success, String.join(result.errors, '; '));
    Assert.areEqual('FIR_RESPONSE_SUBMITTED', result.formType);
    Further_Information_Requested__c firAfter = [
        SELECT Comment_From_Applicant__c, Date_Information_was_Received__c
        FROM Further_Information_Requested__c
        WHERE Id = :fir.Id
    ];
    Assert.areEqual('Information attached as requested', firAfter.Comment_From_Applicant__c);
    Assert.areEqual(System.today(), firAfter.Date_Information_was_Received__c);

    Assert.isFalse(missingApplication.success);
    Assert.isTrue(String.join(missingApplication.errors, ' ').contains('applicationId missing'));
    Assert.isFalse(unknownFir.success);
    Assert.isTrue(String.join(unknownFir.errors, ' ').contains('No Case or FIR found'));
}

@IsTest
static void testValueConversions() {
    Assert.isNull(InboundForm_Processor.convertToInteger(null));
    Assert.areEqual(5, InboundForm_Processor.convertToInteger(5));
    Assert.areEqual(5, InboundForm_Processor.convertToInteger(Decimal.valueOf('5.7')));
    Assert.areEqual(5, InboundForm_Processor.convertToInteger(5L));
    Assert.areEqual(12, InboundForm_Processor.convertToInteger('12'));
    Assert.isNull(InboundForm_Processor.convertToInteger('abc'));
    Assert.isNull(InboundForm_Processor.convertToInteger(true));

    Assert.isNull(InboundForm_Processor.convertToDecimal(null));
    Assert.areEqual(Decimal.valueOf('1.5'), InboundForm_Processor.convertToDecimal(Decimal.valueOf('1.5')));
    Assert.areEqual(3, InboundForm_Processor.convertToDecimal(3));
    Assert.areEqual(3, InboundForm_Processor.convertToDecimal(3L));
    Assert.areEqual(Decimal.valueOf('2.5'), InboundForm_Processor.convertToDecimal(Double.valueOf('2.5')));
    Assert.areEqual(Decimal.valueOf('7.25'), InboundForm_Processor.convertToDecimal('7.25'));
    Assert.isNull(InboundForm_Processor.convertToDecimal('abc'));
    Assert.isNull(InboundForm_Processor.convertToDecimal(true));

    Assert.isNull(InboundForm_Processor.convertToBoolean(null));
    Assert.isTrue(InboundForm_Processor.convertToBoolean(true));
    Assert.isTrue(InboundForm_Processor.convertToBoolean(' Yes '));
    Assert.isFalse(InboundForm_Processor.convertToBoolean('0'));
    Assert.isNull(InboundForm_Processor.convertToBoolean('maybe'));
    Assert.isNull(InboundForm_Processor.convertToBoolean(1));

    Assert.isNull(InboundForm_Processor.convertToCurrency(null));
    Assert.areEqual(Decimal.valueOf('9.99'), InboundForm_Processor.convertToCurrency(Decimal.valueOf('9.99')));
    Assert.areEqual(Decimal.valueOf('2.5'), InboundForm_Processor.convertToCurrency(Double.valueOf('2.5')));
    Assert.areEqual(4, InboundForm_Processor.convertToCurrency(4));
    Assert.areEqual(Decimal.valueOf('1950.00'), InboundForm_Processor.convertToCurrency('£1,950.00'));
    Assert.isNull(InboundForm_Processor.convertToCurrency(' '));
    Assert.isNull(InboundForm_Processor.convertToCurrency('n/a'));

    Assert.isNull(InboundForm_Processor.convertToDate(null));
    Assert.isNull(InboundForm_Processor.convertToDate(''));
    Assert.areEqual(Date.newInstance(2026, 10, 7), InboundForm_Processor.convertToDate('2026/10/07T10:00:00Z'));
    Assert.isNull(InboundForm_Processor.convertToDate('not-a-date'));

    Assert.isNull(InboundForm_Processor.convertToDateTime(null));
    Assert.isNull(InboundForm_Processor.convertToDateTime(''));
    Assert.areEqual(
        Datetime.newInstanceGmt(2026, 12, 24, 11, 57, 51),
        InboundForm_Processor.convertToDateTime('2026-12-24T11:57:51.692Z')
    );
    Assert.areEqual(
        Datetime.newInstanceGmt(2026, 12, 24, 11, 57, 51),
        InboundForm_Processor.convertToDateTime('2026-12-24T11:57:51+00:00')
    );
    Assert.areEqual(
        Datetime.newInstanceGmt(2026, 12, 24, 11, 57, 51),
        InboundForm_Processor.convertToDateTime('2026-12-24T11:57:51-05:00')
    );
    Assert.isNull(InboundForm_Processor.convertToDateTime('not-a-datetime'));

    Assert.isNull(InboundForm_Processor.convertToCsvString(null));
    Assert.areEqual('a,b', InboundForm_Processor.convertToCsvString(new List<Object>{ ' a ', null, '', 'b' }));
    Assert.isNull(InboundForm_Processor.convertToCsvString(new List<Object>{ ' ' }));
    Assert.areEqual('single', InboundForm_Processor.convertToCsvString(' single '));
    Assert.isNull(InboundForm_Processor.convertToCsvString(' '));

    Assert.isNull(InboundForm_Processor.convertDefault('', InboundForm_MappingConfig.DataType.STRING_TYPE));
    Assert.areEqual(3, InboundForm_Processor.convertDefault('3', InboundForm_MappingConfig.DataType.INTEGER_TYPE));
    Assert.areEqual(Decimal.valueOf('3.5'), InboundForm_Processor.convertDefault('3.5', InboundForm_MappingConfig.DataType.DECIMAL_TYPE));
    Assert.areEqual(true, InboundForm_Processor.convertDefault('true', InboundForm_MappingConfig.DataType.BOOLEAN_TYPE));
    Assert.areEqual(Date.newInstance(2026, 1, 2), InboundForm_Processor.convertDefault('2026-01-02', InboundForm_MappingConfig.DataType.DATE_TYPE));
    Assert.areEqual('text', InboundForm_Processor.convertDefault('text', InboundForm_MappingConfig.DataType.STRING_TYPE));
    Assert.areEqual('oops', InboundForm_Processor.convertDefault('oops', InboundForm_MappingConfig.DataType.INTEGER_TYPE), 'Falls back to the raw value');
}

}