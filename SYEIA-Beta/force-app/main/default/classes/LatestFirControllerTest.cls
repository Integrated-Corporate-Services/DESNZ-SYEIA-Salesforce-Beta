@IsTest
private class LatestFirControllerTest {

    @TestSetup
    static void setupData() {
        Id userId = UserInfo.getUserId();
        Id permissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'PS_Case_Read' WITH SYSTEM_MODE LIMIT 1].Id;
        if ([SELECT COUNT() FROM PermissionSetAssignment
             WHERE AssigneeId = :userId AND PermissionSetId = :permissionSetId WITH SYSTEM_MODE] == 0) {
            System.runAs(new User(Id = userId)) {
                Database.insert(new PermissionSetAssignment(
                    AssigneeId = userId,
                    PermissionSetId = permissionSetId
                ), AccessLevel.SYSTEM_MODE);
            }
        }
        CaseTriggerHelper.disableProcessing();
        Database.insert(new Case__c(
            Name                  = 'NWL00999',
            AWS_Application_Id__c = 'AWS-LATESTFIR-001'
        ), AccessLevel.SYSTEM_MODE);
        CaseTriggerHelper.enableProcessing();
    }

    private static Id caseId() {
        return [SELECT Id FROM Case__c WHERE AWS_Application_Id__c = 'AWS-LATESTFIR-001' WITH SYSTEM_MODE LIMIT 1].Id;
    }

    @IsTest
    static void returnsLatestFir() {
        Id cId = caseId();

        Further_Information_Requested__c fir = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(fir, AccessLevel.SYSTEM_MODE);

        Test.startTest();
        Id result = LatestFirController.getLatestFirId(cId);
        Test.stopTest();

        Assert.areEqual(fir.Id, result, 'Should return the FIR linked to the case');
    }

    @IsTest
    static void returnsNewestWhenSeveralExist() {
        Id cId = caseId();

        Further_Information_Requested__c older = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(older, AccessLevel.SYSTEM_MODE);
        Test.setCreatedDate(older.Id, Datetime.now().addDays(-2));

        Further_Information_Requested__c newer = new Further_Information_Requested__c(Case__c = cId);
        Database.insert(newer, AccessLevel.SYSTEM_MODE);

        Test.startTest();
        Id result = LatestFirController.getLatestFirId(cId);
        Test.stopTest();

        Assert.areEqual(newer.Id, result, 'Should return the most recently created FIR');
    }

    @IsTest
    static void returnsNullWhenNoFir() {
        Test.startTest();
        Id result = LatestFirController.getLatestFirId(caseId());
        Test.stopTest();

        Assert.isNull(result, 'Should be null when the case has no FIR');
        Assert.isNull(LatestFirController.getLatestFirId(null), 'Should be null for a null case Id');
    }
}