import { createElement } from '@lwc/engine-dom';
import AdditionalPaymentRequests, { REASON_REQUIRED_MESSAGE } from 'c/additionalPaymentRequests';
import getAdditionalPayments from '@salesforce/apex/AdditionalPaymentController.getAdditionalPayments';
import withdrawRequest from '@salesforce/apex/AdditionalPaymentController.withdrawRequest';
import getDocumentDownloadUrl from '@salesforce/apex/AdditionalPaymentController.getDocumentDownloadUrl';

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
jest.mock('@salesforce/apex/AdditionalPaymentController.withdrawRequest', () => ({ default: jest.fn() }), {
    virtual: true
});
jest.mock('@salesforce/apex/AdditionalPaymentController.getDocumentDownloadUrl', () => ({ default: jest.fn() }), {
    virtual: true
});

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

    describe('withdrawing a request', () => {
        const WITHDRAWABLE = { ...REQUESTS[0], canWithdraw: true, isWithdrawn: false };
        const WITHDRAWN = {
            ...REQUESTS[1],
            status: 'Request withdrawn',
            canWithdraw: false,
            isWithdrawn: true,
            withdrawalReason: 'Amount raised in error'
        };
        const PROCESSING = {
            id: 'a0x000000000003',
            requestNumber: 3,
            applicantEmail: 'alex.smith@applicant.co.uk',
            amount: 30,
            description: 'Third',
            requestedDate: '2026-09-10',
            status: 'Processing additional payment',
            canWithdraw: false,
            isWithdrawn: false
        };

        const withdrawButton = (section) => section.querySelector('lightning-button[data-action="withdraw"]');
        const modal = (element) => element.shadowRoot.querySelector('[data-id="withdraw-modal"]');
        const byId = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

        async function openModal() {
            const element = render();
            getAdditionalPayments.emit([WITHDRAWABLE]);
            await flushPromises();
            withdrawButton(element.shadowRoot.querySelector('section')).click();
            await flushPromises();
            return element;
        }

        async function typeReason(element, value) {
            const textarea = byId(element, 'withdraw-reason');
            textarea.value = value;
            textarea.dispatchEvent(new CustomEvent('change', { detail: { value } }));
            await flushPromises();
        }

        it('shows the button only on requests that can be withdrawn and the reason only once withdrawn', async () => {
            const element = render();
            getAdditionalPayments.emit([WITHDRAWABLE, WITHDRAWN, PROCESSING]);
            await flushPromises();

            const sections = element.shadowRoot.querySelectorAll('section');
            expect(withdrawButton(sections[0]).label).toBe('Withdraw the additional payment');
            expect(withdrawButton(sections[1])).toBeNull();
            expect(withdrawButton(sections[2])).toBeNull();

            expect(sections[0].querySelector('[data-field="withdrawal-reason"]')).toBeNull();
            expect(sections[2].querySelector('[data-field="withdrawal-reason"]')).toBeNull();
            expect(sections[1].querySelector('[data-field="withdrawal-reason"] lightning-formatted-text').value).toBe(
                'Amount raised in error'
            );
            expect(sections[1].querySelector('[data-field="status"]').textContent).toBe('Request withdrawn');
        });

        it('opens the Withdraw modal with the request email, reason, information and actions', async () => {
            const element = await openModal();

            expect(modal(element)).not.toBeNull();
            expect(element.shadowRoot.querySelector('#withdraw-heading, h1').textContent).toBe('Withdraw');
            const email = byId(element, 'withdraw-email');
            expect(email.value).toBe('alex.smith@applicant.co.uk');
            expect(email.disabled).toBe(true);
            const reason = byId(element, 'withdraw-reason');
            expect(reason.label).toBe('Reason for withdrawing');
            expect(reason.required).toBe(true);
            expect(reason.maxLength).toBeUndefined();
            expect(element.shadowRoot.querySelector('.withdraw-info').textContent).toContain(
                'withdrawal notification by email'
            );
            expect(byId(element, 'withdraw-cancel').label).toBe('Cancel');
            expect(byId(element, 'withdraw-confirm').label).toBe('Withdraw payment request');
        });

        it('cancel closes the modal without withdrawing', async () => {
            const element = await openModal();
            await typeReason(element, 'Not needed');

            byId(element, 'withdraw-cancel').click();
            await flushPromises();

            expect(modal(element)).toBeNull();
            expect(withdrawRequest).not.toHaveBeenCalled();
        });

        it('requires a reason before withdrawing', async () => {
            const element = await openModal();
            await typeReason(element, '   ');
            const spy = jest.spyOn(byId(element, 'withdraw-reason'), 'setCustomValidity');

            byId(element, 'withdraw-confirm').click();
            await flushPromises();

            expect(spy).toHaveBeenCalledWith(REASON_REQUIRED_MESSAGE);
            expect(REASON_REQUIRED_MESSAGE).toBe('Enter a reason for withdrawing this request');
            expect(withdrawRequest).not.toHaveBeenCalled();
            expect(modal(element)).not.toBeNull();
        });

        it('withdraws only the selected request, closes the modal and refreshes', async () => {
            withdrawRequest.mockResolvedValue();
            const element = await openModal();
            await typeReason(element, '  Amount raised in error  ');

            byId(element, 'withdraw-confirm').click();
            await flushPromises();

            expect(withdrawRequest).toHaveBeenCalledWith({
                caseId: CASE_ID,
                paymentId: WITHDRAWABLE.id,
                reason: 'Amount raised in error'
            });
            expect(modal(element)).toBeNull();
            expect(refreshApex).toHaveBeenCalledTimes(1);
        });

        it('keeps the modal open with the error when the withdrawal fails', async () => {
            withdrawRequest.mockRejectedValue({
                body: { message: 'This additional payment request can no longer be withdrawn.' }
            });
            const element = await openModal();
            await typeReason(element, 'Amount raised in error');

            byId(element, 'withdraw-confirm').click();
            await flushPromises();

            expect(modal(element)).not.toBeNull();
            expect(byId(element, 'withdraw-error').textContent).toContain('can no longer be withdrawn');
            expect(refreshApex).toHaveBeenCalled();
        });
    });

    describe('payment details from AWS', () => {
        const BASE = {
            id: 'a0x000000000009',
            requestNumber: 1,
            applicantEmail: 'alex.smith@applicant.co.uk',
            amount: 1250,
            description: 'PINS hearing fee',
            requestedDate: '2026-09-08',
            canWithdraw: false,
            isWithdrawn: false,
            hasPaymentResponse: true,
            invoiceReference: 'INV02/NWL00004',
            invoiceDocumentId: 'inv-doc-1'
        };
        const BACS_PROCESSING = {
            ...BASE,
            status: 'Processing additional payment',
            isBacs: true,
            isPaid: false,
            paymentMethod: 'BACS',
            transactionNumber: 'trx-1234',
            proofOfPayment: [{ title: 'doc1.pdf', fileId: 'file-1' }]
        };
        const BACS_PAID = {
            ...BACS_PROCESSING,
            status: 'Paid',
            isPaid: true,
            amountReceived: 1250,
            dateReceived: '2026-09-12'
        };
        const CARD_PAID = {
            ...BASE,
            status: 'Paid',
            isBacs: false,
            isPaid: true,
            paymentMethod: 'Card',
            amountReceived: 1250,
            dateReceived: '2026-09-12'
        };

        const field = (section, name) => section.querySelector(`[data-field="${name}"]`);

        async function renderWith(request) {
            const element = render();
            getAdditionalPayments.emit([request]);
            await flushPromises();
            return element.shadowRoot.querySelector('section');
        }

        it('shows no payment details before AWS responds', async () => {
            const section = await renderWith({ ...REQUESTS[0], hasPaymentResponse: false });

            expect(field(section, 'payment-method')).toBeNull();
            expect(field(section, 'invoice-reference')).toBeNull();
        });

        it('shows BACS processing details without received amount or date', async () => {
            const section = await renderWith(BACS_PROCESSING);

            expect(field(section, 'status').textContent.trim()).toBe('Processing additional payment');
            expect(field(section, 'payment-method').textContent.trim()).toBe('BACS');
            expect(field(section, 'transaction-number').textContent.trim()).toBe('trx-1234');
            expect(field(section, 'proof-of-payment').querySelector('a').textContent).toBe('doc1.pdf');
            expect(field(section, 'invoice-reference').querySelector('a').textContent).toBe('INV02/NWL00004');
            expect(field(section, 'amount-received')).toBeNull();
            expect(field(section, 'date-received')).toBeNull();
        });

        it('shows "-" when BACS details were not provided', async () => {
            const section = await renderWith({
                ...BACS_PROCESSING,
                transactionNumber: null,
                proofOfPayment: [],
                invoiceReference: null,
                invoiceDocumentId: null
            });

            expect(field(section, 'transaction-number').textContent.trim()).toBe('-');
            expect(field(section, 'proof-of-payment').textContent.trim()).toBe('-');
            expect(field(section, 'invoice-reference').textContent.trim()).toBe('-');
        });

        it('shows amount and date received once a BACS payment is Paid', async () => {
            const section = await renderWith(BACS_PAID);

            expect(field(section, 'status').textContent.trim()).toBe('Paid');
            expect(field(section, 'amount-received').querySelector('lightning-formatted-number').value).toBe(1250);
            expect(field(section, 'date-received').querySelector('lightning-formatted-date-time').value).toBe(
                '2026-09-12'
            );
        });

        it('shows card payments with method and date received only', async () => {
            const section = await renderWith(CARD_PAID);

            expect(field(section, 'payment-method').textContent.trim()).toBe('Card');
            expect(field(section, 'date-received')).not.toBeNull();
            expect(field(section, 'proof-of-payment')).toBeNull();
            expect(field(section, 'transaction-number')).toBeNull();
            expect(field(section, 'amount-received')).toBeNull();
        });

        it('downloads a proof of payment file for the selected request', async () => {
            getDocumentDownloadUrl.mockResolvedValue('https://example.com/presigned');
            const section = await renderWith(BACS_PROCESSING);
            const clickSpy = jest.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {});
            try {
                field(section, 'proof-of-payment').querySelector('a').dispatchEvent(new CustomEvent('click'));
                await flushPromises();

                expect(getDocumentDownloadUrl).toHaveBeenCalledWith({
                    caseId: CASE_ID,
                    paymentId: BACS_PROCESSING.id,
                    documentId: 'file-1'
                });
                expect(clickSpy).toHaveBeenCalled();
            } finally {
                clickSpy.mockRestore();
            }
        });

        it('shows an error toast when the download fails', async () => {
            getDocumentDownloadUrl.mockRejectedValue({ body: { message: 'The document could not be found.' } });
            const section = await renderWith(BACS_PROCESSING);
            const element = document.body.querySelector('c-additional-payment-requests');
            const toastHandler = jest.fn();
            element.addEventListener('lightning__showtoast', toastHandler);

            field(section, 'invoice-reference').querySelector('a').dispatchEvent(new CustomEvent('click'));
            await flushPromises();

            expect(getDocumentDownloadUrl).toHaveBeenCalledWith({
                caseId: CASE_ID,
                paymentId: BACS_PROCESSING.id,
                documentId: 'inv-doc-1'
            });
            expect(toastHandler).toHaveBeenCalled();
            expect(toastHandler.mock.calls[0][0].detail.message).toBe('The document could not be found.');
        });
    });
});
