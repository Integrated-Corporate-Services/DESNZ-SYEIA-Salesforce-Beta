import { LightningElement, api, wire } from 'lwc';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { publish, MessageContext } from 'lightning/messageService';
import ADDITIONAL_PAYMENT_CHANNEL from '@salesforce/messageChannel/Additional_Payment_Request__c';
import getRequestContext from '@salesforce/apex/AdditionalPaymentController.getRequestContext';
import submitRequest from '@salesforce/apex/AdditionalPaymentController.submitRequest';

const STEP_FORM = 'form';
const STEP_REVIEW = 'review';
const STEP_UNAVAILABLE = 'unavailable';
const STEP_NOT_AUTHORISED = 'notAuthorised';

export const DESCRIPTION_MAX_LENGTH = 255;
export const MESSAGES = {
    requestTitle: 'Request additional payment',
    reviewTitle: 'Review additional payment request',
    unavailableTitle: 'Additional payment request unavailable',
    notAuthorised: 'You do not have permission to request additional payments.',
    completeEveryField: 'You must complete every field before you can continue.',
    amountMissing: 'Enter the amount payable',
    amountNotPositive: 'Enter an amount greater than 0',
    amountTooManyDecimals: 'Enter an amount with no more than 2 decimal places',
    descriptionMissing: 'Enter the invoice description',
    noApplicantEmail: 'There is no applicant contact email on this Case.',
    success: 'Additional payment request sent to the applicant'
};

const amountFormatter = new Intl.NumberFormat('en-GB', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2
});

