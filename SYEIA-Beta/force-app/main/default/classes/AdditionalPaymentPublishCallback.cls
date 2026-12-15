/**
 * Asynchronous outcome of publishing Additional_Payment_Request_Event__e to the event bus.
 * Success means the event was published to the bus for Event Relay to forward. It is NOT an
 * acknowledgement from AWS. Failures are logged with the paymentRequestId so they can be followed up.
 */
public with sharing class AdditionalPaymentPublishCallback implements EventBus.EventPublishFailureCallback, EventBus.EventPublishSuccessCallback {
    private final Map<String, String> paymentRequestIdByEventUuid;

    @TestVisible
    private static List<String> failedPaymentRequestIds = new List<String>();

    @TestVisible
    private static List<String> publishedPaymentRequestIds = new List<String>();

    public AdditionalPaymentPublishCallback(Map<String, String> paymentRequestIdByEventUuid) {
        this.paymentRequestIdByEventUuid = paymentRequestIdByEventUuid;
    }

    public void onFailure(EventBus.FailureResult result) {
        for (String eventUuid : result.getEventUuids()) {
            String paymentRequestId = paymentRequestIdByEventUuid.get(eventUuid);
            failedPaymentRequestIds.add(paymentRequestId);
            Logger.error(
                'Additional payment request event failed to publish to the event bus and was not sent to AWS. ' +
                    'paymentRequestId=' +
                    paymentRequestId +
                    ', eventUuid=' +
                    eventUuid
            );
        }
        Logger.setScenario('AdditionalPaymentPublishCallback.onFailure');
        Logger.saveLog();
    }

    public void onSuccess(EventBus.SuccessResult result) {
        for (String eventUuid : result.getEventUuids()) {
            String paymentRequestId = paymentRequestIdByEventUuid.get(eventUuid);
            publishedPaymentRequestIds.add(paymentRequestId);
            Logger.info(
                'Additional payment request event published to the event bus (not an AWS acknowledgement). ' +
                    'paymentRequestId=' +
                    paymentRequestId +
                    ', eventUuid=' +
                    eventUuid
            );
        }
        Logger.setScenario('AdditionalPaymentPublishCallback.onSuccess');
        Logger.saveLog();
    }
}
