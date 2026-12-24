import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getDocuments from '@salesforce/apex/ObjectionController.getDocuments';

const DOWNLOAD_PATH = '/sfc/servlet.shepherd/document/download/';

// File name | File type | Date added (SYEIA-2969 AC1). The name downloads the file (AC2).
export const COLUMNS = [
    {
        label: 'File name',
        fieldName: 'downloadUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'title' }, target: '_self', tooltip: 'Download' }
    },
    { label: 'File type', fieldName: 'fileType', type: 'text' },
    {
        label: 'Date added',
        fieldName: 'dateAdded',
        type: 'date',
        typeAttributes: { day: 'numeric', month: 'short', year: 'numeric' }
    }
];

export const MESSAGES = {
    loadFailed: 'The documents could not be loaded. Refresh the page to try again.',
    uploaded: (count) => `${count} ${count === 1 ? 'document' : 'documents'} added`
};

export function downloadUrl(documentIds) {
    return `${DOWNLOAD_PATH}${documentIds.join('/')}?OperationContext=S1`;
}

/**
 * The Documents tab on an objection: a "Documents (n)" bar with Download all
 * and an upload button, over the files linked to the objection.
 */
export default class ObjectionDocuments extends LightningElement {
    @api recordId;

    columns = COLUMNS;
    rows = [];
    loaded = false;
    errorMessage;
    wiredDocuments;

    @wire(getDocuments, { objectionId: '$recordId' })
    handleDocuments(result) {
        this.wiredDocuments = result;
        if (result.data) {
            this.rows = result.data.map((document) => ({
                id: document.documentId,
                title: document.title,
                fileType: document.fileType,
                dateAdded: document.dateAdded,
                downloadUrl: downloadUrl([document.documentId])
            }));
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

    get isDownloadAllDisabled() {
        return this.rows.length === 0;
    }

    // Several Ids in one download URL come back as a single zip (AC3)
    handleDownloadAll() {
        if (!this.rows.length) {
            return;
        }
        window.open(downloadUrl(this.rows.map((row) => row.id)), '_self');
    }

    async handleUploadFinished(event) {
        const count = (event.detail.files || []).length;
        this.dispatchEvent(new ShowToastEvent({ title: MESSAGES.uploaded(count), variant: 'success' }));
        await refreshApex(this.wiredDocuments);
    }
}
