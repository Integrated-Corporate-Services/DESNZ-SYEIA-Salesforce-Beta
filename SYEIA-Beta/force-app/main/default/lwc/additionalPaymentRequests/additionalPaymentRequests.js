import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { subscribe, unsubscribe, MessageContext } from 'lightning/messageService';
import ADDITIONAL_PAYMENT_CHANNEL from '@salesforce/messageChannel/Additional_Payment_Request__c';
import getAdditionalPayments from '@salesforce/apex/AdditionalPaymentController.getAdditionalPayments';

export default class AdditionalPaymentRequests extends LightningElement {
    @api recordId;

    requests = [];
    error;
    collapsedIds = new Set();
    wiredResult;
    subscription;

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
            return {
                ...request,
                title: `Additional payment request #${request.requestNumber}`,
                isOpen,
                sectionClass: isOpen ? 'slds-section slds-is-open' : 'slds-section',
                iconName: isOpen ? 'utility:chevrondown' : 'utility:chevronright',
                contentId: `additional-payment-${request.id}`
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
}
