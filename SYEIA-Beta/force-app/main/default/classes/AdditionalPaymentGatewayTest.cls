@IsTest
private class AdditionalPaymentGatewayTest {
    private static AdditionalPaymentGateway.Request buildRequest() {
        AdditionalPaymentGateway.Request request = new AdditionalPaymentGateway.Request();
        request.submissionKey = 'key-1';
        request.amount = 10;
        request.description = 'Test';
        return request;
    }

    private static void setStubSwitch(Boolean allowed) {
        upsert new AWS_EndPoints__c(SetupOwnerId = UserInfo.getOrganizationId(), Allow_Stub_Submission__c = allowed);
    }

    @IsTest
    static void stubNeverSucceedsInProductionEvenWhenSwitchIsOn() {
        setStubSwitch(true);
        AdditionalPaymentGateway.isSandboxOverride = false;

        try {
            new AdditionalPaymentGateway.StubSender().send(buildRequest());
            Assert.fail('The stub must not report success in production');
        } catch (AdditionalPaymentGateway.GatewayException e) {
            Assert.isTrue(e.getMessage().contains('not configured'), e.getMessage());
        }
    }

    @IsTest
    static void stubFailsInSandboxWhenSwitchIsOff() {
        setStubSwitch(false);
        AdditionalPaymentGateway.isSandboxOverride = true;

        try {
            new AdditionalPaymentGateway.StubSender().send(buildRequest());
            Assert.fail('The stub must not report success unless explicitly enabled');
        } catch (AdditionalPaymentGateway.GatewayException e) {
            Assert.isTrue(e.getMessage().contains('not configured'), e.getMessage());
        }
    }

    @IsTest
    static void stubFailsWhenNoSettingsExist() {
        AdditionalPaymentGateway.isSandboxOverride = true;

        Assert.isFalse(AdditionalPaymentGateway.isStubAllowed(), 'Missing settings must not allow the stub');
    }

    @IsTest
    static void stubSucceedsOnlyInSandboxWithSwitchOn() {
        setStubSwitch(true);
        AdditionalPaymentGateway.isSandboxOverride = true;

        AdditionalPaymentGateway.Result result = new AdditionalPaymentGateway.StubSender().send(buildRequest());

        Assert.areEqual('STUB-key-1', result.externalReference);
    }
}
