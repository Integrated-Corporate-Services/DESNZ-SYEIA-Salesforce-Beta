import { createElement } from '@lwc/engine-dom';
import RequestAdditionalPayment, { MESSAGES } from 'c/requestAdditionalPayment';
import getRequestContext from '@salesforce/apex/AdditionalPaymentController.getRequestContext';
import submitRequest from '@salesforce/apex/AdditionalPaymentController.submitRequest';
import { publish } from 'lightning/messageService';

const CLOSE_EVENT_NAME = 'lightning__actionsclosescreen';
const TOAST_EVENT_NAME = 'lightning__showtoast';

jest.mock(
    'lightning/actions',
    () => ({
        CloseActionScreenEvent: class extends globalThis.CustomEvent {
            constructor() {
                super('lightning__actionsclosescreen');
            }
        }
    }),
    { virtual: true }
);

jest.mock('@salesforce/apex/AdditionalPaymentController.getRequestContext', () => ({ default: jest.fn() }), {
    virtual: true
});
jest.mock('@salesforce/apex/AdditionalPaymentController.submitRequest', () => ({ default: jest.fn() }), {
    virtual: true
});
jest.mock(
    '@salesforce/messageChannel/Additional_Payment_Request__c',
    () => ({ default: 'Additional_Payment_Request__c' }),
    { virtual: true }
);

const CASE_ID = 'a0lUE00000EGkTSYA1';
const ELIGIBLE = {
    isAvailable: true,
    caseStatus: 'In-Progress',
    applicantEmail: 'alex.smith@applicant.co.uk'
};

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0));

async function renderAction(context = ELIGIBLE) {
    getRequestContext.mockResolvedValue(context);
    const element = createElement('c-request-additional-payment', {
        is: RequestAdditionalPayment
    });
    element.recordId = CASE_ID;
    document.body.appendChild(element);
    await flushPromises();
    return element;
}

const query = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);
const panelHeader = (element) => element.shadowRoot.querySelector('lightning-quick-action-panel').header;

async function typeValue(element, id, value) {
    const input = query(element, id);
    input.value = value;
    input.dispatchEvent(new CustomEvent('change', { detail: { value } }));
    await flushPromises();
}

async function click(element, id) {
    query(element, id).click();
    await flushPromises();
}

