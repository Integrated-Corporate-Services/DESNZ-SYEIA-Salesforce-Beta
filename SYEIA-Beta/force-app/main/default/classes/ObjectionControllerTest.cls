@IsTest
private class ObjectionControllerTest {
    private static final String CASE_NAME = 'CPO-OBJ-TEST';
    private static final List<String> CASE_WORKER_PERMISSION_SETS = new List<String>{
        'PS_Case_Create_Edit',
        'PS_Case_Management_Suite',
        'PS_Case_Read'
    };

    @TestSetup
    static void setUp() {
        Party__c dno = new Party__c(Name = 'Test Networks', Party_Type__c = 'DNO');
        insert dno;

        insert new Case__c(
            Name = CASE_NAME,
            Case_Type__c = 'Compulsory Purchase Order',
            Status__c = 'In-Progress',
            DNO__c = dno.Id
        );
    }

    private static Case__c getCase() {
        return [SELECT Id FROM Case__c WHERE Name = :CASE_NAME LIMIT 1];
    }

    private static ObjectionController.ObjectionInput input() {
        ObjectionController.ObjectionInput details = new ObjectionController.ObjectionInput();
        details.contactName = 'Hartley Moss';
        details.email = 'hartley.moss@example.co.uk';
        details.address = 'Ridge Cottage, Ridge Lane. Northtown. NT4 2PL';
        details.objectorType = 'Myself';
        details.objectorName = 'Hartley Moss';
        details.objectionSummary = 'We object to the access track planned along Ridge Lane.';
        details.dateSubmitted = '2026-10-07';
        details.source = 'Letter';
        return details;
    }

    private static ObjectionController.UploadedFile file(String name, String body) {
        ObjectionController.UploadedFile f = new ObjectionController.UploadedFile();
        f.name = name;
        f.base64 = EncodingUtil.base64Encode(Blob.valueOf(body));
        return f;
    }

    private static Objection__c reload(Id objectionId) {
        return [
            SELECT
                Id,
                Case__c,
                Contact_Name__c,
                Email__c,
                Address__c,
                Objector_Type__c,
                Objector_Name__c,
                Objection_Summary__c,
                Date_Submitted__c,
                Source__c,
                Status__c,
                Supporting_Documents__c
            FROM Objection__c
            WHERE Id = :objectionId
        ];
    }

    @IsTest
    static void createsTheObjectionFromTheModalFields() {
        Case__c cpoCase = getCase();

        Test.startTest();
        Id objectionId = ObjectionController.createObjection(cpoCase.Id, input(), null);
        Test.stopTest();

        Objection__c objection = reload(objectionId);
        Assert.areEqual(cpoCase.Id, objection.Case__c, 'The objection should hang off the case it was raised on');
        Assert.areEqual('Hartley Moss', objection.Contact_Name__c, 'Name should be saved');
        Assert.areEqual('hartley.moss@example.co.uk', objection.Email__c, 'Email should be saved');
        Assert.areEqual(
            'Ridge Cottage, Ridge Lane. Northtown. NT4 2PL',
            objection.Address__c,
            'Address should be saved'
        );
        Assert.areEqual('Myself', objection.Objector_Type__c, 'Objector type should be saved');
        Assert.areEqual('Hartley Moss', objection.Objector_Name__c, 'Objector name should be saved');
        Assert.areEqual(
            Date.newInstance(2026, 10, 7),
            objection.Date_Submitted__c,
            'The date should be read as a plain date, with no timezone shift'
        );
        Assert.areEqual('Letter', objection.Source__c, 'Source should be saved');
        Assert.areEqual('Live', objection.Status__c, 'A new objection starts Live');
    }

    @IsTest
    static void recordsThatNoDocumentsWereSupplied() {
        Case__c cpoCase = getCase();

        Test.startTest();
        Id objectionId = ObjectionController.createObjection(cpoCase.Id, input(), new List<ObjectionController.UploadedFile>());
        Test.stopTest();

        Assert.areEqual(
            'No',
            reload(objectionId).Supporting_Documents__c,
            'With no files the objection should say no supporting documents'
        );
    }

    @IsTest
    static void attachesSupportingDocumentsToTheObjection() {
        Case__c cpoCase = getCase();
        List<ObjectionController.UploadedFile> files = new List<ObjectionController.UploadedFile>{
            file('ridge-lane-photos.pdf', 'photo bytes'),
            file('letter.pdf', 'letter bytes')
        };

        Test.startTest();
        Id objectionId = ObjectionController.createObjection(cpoCase.Id, input(), files);
        Test.stopTest();

        Assert.areEqual(
            'Yes',
            reload(objectionId).Supporting_Documents__c,
            'With files the objection should say supporting documents were supplied'
        );

        List<ContentDocumentLink> links = [
            SELECT ContentDocument.Title
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :objectionId
        ];
        Assert.areEqual(2, links.size(), 'Both files should be linked to the objection, not to the case');
        Set<String> titles = new Set<String>();
        for (ContentDocumentLink link : links) {
            titles.add(link.ContentDocument.Title);
        }
        Assert.isTrue(titles.contains('ridge-lane-photos.pdf'), 'The first file should keep its name');
        Assert.isTrue(titles.contains('letter.pdf'), 'The second file should keep its name');
    }

    @IsTest
    static void refusesAnObjectionWithNoName() {
        Case__c cpoCase = getCase();
        ObjectionController.ObjectionInput details = input();
        details.contactName = '   ';

        Test.startTest();
        String message = messageFrom(cpoCase.Id, details, null);
        Test.stopTest();

        Assert.areEqual(ObjectionController.NAME_REQUIRED, message, 'A missing name should be reported to the user');
        Assert.areEqual(0, [SELECT COUNT() FROM Objection__c], 'Nothing should be saved');
    }

