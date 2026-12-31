import { LightningElement, api } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import recordWithdrawal from '@salesforce/apex/ObjectionController.recordWithdrawal';

export const WITHDRAW_OPTIONS = [
    { label: 'Yes', value: 'Yes' },
    { label: 'No', value: 'No' }
];

// Withdrawals recorded by hand arrive by letter or email; Letter is the default (SYEIA-2971)
export const SOURCES = [
    { label: 'Letter', value: 'Letter' },
    { label: 'Email', value: 'Email' }
];

export const MESSAGES = {
    completeEveryField: 'You must complete every required field before you can save.',
    withdrawMissing: 'Select whether the objection is being withdrawn',
    dateMissing: 'Enter the date the withdrawal was submitted',
    dateInFuture: 'The date submitted cannot be in the future',
    sourceMissing: 'Select how the withdrawal reached us',
    success: 'Withdrawal recorded'
};

function reduceError(error) {
    if (!error) {
        return 'Something went wrong. Try again.';
    }
    if (Array.isArray(error.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error.body?.message || error.message || 'Something went wrong. Try again.';
}

// Today as yyyy-mm-dd in the user's own timezone, for the date picker's limit
export function todayIso(now = new Date()) {
    const pad = (n) => String(n).padStart(2, '0');
    return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

/**
 * The Record withdrawal modal on an objection (SYEIA-2971). Answering Yes and
 * saving marks the objection Withdrawn and records the withdrawal; No changes
 * nothing. Cancel or the close button saves nothing.
 */
export default class RecordObjectionWithdrawal extends LightningElement {
    @api recordId;

    withdraw = 'Yes';
    reason = '';
    dateSubmitted = '';
    source = 'Letter';

    isSaving = false;
    bannerMessage;

    withdrawOptions = WITHDRAW_OPTIONS;
    sourceOptions = SOURCES;
    today = todayIso();
    futureDateMessage = MESSAGES.dateInFuture;

    get isWithdrawing() {
        return this.withdraw === 'Yes';
    }

    handleWithdrawChange(event) {
        this.withdraw = event.detail.value;
        this.clearFieldError(event.target);
        // A No needs no date or source, so drop any complaint about them
        if (!this.isWithdrawing) {
            ['date-submitted', 'source'].forEach((selector) =>
                this.clearFieldError(this.template.querySelector(`[data-id="${selector}"]`))
            );
        }
    }

    handleReasonChange(event) {
        this.reason = event.detail.value;
    }

    handleDateChange(event) {
        this.dateSubmitted = event.detail.value;
        this.clearFieldError(event.target);
    }

    handleSourceChange(event) {
        this.source = event.detail.value;
        this.clearFieldError(event.target);
    }

    clearFieldError(input) {
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity('');
            input.reportValidity();
        }
    }

    // Everything is mandatory except the reason, and the date and source only
    // matter when the answer is Yes (SYEIA-2971 AC3)
    validate() {
        const checks = [['withdraw', this.withdraw, MESSAGES.withdrawMissing]];
        if (this.isWithdrawing) {
            checks.push(['date-submitted', this.dateSubmitted, MESSAGES.dateMissing]);
            checks.push(['source', this.source, MESSAGES.sourceMissing]);
        }
        let valid = true;
        checks.forEach(([selector, value, message]) => {
            const input = this.template.querySelector(`[data-id="${selector}"]`);
            if (!input) {
                return;
            }
            input.setCustomValidity((value || '').trim() === '' ? message : '');
            // reportValidity also enforces the date picker's no-future-dates limit
            if (!input.reportValidity()) {
                valid = false;
            }
        });
        return valid;
    }

    async handleSave() {
        if (this.isSaving) {
            return;
        }
        if (!this.validate()) {
            this.bannerMessage = MESSAGES.completeEveryField;
            return;
        }
        this.isSaving = true;
        this.bannerMessage = undefined;
        try {
            const saved = await recordWithdrawal({
                objectionId: this.recordId,
                input: {
                    withdraw: this.withdraw,
                    reason: (this.reason || '').trim(),
                    dateSubmitted: this.dateSubmitted,
                    source: this.source
                }
            });
            if (saved) {
                this.dispatchEvent(new ShowToastEvent({ title: MESSAGES.success, variant: 'success' }));
                notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            }
            this.closeAction();
        } catch (error) {
            this.bannerMessage = reduceError(error);
        } finally {
            this.isSaving = false;
        }
    }

    handleCancel() {
        this.closeAction();
    }

    closeAction() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}
