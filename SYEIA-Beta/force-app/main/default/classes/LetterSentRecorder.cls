/**
 * SYEIA-2483: called by Screen_NWL_Send_Letter after the email is sent and its Email_Tracking__c record created.
 * Records the sent document and version ids and marks tracked letters Sent. Never fails the flow: the email has
 * already gone, so a problem is logged instead.
 */
public without sharing class LetterSentRecorder {
    public class Request {
        @InvocableVariable(label='Email Tracking Id' required=true)
        public Id emailTrackingId;

        @InvocableVariable(label='Sent ContentVersion Ids (comma separated)')
        public String contentVersionIds;
    }

    @InvocableMethod(
        label='Record Sent Letters'
        description='Records the sent letter versions on Email Tracking and marks them Sent'
    )
    public static void record(List<Request> requests) {
        for (Request request : requests) {
            try {
                ApplicantLetterRefreshService.recordSent(
                    request.emailTrackingId,
                    ApplicantLetterRefreshService.parseIds(request.contentVersionIds)
                );
            } catch (Exception e) {
                Logger.error(
                    'Sent letters not recorded for Email Tracking ' + request.emailTrackingId + ': ' + e.getMessage()
                );
                Logger.setScenario('LetterSentRecorder.record');
                Logger.saveLog();
            }
        }
    }
}