describe('c-request-additional-payment', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows the request form with the applicant email pre-filled', async () => {
        const element = await renderAction();

        expect(getRequestContext).toHaveBeenCalledWith({ caseId: CASE_ID });
        expect(panelHeader(element)).toBe(MESSAGES.requestTitle);
        expect(query(element, 'email').value).toBe(ELIGIBLE.applicantEmail);
        expect(query(element, 'email').disabled).toBe(true);
        expect(query(element, 'counter').textContent.trim()).toBe('255 characters left.');
    });

    it('updates the character counter as the description is typed', async () => {
        const element = await renderAction();

        await typeValue(element, 'description', 'PINS hearing');

        expect(query(element, 'counter').textContent.trim()).toBe('243 characters left.');
    });

    it('shows the banner and field errors when mandatory fields are missing', async () => {
        const element = await renderAction();
        const amountSpy = jest.spyOn(query(element, 'amount'), 'setCustomValidity');
        const descriptionSpy = jest.spyOn(query(element, 'description'), 'setCustomValidity');

        await click(element, 'continue');

        expect(query(element, 'banner').textContent).toBe(MESSAGES.completeEveryField);
        expect(amountSpy).toHaveBeenCalledWith(MESSAGES.amountMissing);
        expect(descriptionSpy).toHaveBeenCalledWith(MESSAGES.descriptionMissing);
        expect(panelHeader(element)).toBe(MESSAGES.requestTitle);
    });

    it('rejects a zero amount or more than 2 decimal places without the banner', async () => {
        const element = await renderAction();
        const amountSpy = jest.spyOn(query(element, 'amount'), 'setCustomValidity');
        await typeValue(element, 'description', 'Fee');

        await typeValue(element, 'amount', '0');
        await click(element, 'continue');
        expect(amountSpy).toHaveBeenLastCalledWith(MESSAGES.amountNotPositive);

        await typeValue(element, 'amount', '10.555');
        await click(element, 'continue');
        expect(amountSpy).toHaveBeenLastCalledWith(MESSAGES.amountTooManyDecimals);

        expect(query(element, 'banner')).toBeNull();
        expect(panelHeader(element)).toBe(MESSAGES.requestTitle);
    });

    it('moves to the review screen when all fields are complete', async () => {
        const element = await renderAction();
        await typeValue(element, 'amount', '1250');
        await typeValue(element, 'description', 'PINS hearing fee');

        await click(element, 'continue');

        expect(panelHeader(element)).toBe(MESSAGES.reviewTitle);
        expect(query(element, 'review-amount').value).toBe('1,250.00');
        expect(query(element, 'review-description').value).toBe('PINS hearing fee');
        expect(query(element, 'send')).not.toBeNull();
    });

    it('sends the request, shows the success toast, notifies the tab and closes', async () => {
        submitRequest.mockResolvedValue({
            paymentId: 'a0xUE000000001',
            alreadySubmitted: false
        });
        const element = await renderAction();
        const toastHandler = jest.fn();
        const closeHandler = jest.fn();
        element.addEventListener(TOAST_EVENT_NAME, toastHandler);
        element.addEventListener(CLOSE_EVENT_NAME, closeHandler);
        await typeValue(element, 'amount', '1250');
        await typeValue(element, 'description', ' PINS hearing fee ');
        await click(element, 'continue');

        await click(element, 'send');

        expect(submitRequest).toHaveBeenCalledTimes(1);
        const params = submitRequest.mock.calls[0][0];
        expect(params).toMatchObject({
            caseId: CASE_ID,
            amount: 1250,
            description: 'PINS hearing fee'
        });
        expect(params.submissionKey).toEqual(expect.any(String));
        expect(toastHandler.mock.calls[0][0].detail).toMatchObject({
            title: MESSAGES.success,
            variant: 'success'
        });
        expect(publish).toHaveBeenCalledWith(undefined, 'Additional_Payment_Request__c', { caseId: CASE_ID });
        expect(closeHandler).toHaveBeenCalled();
    });

    it('keeps the modal open with an error and reuses the same key when sending fails', async () => {
        submitRequest.mockRejectedValue({
            body: {
                message: 'The additional payment request could not be sent. Try again later.'
            }
        });
        const element = await renderAction();
        const closeHandler = jest.fn();
        element.addEventListener(CLOSE_EVENT_NAME, closeHandler);
        await typeValue(element, 'amount', '50');
        await typeValue(element, 'description', 'Fee');
        await click(element, 'continue');

        await click(element, 'send');
        await click(element, 'send');

        expect(query(element, 'banner').textContent).toContain('could not be sent');
        expect(panelHeader(element)).toBe(MESSAGES.reviewTitle);
        expect(closeHandler).not.toHaveBeenCalled();
        expect(submitRequest.mock.calls[0][0].submissionKey).toBe(submitRequest.mock.calls[1][0].submissionKey);
    });

    it('uses a new key when the request is changed after going back', async () => {
        submitRequest.mockRejectedValue({ body: { message: 'failed' } });
        const element = await renderAction();
        await typeValue(element, 'amount', '50');
        await typeValue(element, 'description', 'Fee');
        await click(element, 'continue');
        await click(element, 'send');

        await click(element, 'back');
        await typeValue(element, 'amount', '60');
        await click(element, 'continue');
        await click(element, 'send');

        expect(submitRequest.mock.calls[0][0].submissionKey).not.toBe(submitRequest.mock.calls[1][0].submissionKey);
    });

    it('shows the unavailable modal for blocked case statuses without the form', async () => {
        const element = await renderAction({
            isAvailable: false,
            caseStatus: 'Withdrawn',
            applicantEmail: 'a@b.com'
        });

        expect(panelHeader(element)).toBe(MESSAGES.unavailableTitle);
        expect(query(element, 'unavailable-message').textContent).toContain('Withdrawn');
        expect(query(element, 'amount')).toBeNull();
        expect(query(element, 'continue')).toBeNull();
        expect(query(element, 'close')).not.toBeNull();
    });

    it('shows a permission message without the form for users who cannot request payments', async () => {
        const element = await renderAction({ isAuthorised: false, isAvailable: false });

        expect(panelHeader(element)).toBe(MESSAGES.unavailableTitle);
        expect(query(element, 'not-authorised-message').textContent).toBe(MESSAGES.notAuthorised);
        expect(query(element, 'banner')).toBeNull();
        expect(query(element, 'amount')).toBeNull();
        expect(query(element, 'continue')).toBeNull();
        expect(query(element, 'close')).not.toBeNull();
        expect(submitRequest).not.toHaveBeenCalled();
    });

    it('blocks continuing when the case has no applicant contact email', async () => {
        const element = await renderAction({
            isAvailable: true,
            caseStatus: 'In-Progress',
            applicantEmail: null
        });

        expect(query(element, 'banner').textContent).toBe(MESSAGES.noApplicantEmail);
        expect(query(element, 'continue').disabled).toBe(true);
    });
});
