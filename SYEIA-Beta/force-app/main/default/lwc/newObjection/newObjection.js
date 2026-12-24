import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import createObjection from '@salesforce/apex/ObjectionController.createObjection';

export const OBJECTOR_TYPES = [
    { label: 'Myself', value: 'Myself' },
    { label: 'An organisation I own or work for', value: 'An organisation I own or work for' },
    { label: 'A person, group or organisation I represent', value: 'A person, group or organisation I represent' }
];

export const SOURCES = [
    { label: 'Online form', value: 'Online form' },
    { label: 'Letter', value: 'Letter' },
    { label: 'Email', value: 'Email' }
];

export const MESSAGES = {
    completeEveryField: 'You must complete every required field before you can save.',
    nameMissing: 'Enter the name of the person who sent the objection in',
    objectorTypeMissing: 'Select the objector type',
    dateMissing: 'Enter the date the objection was submitted',
    sourceMissing: 'Select how the objection reached us',
    unreadableFile: 'One of those files could not be read. Remove it and try again.',
    noCase: 'Open New objection from the Objections list on a case.',
    success: 'Objection added'
};

// Base64 inflates the bytes by about a third, and Apex has to hold the lot in
// heap. Refuse early with advice rather than failing mid-save.
export const MAX_TOTAL_BYTES = 2500000;
export const FILES_TOO_LARGE =
    'Those files are too large to upload here. Save the objection without them, then add them on its Documents tab.';

function reduceError(error) {
    if (!error) {
        return 'Something went wrong. Try again.';
    }
    if (Array.isArray(error.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error.body?.message || error.message || 'Something went wrong. Try again.';
}

// The design shows sizes as "0.6 MB"
export function formatSize(bytes) {
    if (bytes >= 100 * 1024) {
        return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    }
    return `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

// FileReader gives a data URL; Apex wants only the base64 after the comma
function readAsBase64(file) {
    return new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
            const result = reader.result || '';
            const comma = result.indexOf(',');
            resolve(comma >= 0 ? result.substring(comma + 1) : result);
        };
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(file);
    });
}

/**
 * The New objection modal. Opened by the newObjectionOverride Aura component,
 * which replaces the Objection New button and passes in the case. It renders
 * its own modal, and fires "close" (with the new objection's Id after a save)
 * for the wrapper to take the user back to the case.
 */
export default class NewObjection extends LightningElement {
    @api recordId;

    contactName = '';
    email = '';
    address = '';
    objectorType = 'Myself';
    objectorName = '';
    objectionSummary = '';
    dateSubmitted = '';
    source = '';

    files = [];
    isSaving = false;
    bannerMessage;

    objectorTypeOptions = OBJECTOR_TYPES;
    sourceOptions = SOURCES;
    acceptedFormats = '.pdf,.doc,.docx,.odt,.jpg,.jpeg,.png,.gif,.tif,.tiff,.msg,.eml,.txt,.csv,.xls,.xlsx';

    connectedCallback() {
        if (!this.recordId) {
            this.bannerMessage = MESSAGES.noCase;
        }
    }

    get hasFiles() {
        return this.files.length > 0;
    }

    get selectedFiles() {
        return this.files.map((file, index) => ({
            key: `${index}-${file.name}`,
            description: `${file.name}: ${formatSize(file.size)}: uploaded`
        }));
    }

    handleContactNameChange(event) {
        this.contactName = event.detail.value;
        this.clearFieldError(event.target);
    }

    handleEmailChange(event) {
        this.email = event.detail.value;
    }

    handleAddressChange(event) {
        this.address = event.detail.value;
    }

    handleObjectorTypeChange(event) {
        this.objectorType = event.detail.value;
        this.clearFieldError(event.target);
    }

    handleObjectorNameChange(event) {
        this.objectorName = event.detail.value;
    }

    handleObjectionSummaryChange(event) {
        this.objectionSummary = event.detail.value;
    }

    handleDateSubmittedChange(event) {
        this.dateSubmitted = event.detail.value;
        this.clearFieldError(event.target);
    }

    handleSourceChange(event) {
        this.source = event.detail.value;
        this.clearFieldError(event.target);
    }

    handleFilesChange(event) {
        this.files = Array.from(event.target.files || []);
        this.bannerMessage = undefined;
    }

    clearFieldError(input) {
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity('');
            input.reportValidity();
        }
    }

    setFieldError(selector, message) {
        const input = this.template.querySelector(`[data-id="${selector}"]`);
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity(message);
            input.reportValidity();
        }
    }

    // The design shows no required markers, so the checks run on Save instead
    validate() {
        const checks = [
            ['contact-name', (this.contactName || '').trim() === '', MESSAGES.nameMissing],
            ['objector-type', !this.objectorType, MESSAGES.objectorTypeMissing],
            ['date-submitted', !this.dateSubmitted, MESSAGES.dateMissing],
            ['source', !this.source, MESSAGES.sourceMissing]
        ];
        let valid = true;
        checks.forEach(([selector, isMissing, message]) => {
            this.setFieldError(selector, isMissing ? message : '');
            if (isMissing) {
                valid = false;
            }
        });
        return valid;
    }

    async handleSave() {
        if (this.isSaving) {
            return;
        }
        if (!this.recordId) {
            this.bannerMessage = MESSAGES.noCase;
            return;
        }
        if (!this.validate()) {
            this.bannerMessage = MESSAGES.completeEveryField;
            return;
        }
        const totalBytes = this.files.reduce((sum, file) => sum + file.size, 0);
        if (totalBytes > MAX_TOTAL_BYTES) {
            this.bannerMessage = FILES_TOO_LARGE;
            return;
        }

        this.isSaving = true;
        this.bannerMessage = undefined;
        try {
            const uploaded = [];
            for (const file of this.files) {
                // eslint-disable-next-line no-await-in-loop
                const base64 = await readAsBase64(file);
                uploaded.push({ name: file.name, base64 });
            }

            const objectionId = await createObjection({
                caseId: this.recordId,
                input: {
                    contactName: this.contactName.trim(),
                    email: this.email,
                    address: this.address,
                    objectorType: this.objectorType,
                    objectorName: this.objectorName,
                    objectionSummary: this.objectionSummary,
                    dateSubmitted: this.dateSubmitted,
                    source: this.source
                },
                files: uploaded
            });

            this.dispatchEvent(new ShowToastEvent({ title: MESSAGES.success, variant: 'success' }));
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            this.close(objectionId);
        } catch (error) {
            this.bannerMessage = error instanceof DOMException ? MESSAGES.unreadableFile : reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    handleCancel() {
        this.close(null);
    }

    close(objectionId) {
        this.dispatchEvent(new CustomEvent('close', { detail: { objectionId } }));
    }
}