function generateSubmissionKey() {
    const cryptoApi = typeof window !== 'undefined' ? window.crypto : undefined;
    if (cryptoApi && typeof cryptoApi.randomUUID === 'function') {
        return cryptoApi.randomUUID();
    }
    const bytes = new Uint8Array(16);
    if (cryptoApi && typeof cryptoApi.getRandomValues === 'function') {
        cryptoApi.getRandomValues(bytes);
    } else {
        for (let i = 0; i < bytes.length; i++) {
            bytes[i] = Math.floor(Math.random() * 256);
        }
    }
    return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

function reduceError(error) {
    if (!error) {
        return 'Something went wrong. Try again.';
    }
    if (Array.isArray(error.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error.body?.message || error.message || 'Something went wrong. Try again.';
}

export default class RequestAdditionalPayment extends LightningElement {
    _recordId;
    step = STEP_FORM;
    isLoading = true;
    isSubmitting = false;
    caseStatus;
    applicantEmail;
    amount = '';
    description = '';
    bannerMessage;
    submissionKey = generateSubmissionKey();
    descriptionMaxLength = DESCRIPTION_MAX_LENGTH;

    @wire(MessageContext)
    messageContext;

    // Quick actions can set recordId after connectedCallback, so load from the setter
    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        const changed = value && value !== this._recordId;
        this._recordId = value;
        if (changed) {
            this.loadContext();
        }
    }

    async loadContext() {
        this.isLoading = true;
        this.bannerMessage = undefined;
        try {
            const context = await getRequestContext({ caseId: this._recordId });
            this.caseStatus = context.caseStatus;
            this.applicantEmail = context.applicantEmail;
            if (context.isAuthorised === false) {
                this.step = STEP_NOT_AUTHORISED;
                return;
            }
            this.step = context.isAvailable ? STEP_FORM : STEP_UNAVAILABLE;
            if (context.isAvailable && !context.applicantEmail) {
                this.bannerMessage = MESSAGES.noApplicantEmail;
            }
        } catch (error) {
            this.bannerMessage = reduceError(error);
        } finally {
            this.isLoading = false;
        }
    }

    get header() {
        if (this.step === STEP_UNAVAILABLE || this.step === STEP_NOT_AUTHORISED) {
            return MESSAGES.unavailableTitle;
        }
        return this.step === STEP_REVIEW ? MESSAGES.reviewTitle : MESSAGES.requestTitle;
    }

    get isFormStep() {
        return !this.isLoading && this.step === STEP_FORM;
    }

    get isReviewStep() {
        return !this.isLoading && this.step === STEP_REVIEW;
    }

    get isUnavailable() {
        return !this.isLoading && this.step === STEP_UNAVAILABLE;
    }

    get isNotAuthorised() {
        return !this.isLoading && this.step === STEP_NOT_AUTHORISED;
    }

    get notAuthorisedMessage() {
        return MESSAGES.notAuthorised;
    }

    get showCloseOnly() {
        return this.isUnavailable || this.isNotAuthorised;
    }

    get showBanner() {
        return !this.isLoading && !this.showCloseOnly && !!this.bannerMessage;
    }

    get charactersLeftText() {
        const left = DESCRIPTION_MAX_LENGTH - (this.description || '').length;
        return `${left} ${left === 1 ? 'character' : 'characters'} left.`;
    }

    get formattedAmount() {
        const value = Number(this.amount);
        return Number.isFinite(value) ? amountFormatter.format(value) : this.amount;
    }

    get isContinueDisabled() {
        return this.isLoading || !this.applicantEmail;
    }

    get isActionDisabled() {
        return this.isSubmitting;
    }

    handleAmountChange(event) {
        this.amount = event.detail.value;
        this.resetSubmissionKey();
        this.clearFieldError(event.target);
    }

    handleDescriptionChange(event) {
        this.description = event.detail.value || '';
        this.resetSubmissionKey();
        this.clearFieldError(event.target);
    }

    // A new key per distinct request content; retries of the same content reuse the key so AWS can de-duplicate
    resetSubmissionKey() {
        this.submissionKey = generateSubmissionKey();
    }

    clearFieldError(input) {
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity('');
            input.reportValidity();
        }
    }

    handleContinue() {
        const amountInput = this.template.querySelector('[data-id="amount"]');
        const descriptionInput = this.template.querySelector('[data-id="description"]');

        const amountText = (this.amount ?? '').toString().trim();
        const amountMissing = amountText === '';
        const descriptionMissing = (this.description || '').trim() === '';

        let amountError = '';
        if (amountMissing) {
            amountError = MESSAGES.amountMissing;
        } else if (!(Number(amountText) > 0)) {
            amountError = MESSAGES.amountNotPositive;
        } else if (!/^\d+(\.\d{1,2})?$/.test(amountText)) {
            amountError = MESSAGES.amountTooManyDecimals;
        }
        amountInput.setCustomValidity(amountError);
        descriptionInput.setCustomValidity(descriptionMissing ? MESSAGES.descriptionMissing : '');
        amountInput.reportValidity();
        descriptionInput.reportValidity();

        if (amountMissing || descriptionMissing) {
            this.bannerMessage = MESSAGES.completeEveryField;
            return;
        }
        this.bannerMessage = undefined;
        if (amountError) {
            return;
        }
        this.step = STEP_REVIEW;
    }

    handleBack() {
        this.bannerMessage = undefined;
        this.step = STEP_FORM;
    }

    async handleSend() {
        if (this.isSubmitting) {
            return;
        }
        this.isSubmitting = true;
        this.bannerMessage = undefined;
        try {
            await submitRequest({
                caseId: this._recordId,
                amount: Number(this.amount),
                description: this.description.trim(),
                submissionKey: this.submissionKey
            });

            this.dispatchEvent(
                new ShowToastEvent({
                    title: MESSAGES.success,
                    variant: 'success'
                })
            );
            publish(this.messageContext, ADDITIONAL_PAYMENT_CHANNEL, {
                caseId: this._recordId
            });
            notifyRecordUpdateAvailable([{ recordId: this._recordId }]);
            this.closeAction();
        } catch (error) {
            this.bannerMessage = reduceError(error);
        } finally {
            this.isSubmitting = false;
        }
    }

    handleCancel() {
        this.closeAction();
    }

    closeAction() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}
