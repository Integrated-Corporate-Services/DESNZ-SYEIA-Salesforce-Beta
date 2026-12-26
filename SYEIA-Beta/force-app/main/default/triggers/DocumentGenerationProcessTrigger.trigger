trigger DocumentGenerationProcessTrigger on DocumentGenerationProcess(after update) {
    new DocumentGenerationProcessTriggerHandler(Trigger.isExecuting, Trigger.size)
        .afterUpdate(Trigger.old, Trigger.new, Trigger.oldMap, Trigger.newMap);
}
