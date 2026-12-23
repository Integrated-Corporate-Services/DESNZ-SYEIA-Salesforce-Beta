import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { subscribe, unsubscribe, MessageContext } from 'lightning/messageService';
import ADDITIONAL_PAYMENT_CHANNEL from '@salesforce/messageChannel/Additional_Payment_Request__c';
import getAdditionalPayments from '@salesforce/apex/AdditionalPaymentController.getAdditionalPayments';
import withdrawRequest from '@salesforce/apex/AdditionalPaymentController.withdrawRequest';
import getDocumentDownloadUrl from '@salesforce/apex/AdditionalPaymentController.getDocumentDownloadUrl';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export const REASON_REQUIRED_MESSAGE = 'Enter a reason for withdrawing this request';
export const EMPTY_VALUE = '-';

function reduceError(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error?.body?.message || error?.message || 'Something went wrong. Try again.';
}

export default class AdditionalPaymentRequests extends LightningElement {
    @api recordId;

    requests = [];
    error;
    collapsedIds = new Set();
    wiredResult;
    subscription;
    withdrawTarget;
    withdrawReason = '';
    withdrawError;
    isWithdrawing = false;
    reasonRequiredMessage = REASON_REQUIRED_MESSAGE;

    @wire(MessageContext)
    messageContext;

    @wire(getAdditionalPayments, { caseId: '$recordId' })
    wiredRequests(result) {
        this.wiredResult = result;
        if (result.data) {
            this.requests = result.data;
            this.error = undefined;
        } else if (result.error) {
            this.requests = [];
            this.error = 'Additional payment requests could not be loaded.';
        }
    }

    connectedCallback() {
        if (!this.subscription) {
            this.subscription = subscribe(this.messageContext, ADDITIONAL_PAYMENT_CHANNEL, (message) =>
                this.handleMessage(message)
            );
        }
    }

    disconnectedCallback() {
        unsubscribe(this.subscription);
        this.subscription = undefined;
    }

    handleMessage(message) {
        if (message && message.caseId === this.recordId && this.wiredResult) {
            refreshApex(this.wiredResult);
        }
    }

    get hasRequests() {
        return this.requests.length > 0;
    }

    get sections() {
        return this.requests.map((request) => {
            const isOpen = !this.collapsedIds.has(request.id);
            const proofOfPayment = request.proofOfPayment || [];
            return {
                ...request,
                title: `Additional payment request #${request.requestNumber}`,
                isOpen,
                sectionClass: isOpen ? 'slds-section slds-is-open' : 'slds-section',
                iconName: isOpen ? 'utility:chevrondown' : 'utility:chevronright',
                contentId: `additional-payment-${request.id}`,
                proofOfPayment,
                hasProofOfPayment: proofOfPayment.length > 0,
                hasAmountReceived: request.amountReceived !== undefined && request.amountReceived !== null,
                hasInvoiceLink: !!request.invoiceReference && !!request.invoiceDocumentId,
                paymentMethodDisplay: request.paymentMethod || EMPTY_VALUE,
                transactionNumberDisplay: request.transactionNumber || EMPTY_VALUE,
                invoiceReferenceDisplay: request.invoiceReference || EMPTY_VALUE
            };
        });
    }

    toggleSection(event) {
        const id = event.currentTarget.dataset.id;
        const collapsed = new Set(this.collapsedIds);
        if (collapsed.has(id)) {
            collapsed.delete(id);
        } else {
            collapsed.add(id);
        }
        this.collapsedIds = collapsed;
    }

    // Invoice and proof of payment files are held in AWS; fetch a short-lived download URL on click
    async downloadDocument(event) {
        event.preventDefault();
        const { paymentId, documentId } = event.currentTarget.dataset;
        try {
            const url = await getDocumentDownloadUrl({ caseId: this.recordId, paymentId, documentId });
            const link = document.createElement('a');
            link.href = url;
            link.target = '_blank';
            link.rel = 'noopener';
            link.click();
        } catch (error) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Download failed',
                    message: reduceError(error),
                    variant: 'error'
                })
            );
        }
    }

    openWithdraw(event) {
        const id = event.currentTarget.dataset.id;
        this.withdrawTarget = this.requests.find((request) => request.id === id);
        this.withdrawReason = '';
        this.withdrawError = undefined;
    }

    // Cancel and close leave the request unchanged and send nothing
    closeWithdraw() {
        if (this.isWithdrawing) {
            return;
        }
        this.withdrawTarget = undefined;
        this.withdrawReason = '';
        this.withdrawError = undefined;
    }

    handleReasonChange(event) {
        this.withdrawReason = event.detail.value || '';
        const input = event.target;
        if (input && typeof input.setCustomValidity === 'function') {
            input.setCustomValidity('');
            input.reportValidity();
        }
    }

    async confirmWithdraw() {
        if (this.isWithdrawing) {
            return;
        }
        const reasonInput = this.template.querySelector('[data-id="withdraw-reason"]');
        const reason = (this.withdrawReason || '').trim();
        if (!reason) {
            reasonInput.setCustomValidity(REASON_REQUIRED_MESSAGE);
            reasonInput.reportValidity();
            return;
        }
        reasonInput.setCustomValidity('');

        this.isWithdrawing = true;
        this.withdrawError = undefined;
        try {
            await withdrawRequest({
                caseId: this.recordId,
                paymentId: this.withdrawTarget.id,
                reason
            });
            this.isWithdrawing = false;
            this.closeWithdraw();
            if (this.wiredResult) {
                await refreshApex(this.wiredResult);
            }
        } catch (error) {
            this.withdrawError = reduceError(error);
            // The status may have changed since the page loaded (e.g. paid); refresh so the section is current
            if (this.wiredResult) {
                refreshApex(this.wiredResult);
            }
        } finally {
            this.isWithdrawing = false;
        }
    }
}
