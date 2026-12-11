import { createElement } from '@lwc/engine-dom';
import AdditionalPaymentRequests from 'c/additionalPaymentRequests';
import getAdditionalPayments from '@salesforce/apex/AdditionalPaymentController.getAdditionalPayments';
import { subscribe } from 'lightning/messageService';
import { refreshApex } from '@salesforce/apex';

jest.mock(
    '@salesforce/apex/AdditionalPaymentController.getAdditionalPayments',
    () => {
        const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
        return { default: createApexTestWireAdapter(jest.fn()) };
    },
    { virtual: true }
);
jest.mock(
    '@salesforce/messageChannel/Additional_Payment_Request__c',
    () => ({ default: 'Additional_Payment_Request__c' }),
    { virtual: true }
);
jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });

const CASE_ID = 'a0lUE00000EGkTSYA1';
const REQUESTS = [
    {
        id: 'a0x000000000001',
        requestNumber: 1,
        applicantEmail: 'alex.smith@applicant.co.uk',
        amount: 1250,
        description: 'PINS hearing fee',
        requestedDate: '2026-09-08',
        status: 'Additional payment requested'
    },
    {
        id: 'a0x000000000002',
        requestNumber: 2,
        applicantEmail: 'alex.smith@applicant.co.uk',
        amount: 20,
        description: 'Second',
        requestedDate: '2026-09-09',
        status: 'Additional payment requested'
    }
];

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

function render() {
    const element = createElement('c-additional-payment-requests', {
        is: AdditionalPaymentRequests
    });
    element.recordId = CASE_ID;
    document.body.appendChild(element);
    return element;
}

describe('c-additional-payment-requests', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('renders nothing when the case has no additional payment requests', async () => {
        const element = render();
        getAdditionalPayments.emit([]);
        await flushPromises();

        expect(element.shadowRoot.querySelectorAll('section')).toHaveLength(0);
    });

    it('renders an expanded, numbered section per request with the AC4 fields', async () => {
        const element = render();
        getAdditionalPayments.emit(REQUESTS);
        await flushPromises();

        const sections = element.shadowRoot.querySelectorAll('section');
        expect(sections).toHaveLength(2);
        expect(sections[0].querySelector('.slds-section__title').textContent).toContain(
            'Additional payment request #1'
        );
        expect(sections[1].querySelector('.slds-section__title').textContent).toContain(
            'Additional payment request #2'
        );
        expect(sections[0].classList).toContain('slds-is-open');
        expect(sections[0].querySelector('[data-field="email"]').textContent.trim()).toBe('alex.smith@applicant.co.uk');
        expect(sections[0].querySelector('[data-field="status"]').textContent).toBe('Additional payment requested');
        expect(sections[0].querySelector('[data-field="amount"] lightning-formatted-number').value).toBe(1250);
        expect(sections[0].querySelector('[data-field="requested"] lightning-formatted-date-time').value).toBe(
            '2026-09-08'
        );
        expect(sections[0].querySelector('[data-field="description"] lightning-formatted-text').value).toBe(
            'PINS hearing fee'
        );
    });

    it('collapses and expands a section independently', async () => {
        const element = render();
        getAdditionalPayments.emit(REQUESTS);
        await flushPromises();

        element.shadowRoot.querySelector(`button[data-id="${REQUESTS[0].id}"]`).click();
        await flushPromises();

        let sections = element.shadowRoot.querySelectorAll('section');
        expect(sections[0].classList).not.toContain('slds-is-open');
        expect(sections[0].querySelector('.slds-section__content')).toBeNull();
        expect(sections[1].classList).toContain('slds-is-open');

        element.shadowRoot.querySelector(`button[data-id="${REQUESTS[0].id}"]`).click();
        await flushPromises();

        sections = element.shadowRoot.querySelectorAll('section');
        expect(sections[0].classList).toContain('slds-is-open');
    });

    it('refreshes when a request is sent for this case only', async () => {
        render();
        getAdditionalPayments.emit(REQUESTS);
        await flushPromises();
        const handler = subscribe.mock.calls[0][2];

        handler({ caseId: 'a0lOTHERCASE000' });
        expect(refreshApex).not.toHaveBeenCalled();

        handler({ caseId: CASE_ID });
        expect(refreshApex).toHaveBeenCalledTimes(1);
    });
});
