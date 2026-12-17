/**
 * S37 address mapping (sections.networkOperator.details.application_party):
 *   - organisation address (line1, line2, town_city, county, postcode) -> Address__c on the
 *     Organisation party, linked on organisation_id
 *   - contact person address (contact_person_*) -> Address__c on the Individual (Representative) party
 *   - no Address__c is created when all of an address's lines are empty
 */
@IsTest
private class InboundForm_S37AddressMappingTest {

    private static final String APPLICATION_ID = '16309c6a-ecb5-4099-9666-fbc34f1d1dcb';
    private static final String ORGANISATION_ID = '11111111-1111-1111-1111-111111111111';
    private static final String ORGANISATION_NAME = 'Electricity North West test';
    private static final String CONTACT_NAME = 'Sushant Choudhari';

    private static String quoted(String value) {
        return value == null ? 'null' : '"' + value + '"';
    }

    /**
     * Minimal valid S37 payload with an application_party block shaped like the portal sends it.
     */
    private static String s37Json(
            String orgLine1, String orgTown, String orgCounty, String orgPostcode,
            String contactLine1, String contactCity, String contactCounty, String contactPostcode) {
        return '{' +
            '"formType": "S37",' +
            '"applicationId": "' + APPLICATION_ID + '",' +
            '"sections": {' +
                '"location": {"routes": [{"routeName": "Route 1", "route_id": "R001",' +
                    '"gridPoints": [{"point_id": "P1", "easting": "123456", "northing": "654321"},' +
                    '{"point_id": "P2", "easting": "123457", "northing": "654322"}]}]},' +
                '"eiaFees": {"is_eia_development": false},' +
                '"networkOperator": {"details": {"application_party": {' +
                    '"role": "APPLICANT",' +
                    '"email": null,' +
                    '"line1": ' + quoted(orgLine1) + ',' +
                    '"line2": null,' +
                    '"county": ' + quoted(orgCounty) + ',' +
                    '"postcode": ' + quoted(orgPostcode) + ',' +
                    '"town_city": ' + quoted(orgTown) + ',' +
                    '"is_primary": true,' +
                    '"application_id": "' + APPLICATION_ID + '",' +
                    '"organisation_id": "' + ORGANISATION_ID + '",' +
                    '"organisation_name": "' + ORGANISATION_NAME + '",' +
                    '"contact_person_name": "' + CONTACT_NAME + '",' +
                    '"contact_person_email": "sushant.choudhari@ics.gov.uk",' +
                    '"contact_person_line1": ' + quoted(contactLine1) + ',' +
                    '"contact_person_line2": null,' +
                    '"contact_person_city": ' + quoted(contactCity) + ',' +
                    '"contact_person_county": ' + quoted(contactCounty) + ',' +
                    '"contact_person_postcode": ' + quoted(contactPostcode) +
                '}}}' +
            '}' +
        '}';
    }

    private static InboundForm_Processor.ProcessingResult process(String payload) {
        Inbound_Request__c request = new Inbound_Request__c(Payload__c = payload, Status__c = 'Received');
        InboundRequestTriggerHelper.disableProcessing();
        insert request;
        InboundRequestTriggerHelper.enableProcessing();

        InboundForm_Processor.clearAllCaches();
        InboundForm_ConfigRegistry.clearCache();

        Test.startTest();
        InboundForm_Processor.ProcessingResult result = InboundForm_Processor.processRequests(
            new List<Inbound_Request__c>{ request }).get(request.Id);
        Test.stopTest();
        return result;
    }

    private static Party__c party(String recordType) {
        return [
            SELECT Id, Name, Application_Party_Id__c
            FROM Party__c
            WHERE RecordType.DeveloperName = :recordType
            LIMIT 1
        ];
    }

    private static List<Address__c> addressesOf(Id partyId) {
        return [
            SELECT Id, Address_Line1__c, Address_Line_2__c, Town_City__c, County__c, Postcode__c,
                   Application_Party_Identification__c
            FROM Address__c
            WHERE Party__c = :partyId
        ];
    }

    // ========================================================================
    // TESTS
    // ========================================================================

