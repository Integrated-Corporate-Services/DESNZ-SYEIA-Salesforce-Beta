/**
 * Trigger handler for Applicant_Letters_Refresh__e (SYEIA-2483). Runs as the DocGen-enabled user configured in
 * PlatformEventSubscriberConfig for ApplicantLettersRefreshTrigger in each environment.
 */
public class ApplicantLettersRefreshTriggerHandler implements TriggerHandler {
    public ApplicantLettersRefreshTriggerHandler(Boolean triggerIsExecuting, Integer triggerSize) {
    }

    public void beforeInsert(List<SObject> newRecords) {
    }

    public void beforeUpdate(
        List<SObject> oldRecords,
        List<SObject> newRecords,
        Map<Id, SObject> oldRecordMap,
        Map<Id, SObject> newRecordMap
    ) {
    }

    public void beforeDelete(List<SObject> oldRecords, Map<Id, SObject> oldRecordMap) {
    }

    public void afterInsert(List<SObject> newRecords, Map<Id, SObject> newRecordMap) {
        try {
            ApplicantLetterRefreshService.refreshForEvents((List<Applicant_Letters_Refresh__e>) newRecords);
        } catch (Exception e) {
            // Letters stay blocked from sending (Applicant_Reassigned_On__c); log so they can be regenerated manually
            Logger.error('Applicant letter refresh failed: ' + e.getTypeName() + ': ' + e.getMessage());
            Logger.setScenario('ApplicantLettersRefreshTriggerHandler.afterInsert');
            Logger.saveLog();
        }
    }

    public void afterUpdate(
        List<SObject> oldRecords,
        List<SObject> newRecords,
        Map<Id, SObject> oldRecordMap,
        Map<Id, SObject> newRecordMap
    ) {
    }

    public void afterDelete(List<SObject> oldRecords, Map<Id, SObject> oldRecordMap) {
    }

    public void afterUndelete(List<SObject> newRecords, Map<Id, SObject> newRecordMap) {
    }
}
