({
    CASE_OBJECT: 'Case__c',

    /**
     * The New button in a related list passes the parent record in the page
     * state. Newer releases send it as defaultFieldValues; older ones only send
     * inContextOfRef, a base64 page reference prefixed with "1.". Both are
     * checked, and only a Case__c parent is accepted.
     */
    parentCaseId: function (pageReference) {
        var state = (pageReference && pageReference.state) || {};

        if (state.defaultFieldValues) {
            var match = /(?:^|,)Case__c=([a-zA-Z0-9]{15,18})(?:,|$)/.exec(decodeURIComponent(state.defaultFieldValues));
            if (match) {
                return match[1];
            }
        }

        var context = state.inContextOfRef;
        if (context) {
            if (context.indexOf('1.') === 0) {
                context = context.substring(2);
            }
            try {
                var reference = JSON.parse(window.atob(context));
                var attributes = (reference && reference.attributes) || {};
                if (attributes.recordId && attributes.objectApiName === this.CASE_OBJECT) {
                    return attributes.recordId;
                }
            } catch (e) {
                // Not a page reference we understand; fall through to no case
            }
        }
        return null;
    },

    /**
     * In the console the override opens in a subtab under the case: close it
     * and refresh the case so the new objection shows in its list. Anywhere
     * else, go back to the case.
     */
    leave: function (component) {
        var helper = this;
        var workspace = component.find('workspace');

        workspace
            .isConsoleNavigation()
            .then(function (isConsole) {
                if (!isConsole) {
                    helper.backToCase(component);
                    return null;
                }
                return workspace.getFocusedTabInfo().then(function (tab) {
                    if (!tab.isSubtab) {
                        helper.backToCase(component);
                        return null;
                    }
                    var parentTabId = tab.parentTabId;
                    return workspace.closeTab({ tabId: tab.tabId }).then(function () {
                        if (!parentTabId) {
                            return null;
                        }
                        return workspace.focusTab({ tabId: parentTabId }).then(function () {
                            return workspace.refreshTab({ tabId: parentTabId, includeAllSubtabs: false });
                        });
                    });
                });
            })
            .catch(function () {
                helper.backToCase(component);
            });
    },

    backToCase: function (component) {
        var caseId = component.get('v.caseId');
        if (!caseId) {
            window.history.back();
            return;
        }
        component.find('navigation').navigate(
            {
                type: 'standard__recordPage',
                attributes: { recordId: caseId, objectApiName: this.CASE_OBJECT, actionName: 'view' }
            },
            true
        );
    }
});
