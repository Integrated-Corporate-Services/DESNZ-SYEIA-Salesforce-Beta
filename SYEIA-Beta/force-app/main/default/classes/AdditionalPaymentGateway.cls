/**
 * Sends additional payment requests to AWS.
 *
 * The AWS contract has not been agreed yet, so the only sender is StubSender.
 * StubSender can never report success in production: it only succeeds when the org is a sandbox
 * AND AWS_EndPoints__c.Allow_Stub_Submission__c is ticked. Anywhere else it throws, so the
 * request is not saved and the Case Officer sees an error.
 *
 * Senders must treat Request.submissionKey as an idempotency key so a retried submission is not
 * raised twice on AWS.
 */
public with sharing class AdditionalPaymentGateway {
    public class Request {
        public Id caseId;
        public String awsApplicationId;
        public String applicantEmail;
        public Decimal amount;
        public String description;
        public String submissionKey;
    }

    public class Result {
        public String externalReference;
    }

    public class GatewayException extends Exception {
    }

    public interface Sender {
        Result send(Request request);
    }

    @TestVisible
    private static Sender senderOverride;

    @TestVisible
    private static Boolean isSandboxOverride;

    public static Sender getSender() {
        return senderOverride != null ? senderOverride : new StubSender();
    }

    public class StubSender implements Sender {
        public Result send(Request request) {
            if (!isStubAllowed()) {
                throw new GatewayException('Additional payment integration is not configured.');
            }
            Result result = new Result();
            result.externalReference = 'STUB-' + request.submissionKey;
            return result;
        }
    }

    @TestVisible
    private static Boolean isStubAllowed() {
        Boolean isSandbox = (Test.isRunningTest() && isSandboxOverride != null)
            ? isSandboxOverride
            : [SELECT IsSandbox FROM Organization LIMIT 1].IsSandbox;
        if (isSandbox != true) {
            return false;
        }
        AWS_EndPoints__c settings = AWS_EndPoints__c.getOrgDefaults();
        return settings != null && settings.Allow_Stub_Submission__c == true;
    }
}
