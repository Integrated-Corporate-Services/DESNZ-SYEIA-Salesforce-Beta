@IsTest
private class LatestFirControllerTest {

    @TestSetup
    static void setupData() {
        CaseTriggerHelper.disableProcessing();
        Case__c application = new Case__c(
            Name = 'NWL00999',
            AWS_Application_Id__c = 'AWS-LATESTFIR-001'
        );
        Database.insert(application, AccessLevel.SYSTEM_MODE);
        CaseTriggerHelper.enableProcessing();

        Id profileId = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' WITH SYSTEM_MODE LIMIT 1].Id;
        Id permissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'PS_Case_Read' WITH SYSTEM_MODE LIMIT 1].Id;
        User reader = new User(
            ProfileId = profileId,
            Username = readerUsername(application.Id),
            LastName = 'FIR Reader',
            Email = 'fir.reader@example.com',
            Alias = 'firread',
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Database.insert(reader, AccessLevel.SYSTEM_MODE);
            Database.insert(new PermissionSetAssignment(
                AssigneeId = reader.Id,
                PermissionSetId = permissionSetId
            ), AccessLevel.SYSTEM_MODE);
        }
    }

    private static Id caseId() {
        return [SELECT Id FROM Case__c WHERE AWS_Application_Id__c = 'AWS-LATESTFIR-001' WITH SYSTEM_MODE LIMIT 1].Id;
    }

    private static String readerUsername(Id cId) {
        return 'latest.fir.' + cId + '@example.com';
    }

    private static User reader(Id cId) {
        String username = readerUsername(cId);
        return [SELECT Id FROM User WHERE Username = :username WITH SYSTEM_MODE LIMIT 1];
    }

    @IsTest
    static void returnsLatestFir() {
        Id cId = caseId();

        Further_Information_Requested__c fir = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        System.runAs(reader(cId)) {
            Assert.isTrue(Schema.SObjectType.Further_Information_Requested__c.fields.Case__c.isAccessible(),
                'The case-read permission set must grant access to the Case lookup');
            Test.startTest();
            Id result = LatestFirController.getLatestFirId(cId);
            Test.stopTest();

            Assert.areEqual(fir.Id, result, 'Should return the FIR linked to the case');
        }
    }

    @IsTest
    static void returnsNewestWhenSeveralExist() {
        Id cId = caseId();

        Further_Information_Requested__c older = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(older, AccessLevel.SYSTEM_MODE);
        Test.setCreatedDate(older.Id, Datetime.now().addDays(-2));

        Further_Information_Requested__c newer = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(newer, AccessLevel.SYSTEM_MODE);

        System.runAs(reader(cId)) {
            Test.startTest();
            Id result = LatestFirController.getLatestFirId(cId);
            Test.stopTest();

            Assert.areEqual(newer.Id, result, 'Should return the most recently created FIR');
        }
    }

    @IsTest
    static void returnsNullWhenNoFir() {
        Id cId = caseId();
        System.runAs(reader(cId)) {
            Test.startTest();
            Id result = LatestFirController.getLatestFirId(cId);
            Test.stopTest();

            Assert.isNull(result, 'Should be null when the case has no FIR');
            Assert.isNull(LatestFirController.getLatestFirId(null), 'Should be null for a null case Id');
        }
    }
}