    @IsTest
    static void refusesAnObjectionWithNoDate() {
        Case__c cpoCase = getCase();
        ObjectionController.ObjectionInput details = input();
        details.dateSubmitted = null;

        Test.startTest();
        String message = messageFrom(cpoCase.Id, details, null);
        Test.stopTest();

        Assert.areEqual(ObjectionController.DATE_REQUIRED, message, 'A missing date should be reported to the user');
    }

    @IsTest
    static void refusesADateItCannotRead() {
        Case__c cpoCase = getCase();
        ObjectionController.ObjectionInput details = input();
        details.dateSubmitted = 'the seventh of October';

        Test.startTest();
        String message = messageFrom(cpoCase.Id, details, null);
        Test.stopTest();

        Assert.areEqual(ObjectionController.DATE_INVALID, message, 'An unreadable date should be reported to the user');
    }

    @IsTest
    static void refusesAnObjectionWithNoCase() {
        Test.startTest();
        String message = messageFrom(null, input(), null);
        Test.stopTest();

        Assert.areEqual(ObjectionController.CASE_REQUIRED, message, 'An objection must belong to a case');
    }

    @IsTest
    static void refusesFilesTooLargeToSendThisWay() {
        Case__c cpoCase = getCase();
        ObjectionController.maxTotalBase64Chars = 4;

        Test.startTest();
        String message = messageFrom(
            cpoCase.Id,
            input(),
            new List<ObjectionController.UploadedFile>{ file('big.pdf', 'well over four characters') }
        );
        Test.stopTest();

        Assert.areEqual(
            ObjectionController.FILES_TOO_LARGE,
            message,
            'Oversized files should be refused with advice rather than a heap error'
        );
        Assert.areEqual(0, [SELECT COUNT() FROM Objection__c], 'Nothing should be saved when the files are refused');
    }

    @IsTest
    static void refusesAUserWhoCannotCreateObjections() {
        Case__c cpoCase = getCase();
        User noAccess = createUserWithoutObjectionAccess();

        String message;
        Test.startTest();
        System.runAs(noAccess) {
            message = messageFrom(cpoCase.Id, input(), null);
        }
        Test.stopTest();

        Assert.areEqual(
            ObjectionController.NO_ACCESS,
            message,
            'A user without create access should be told, not given a raw platform error'
        );
    }

    @IsTest
    static void letsACaseWorkerAddAnObjection() {
        Case__c cpoCase = getCase();
        User caseWorker = createCaseWorker();
        // Objections are ControlledByParent, so the worker needs the case itself
        cpoCase.OwnerId = caseWorker.Id;
        update cpoCase;

        Id objectionId;
        Test.startTest();
        System.runAs(caseWorker) {
            objectionId = ObjectionController.createObjection(cpoCase.Id, input(), null);
        }
        Test.stopTest();

        Assert.isNotNull(objectionId, 'A case worker holding the case permission sets should be able to add one');
    }

    @IsTest
    static void listsTheCaseObjectionsOldestFirst() {
        Case__c cpoCase = getCase();
        insert new List<Objection__c>{
            new Objection__c(Case__c = cpoCase.Id, Contact_Name__c = 'Later', Date_Submitted__c = Date.newInstance(2026, 11, 8), Source__c = 'Email', Status__c = 'Live'),
            new Objection__c(Case__c = cpoCase.Id, Contact_Name__c = 'Earlier', Date_Submitted__c = Date.newInstance(2026, 10, 7), Source__c = 'Letter', Status__c = 'Withdrawn')
        };

        Test.startTest();
        List<Objection__c> rows = ObjectionController.getObjections(cpoCase.Id);
        Test.stopTest();

        Assert.areEqual(2, rows.size(), 'Live and withdrawn objections should both be listed');
        Assert.areEqual('Earlier', rows[0].Contact_Name__c, 'The oldest objection should come first');
        Assert.areEqual('Withdrawn', rows[0].Status__c, 'Withdrawn objections should keep their status');
        Assert.isNotNull(rows[0].Name, 'The reference should be returned for the link');
    }

    @IsTest
    static void listsNothingForACaseWithNoObjections() {
        Test.startTest();
        List<Objection__c> rows = ObjectionController.getObjections(getCase().Id);
        Test.stopTest();

        Assert.areEqual(0, rows.size(), 'A case with no objections should give an empty list');
    }

    /** Runs the controller and returns the message the browser would be shown. */
    private static String messageFrom(
        Id caseId,
        ObjectionController.ObjectionInput details,
        List<ObjectionController.UploadedFile> files
    ) {
        try {
            ObjectionController.createObjection(caseId, details, files);
            return null;
        } catch (AuraHandledException e) {
            return e.getMessage();
        }
    }

    private static User buildUser(String alias) {
        return new User(
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Base Employee' LIMIT 1].Id,
            Username = alias + '.' + UserInfo.getOrganizationId() + '@example.com.syeia',
            Email = alias + '@example.com',
            LastName = 'Objector Tester',
            Alias = alias,
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
    }

    // Base Employee carries the field permissions but not the object permission,
    // which comes from the case permission sets
    private static User createUserWithoutObjectionAccess() {
        User user;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            user = buildUser('objno');
            insert user;
        }
        return user;
    }

    private static User createCaseWorker() {
        User user;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            user = buildUser('objyes');
            insert user;
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
            for (PermissionSet permissionSet : [
                SELECT Id
                FROM PermissionSet
                WHERE Name IN :CASE_WORKER_PERMISSION_SETS
            ]) {
                assignments.add(new PermissionSetAssignment(AssigneeId = user.Id, PermissionSetId = permissionSet.Id));
            }
            insert assignments;
        }
        return user;
    }
}