    @IsTest
    static void testBothAddresses_AreCreatedOnTheRightParty() {
        InboundForm_Processor.ProcessingResult result = process(s37Json(
            'Org line 1', 'Org town', 'Org county', 'M1 1AA',
            'Contact line 1', 'Contact city', 'Contact county', 'LE3 0AW'));

        Assert.isTrue(result.success, 'S37 payload should process: ' + result.errors);

        Party__c organisation = party('Organisation');
        Assert.areEqual(ORGANISATION_NAME, organisation.Name);
        List<Address__c> orgAddresses = addressesOf(organisation.Id);
        Assert.areEqual(1, orgAddresses.size(), 'Organisation address is linked to the Organisation party');
        Assert.areEqual('Org line 1', orgAddresses[0].Address_Line1__c);
        Assert.areEqual('Org town', orgAddresses[0].Town_City__c);
        Assert.areEqual('Org county', orgAddresses[0].County__c, 'county is now mapped');
        Assert.areEqual('M1 1AA', orgAddresses[0].Postcode__c);
        Assert.areEqual(ORGANISATION_ID, orgAddresses[0].Application_Party_Identification__c);

        Party__c contact = party('Individual');
        Assert.areEqual(CONTACT_NAME, contact.Name);
        List<Address__c> contactAddresses = addressesOf(contact.Id);
        Assert.areEqual(1, contactAddresses.size(), 'Contact address is linked to the Individual party');
        Assert.areEqual('Contact line 1', contactAddresses[0].Address_Line1__c);
        Assert.areEqual('Contact city', contactAddresses[0].Town_City__c);
        Assert.areEqual('Contact county', contactAddresses[0].County__c);
        Assert.areEqual('LE3 0AW', contactAddresses[0].Postcode__c);

        Assert.areEqual(0, [SELECT COUNT() FROM Address__c WHERE Party__c = null],
            'No address is left without a party');
    }

    @IsTest
    static void testEmptyAddresses_AreNotCreated() {
        // As in QA today: every address line null
        InboundForm_Processor.ProcessingResult result = process(s37Json(
            null, null, null, null, null, null, null, null));

        Assert.isTrue(result.success, 'S37 payload should process: ' + result.errors);
        Assert.areEqual(1, [SELECT COUNT() FROM Party__c WHERE RecordType.DeveloperName = 'Organisation'],
            'Parties are still created');
        Assert.areEqual(0, [SELECT COUNT() FROM Address__c], 'No blank Address__c records');
    }

    @IsTest
    static void testOnlyContactAddress_CreatesOneAddressOnTheContact() {
        InboundForm_Processor.ProcessingResult result = process(s37Json(
            null, null, null, null,
            null, null, null, 'LE3 0AW'));

        Assert.isTrue(result.success, 'S37 payload should process: ' + result.errors);
        Assert.areEqual(0, addressesOf(party('Organisation').Id).size(), 'Empty organisation address skipped');
        List<Address__c> contactAddresses = addressesOf(party('Individual').Id);
        Assert.areEqual(1, contactAddresses.size(), 'One populated line is enough to create the address');
        Assert.areEqual('LE3 0AW', contactAddresses[0].Postcode__c);
    }

    @IsTest
    static void testHasRequiredValue() {
        InboundForm_MappingConfig.CollectionConfig noRule = new InboundForm_MappingConfig.CollectionConfig();
        InboundForm_MappingConfig.CollectionConfig rule = new InboundForm_MappingConfig.CollectionConfig()
            .setRequireAnyOf(new Set<String>{ 'Address_Line1__c', 'Postcode__c' });

        Address__c blank = new Address__c(Address_Line1__c = ' ', Country__c = 'United Kingdom');
        Address__c withPostcode = new Address__c(Postcode__c = 'M1 1AA');

        Assert.isTrue(InboundForm_Processor.hasRequiredValue(blank, noRule), 'No rule - always created');
        Assert.isFalse(InboundForm_Processor.hasRequiredValue(blank, rule),
            'Blank lines (and fields outside the rule, e.g. country) do not count');
        Assert.isTrue(InboundForm_Processor.hasRequiredValue(withPostcode, rule));
    }
}
