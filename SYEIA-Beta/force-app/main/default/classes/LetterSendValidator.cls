/**
 * SYEIA-2483: checks the selected letters immediately before Screen_NWL_Send_Letter sends the email.
 * Runs in system mode so Case Officers need no access to the letter tracking fields.
 */
public without sharing class LetterSendValidator {
    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;

        @InvocableVariable(label='Selected ContentVersion Ids (comma separated)')
        public String contentVersionIds;
    }

    public class Result {
        @InvocableVariable(label='Is Blocked')
        public Boolean isBlocked = false;

        @InvocableVariable(label='Message')
        public String message;
    }

    @InvocableMethod(
        label='Validate Letters Before Send'
        description='Blocks letters that are outdated or being updated after an applicant reassignment'
    )
    public static List<Result> validate(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            Result result = new Result();
            try {
                result.message = ApplicantLetterRefreshService.sendBlockReason(
                    request.caseId,
                    ApplicantLetterRefreshService.parseIds(request.contentVersionIds)
                );
            } catch (Exception e) {
                // Fail safe: if the letters cannot be checked they are not sent
                Logger.error('Letter send validation failed for Case ' + request.caseId + ': ' + e.getMessage());
                Logger.setScenario('LetterSendValidator.validate');
                Logger.saveLog();
                result.message = 'The selected letters could not be checked. Try again, or contact your administrator if the problem continues.';
            }
            result.isBlocked = result.message != null;
            results.add(result);
        }
        return results;
    }
}
