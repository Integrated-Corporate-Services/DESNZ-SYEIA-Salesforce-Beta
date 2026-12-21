public with sharing class AdditionalPaymentController {
    @TestVisible
    private static final String UNEXPECTED_ERROR = 'Something went wrong. Try again, or contact your administrator if the problem continues.';

    @AuraEnabled
    public static AdditionalPaymentService.RequestContext getRequestContext(Id caseId) {
        try {
            return AdditionalPaymentService.getRequestContext(caseId);
        } catch (AdditionalPaymentService.ServiceException e) {
            throw toAuraException(e.getMessage());
        } catch (Exception e) {
            throw unexpected(e, 'AdditionalPaymentController.getRequestContext');
        }
    }

    @AuraEnabled
    public static AdditionalPaymentService.SubmissionResult submitRequest(
        Id caseId,
        Decimal amount,
        String description,
        String submissionKey
    ) {
        try {
            return AdditionalPaymentService.submit(caseId, amount, description, submissionKey);
        } catch (AdditionalPaymentService.ServiceException e) {
            throw toAuraException(e.getMessage());
        } catch (Exception e) {
            throw unexpected(e, 'AdditionalPaymentController.submitRequest');
        }
    }

    @AuraEnabled
    public static void withdrawRequest(Id caseId, Id paymentId, String reason) {
        try {
            AdditionalPaymentService.withdraw(caseId, paymentId, reason);
        } catch (AdditionalPaymentService.ServiceException e) {
            throw toAuraException(e.getMessage());
        } catch (Exception e) {
            throw unexpected(e, 'AdditionalPaymentController.withdrawRequest');
        }
    }

    @AuraEnabled
    public static String getDocumentDownloadUrl(Id caseId, Id paymentId, String documentId) {
        try {
            return AdditionalPaymentService.getDocumentDownloadUrl(caseId, paymentId, documentId);
        } catch (AdditionalPaymentService.ServiceException e) {
            throw toAuraException(e.getMessage());
        } catch (Exception e) {
            throw unexpected(e, 'AdditionalPaymentController.getDocumentDownloadUrl');
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<AdditionalPaymentService.AdditionalPaymentRequest> getAdditionalPayments(Id caseId) {
        try {
            return AdditionalPaymentService.getRequests(caseId);
        } catch (Exception e) {
            // Cacheable methods cannot save logs, so only debug here
            System.debug(
                LoggingLevel.ERROR,
                'getAdditionalPayments failed: ' + e.getTypeName() + ': ' + e.getMessage()
            );
            throw toAuraException(UNEXPECTED_ERROR);
        }
    }

    // Internal error details are logged, never returned to the browser
    private static AuraHandledException unexpected(Exception e, String scenario) {
        AdditionalPaymentService.logError(e.getTypeName() + ': ' + e.getMessage(), scenario);
        return toAuraException(UNEXPECTED_ERROR);
    }

    private static AuraHandledException toAuraException(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }
}
