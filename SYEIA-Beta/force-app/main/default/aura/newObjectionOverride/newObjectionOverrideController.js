({
    init: function (component, event, helper) {
        component.set('v.caseId', helper.parentCaseId(component.get('v.pageReference')));
        component.set('v.resolved', true);
    },

    handleClose: function (component, event, helper) {
        helper.leave(component);
    }
});
