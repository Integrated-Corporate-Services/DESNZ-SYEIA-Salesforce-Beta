import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getObjections from '@salesforce/apex/ObjectionController.getObjections';
import NewObjection from 'c/newObjection';

// The design's columns: Reference | From | Received | Source | Status
export const COLUMNS = [
    {
        label: 'Reference',
        fieldName: 'url',
        type: 'url',
        sortable: true,
        typeAttributes: { label: { fieldName: 'reference' }, target: '_self', tooltip: { fieldName: 'reference' } }
    },
    { label: 'From', fieldName: 'from', type: 'text', sortable: true },
    {
        label: 'Received',
        fieldName: 'received',
        type: 'date-local',
        sortable: true,
        typeAttributes: { day: 'numeric', month: 'short', year: 'numeric' }
    },
    { label: 'Source', fieldName: 'source', type: 'text', sortable: true },
    { label: 'Status', fieldName: 'status', type: 'text', sortable: true }
];

export const MESSAGES = {
    loadFailed: 'The objections could not be loaded. Refresh the page to try again.',
    added: 'Objection added'
};

// The Reference column links to the record but should sort by its text
const SORT_KEYS = { url: 'reference' };

function toRow(objection) {
    return {
        id: objection.Id,
        url: `/lightning/r/Objection__c/${objection.Id}/view`,
        reference: objection.Name,
        from: objection.Contact_Name__c,
        received: objection.Date_Submitted__c,
        source: objection.Source__c,
        status: objection.Status__c
    };
}

/**
 * The Objections tab on a case, drawn to the design rather than as a standard
 * related list: an "Objections (n)" bar with a New objection button, over a
 * table of every objection. The button opens the New objection modal over the
 * case page.
 */
export default class CaseObjections extends LightningElement {
    @api recordId;

    columns = COLUMNS;
    rows = [];
    loaded = false;
    errorMessage;
    sortedBy;
    sortedDirection = 'asc';
    wiredObjections;

    @wire(getObjections, { caseId: '$recordId' })
    handleObjections(result) {
        this.wiredObjections = result;
        if (result.data) {
            this.rows = this.sort(result.data.map(toRow));
            this.errorMessage = undefined;
            this.loaded = true;
        } else if (result.error) {
            this.rows = [];
            this.errorMessage = MESSAGES.loadFailed;
            this.loaded = true;
        }
    }

    get count() {
        return this.rows.length;
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    get isEmpty() {
        return this.loaded && !this.errorMessage && this.rows.length === 0;
    }

    handleSort(event) {
        this.sortedBy = event.detail.fieldName;
        this.sortedDirection = event.detail.sortDirection;
        this.rows = this.sort([...this.rows]);
    }

    sort(rows) {
        if (!this.sortedBy) {
            return rows;
        }
        const key = SORT_KEYS[this.sortedBy] || this.sortedBy;
        const direction = this.sortedDirection === 'desc' ? -1 : 1;
        return rows.sort((a, b) => {
            const left = a[key] || '';
            const right = b[key] || '';
            if (left === right) {
                return 0;
            }
            return left > right ? direction : -direction;
        });
    }

    async handleNewObjection() {
        const result = await NewObjection.open({
            size: 'small',
            description: 'Add an objection to this case',
            recordId: this.recordId
        });
        if (result && result.objectionId) {
            this.dispatchEvent(new ShowToastEvent({ title: MESSAGES.added, variant: 'success' }));
            await refreshApex(this.wiredObjections);
        }
    }
}
