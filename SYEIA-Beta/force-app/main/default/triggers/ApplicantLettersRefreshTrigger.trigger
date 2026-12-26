trigger ApplicantLettersRefreshTrigger on Applicant_Letters_Refresh__e(after insert) {
    new ApplicantLettersRefreshTriggerHandler(Trigger.isExecuting, Trigger.size)
        .afterInsert(Trigger.new, Trigger.newMap);
}
