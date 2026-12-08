# CPO inbound payload scripts

Helpers for exercising the CPO (Compulsory Purchase Order) inbound form path
end to end in a sandbox. Added under SYEIA-2830.

## Files

| File | Purpose |
|---|---|
| `submit_cpo_payload.apex` | Inserts an `Inbound_Request__c` with a full CPO payload, exactly as the Applicant Portal would, then prints the Case and a count of every child record created. |
| `../../payloads/cpo/cpo-submission-sample.json` | The Applicant Portal CPO submission payload as received from AWS, kept as the mapping reference. Personal details have been replaced with synthetic values. |

## Running it

```
sf apex run -o <org-alias> -f scripts/apex/cpo/submit_cpo_payload.apex
```

`InboundRequestTrigger` picks the record up synchronously, so the Case and all
its children exist by the time the script's output is printed.

Before re-running, change `DESNZ_REF` and `APPLICATION_ID` at the top of the
script. `AWS_Application_Id__c` is how a submission is identified, so reusing
the same value makes the result ambiguous.

## What it creates

One `Case__c` on the `Compulsory_Purchase_Order` record type, plus:

- 1 `CPO_Order_Details__c`
- 1 `CPO_Record_Notices__c`
- 1 `CPO_Pre_Submission_Meeting__c`
- 2 `CPO_Inspection_Location__c` (each pointing at its own `Address__c`)
- 2 `CPO_Newspaper_Notice_Publication__c`
- 9 `CPO_Newspaper_Publication_Document__c` (only the 2 newspaper notices are linked to a publication)
- 2 `Party__c` (applicant organisation + contact) and their `Address__c`

## Things worth knowing about the payload

**The initial status depends on the pre-submission meeting.** With
`preSubmissionMeeting.answer` of `request-meeting` or `had-meeting` the Case
starts at `Pre-application`; anything else starts at `Application Received`.
`Answer__c` is a restricted picklist, so the kebab-case values are translated in
`InboundForm_CPOHandler`.

That status only survives because `Case_Before_Save` exempts CPO from its
forced `Application Received` assignment, via the `form_NewCaseInitialStatus`
formula. `Case_Type__c` must therefore be set before insert — the flow also uses
it to resolve `RecordTypeId`.

**`newspaperPublications[].documents` is a single object, not an array**, unlike
the other four document nodes (`siteNotice.documents`,
`statementOfService.documents`, `orderDocuments`, `executiveSummary.documents`).
The handler accepts either shape. This asymmetry has been raised with the AWS
team and is not yet confirmed as intentional.

**`fileSizeBytes` arrives as a string** (`"677126"`) while sibling numeric
fields such as `publicationNumber` and `displayOrder` arrive as JSON numbers.

**Nothing is sent back to AWS.** `Application_Status_Mapping__mdt` has no rows
for `Compulsory_Purchase_Order`, so `Application_StatusUpdateQueueable` skips
CPO status changes. Adding those rows is what will switch outbound sync on.
