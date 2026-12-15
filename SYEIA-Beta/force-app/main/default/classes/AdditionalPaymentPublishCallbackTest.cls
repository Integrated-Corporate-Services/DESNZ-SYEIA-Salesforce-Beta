@IsTest
private class AdditionalPaymentPublishCallbackTest {
    private static final String KEY = 'c71d9f4b-8e52-4a3f-b6d1-91e7c2a5f84e';

    private static AdditionalPaymentGateway.Request buildRequest() {
        AdditionalPaymentGateway.Request request = new AdditionalPaymentGateway.Request();
        request.caseType = 'Necessary Wayleaves';
        request.awsApplicationId = 'APP-UUID-1';
        request.applicantEmail = 'alex.smith@applicant.co.uk';
        request.amount = 10;
        request.description = 'Fee';
        request.requestedDate = Date.today();
        request.status = 'Additional payment requested';
        request.submissionKey = KEY;
        request.createdById = UserInfo.getUserId();
        request.createdDate = Datetime.now();
        return request;
    }

    @IsTest
    static void asyncPublishFailureIsLoggedWithPaymentRequestId() {
        Test.startTest();
        new AdditionalPaymentGateway.EventRelaySender().send(buildRequest());
        Test.getEventBus().fail();
        Test.stopTest();

        Assert.areEqual(new List<String>{ KEY }, AdditionalPaymentPublishCallback.failedPaymentRequestIds);
        Assert.isTrue(AdditionalPaymentPublishCallback.publishedPaymentRequestIds.isEmpty());
    }

    @IsTest
    static void successfulPublishIsRecordedWithPaymentRequestId() {
        Test.startTest();
        new AdditionalPaymentGateway.EventRelaySender().send(buildRequest());
        Test.getEventBus().deliver();
        Test.stopTest();

        Assert.areEqual(new List<String>{ KEY }, AdditionalPaymentPublishCallback.publishedPaymentRequestIds);
        Assert.isTrue(AdditionalPaymentPublishCallback.failedPaymentRequestIds.isEmpty());
    }
}
