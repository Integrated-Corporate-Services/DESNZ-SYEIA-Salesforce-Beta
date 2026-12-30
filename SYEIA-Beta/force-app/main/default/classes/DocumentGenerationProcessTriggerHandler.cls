/**
 * Trigger handler for DocumentGenerationProcess (SYEIA-2483).
 * Implements TriggerHandler and delegates to ApplicantLetterRefreshService when a generation completes.
 */
public class DocumentGenerationProcessTriggerHandler implements TriggerHandler {
    public DocumentGenerationProcessTriggerHandler(Boolean triggerIsExecuting, Integer triggerSize) {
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
    }

    public void afterUpdate(
        List<SObject> oldRecords,
        List<SObject> newRecords,
        Map<Id, SObject> oldRecordMap,
        Map<Id, SObject> newRecordMap
    ) {
        ApplicantLetterRefreshService.handleGenerationUpdates(
            (List<DocumentGenerationProcess>) newRecords,
            oldRecordMap
        );
    }

    public void afterDelete(List<SObject> oldRecords, Map<Id, SObject> oldRecordMap) {
    }

    public void afterUndelete(List<SObject> newRecords, Map<Id, SObject> newRecordMap) {
    }
}
