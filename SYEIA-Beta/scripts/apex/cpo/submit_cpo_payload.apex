// ===========================================================================
// CPO DEMO SUBMISSION - target org: dev4
// Inserts an Inbound_Request__c exactly as the Applicant Portal would.
// InboundRequestTrigger -> InboundForm_Processor -> InboundForm_CPOConfig/Handler
// does the rest synchronously, so the Case and all children exist on return.
// ===========================================================================

String DESNZ_REF = 'CPO10042';
String APPLICATION_ID = 'd3m0cp0a-4f21-4b8e-9c77-0a1b2c3d4e5f';

String payload =
'{' +
  '"status": "SUBMITTED",' +
  '"desnzRef": "' + DESNZ_REF + '",' +
  '"formType": "CPO",' +
  '"metadata": {"source": "SYEIA", "schemaVersion": 1},' +
  '"sections": {' +
    '"orderDetails": {' +
      '"orderName": "The Northern Power Networks (Thornbury Substation) Compulsory Purchase Order 2026",' +
      '"purpose": "Acquisition of land and rights required for the construction of a new 132kV substation and permanent access track at Thornbury."},' +
    '"recordNotices": {' +
      '"orderMapsUrl": "https://maps.example.gov.uk/cpo/thornbury-substation",' +
      '"siteNotice": {' +
        '"mostRecentDisplayedOn": "2026-10-05",' +
        '"documents": [{"category": "CPO_SITE_NOTICES",' +
          '"filename": "Thornbury_Site_Notice_Oct2026.pdf",' +
          '"documentId": "a1000001-1111-4111-8111-111111111111",' +
          '"fileSizeBytes": "248310", "fileContentType": "application/pdf"}]},' +
      '"statementOfService": {' +
        '"lastPersonServedOn": "2026-10-12",' +
        '"documents": [{"category": "CPO_QUALIFYING_PERSON_NOTICES",' +
          '"filename": "Thornbury_Statement_of_Service.pdf",' +
          '"documentId": "a2000002-2222-4222-8222-222222222222",' +
          '"fileSizeBytes": "131544", "fileContentType": "application/pdf"}]},' +
      '"inspectionAddresses": [' +
        '{"displayOrder": 0, "availableFrom": "2026-10-05",' +
         '"address": {"line1": "Thornbury Council Offices", "line2": "14 Market Square",' +
           '"townCity": "Thornbury", "county": "Gloucestershire", "postcode": "BS35 2AQ"}},' +
        '{"displayOrder": 1, "availableFrom": "2026-10-07",' +
         '"address": {"line1": "Thornbury Public Library", "line2": null,' +
           '"townCity": "Thornbury", "county": "Gloucestershire", "postcode": "BS35 2DR"}}],' +
      '"newspaperPublications": [' +
        '{"publicationNumber": 1, "publishedOn": "2026-10-08",' +
         '"documents": {"category": "CPO_NEWSPAPER_NOTICES",' +
           '"filename": "Thornbury_Gazette_First_Notice.pdf",' +
           '"documentId": "a3000003-3333-4333-8333-333333333333",' +
           '"fileSizeBytes": "402118", "fileContentType": "application/pdf"}},' +
        '{"publicationNumber": 2, "publishedOn": "2026-10-15",' +
         '"documents": {"category": "CPO_NEWSPAPER_NOTICES",' +
           '"filename": "Thornbury_Gazette_Second_Notice.pdf",' +
           '"documentId": "a4000004-4444-4444-8444-444444444444",' +
           '"fileSizeBytes": "398874", "fileContentType": "application/pdf"}}]},' +
    '"orderDocuments": [' +
      '{"category": "CPO_ORDER_DOCUMENTS",' +
        '"filename": "Thornbury_CPO_Order_Schedule.pdf",' +
        '"documentId": "b1000011-1111-4111-8111-aaaaaaaaaaaa",' +
        '"fileSizeBytes": "884210", "fileContentType": "application/pdf"},' +
      '{"category": "CPO_ORDER_DOCUMENTS",' +
        '"filename": "Thornbury_Order_Map_Sheet1.pdf",' +
        '"documentId": "b2000012-2222-4222-8222-bbbbbbbbbbbb",' +
        '"fileSizeBytes": "1544902", "fileContentType": "application/pdf"},' +
      '{"category": "CPO_STATEMENT_OF_REASONS",' +
        '"filename": "Thornbury_Statement_of_Reasons.pdf",' +
        '"documentId": "b3000013-3333-4333-8333-cccccccccccc",' +
        '"fileSizeBytes": "317655", "fileContentType": "application/pdf"},' +
      '{"category": "CPO_ADDITIONAL_DOCUMENTS",' +
        '"filename": "Thornbury_Land_Referencing_Schedule.xlsx",' +
        '"documentId": "b4000014-4444-4444-8444-dddddddddddd",' +
        '"fileSizeBytes": "92077",' +
        '"fileContentType": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"}],' +
    '"executiveSummary": {' +
      '"documents": [{"category": "CPO_EXECUTIVE_SUMMARY",' +
        '"filename": "Thornbury_Executive_Summary.pdf",' +
        '"documentId": "c1000021-1111-4111-8111-eeeeeeeeeeee",' +
        '"fileSizeBytes": "118420", "fileContentType": "application/pdf"}]},' +
    '"projectOverview": {' +
      '"projectName": "Thornbury Grid Reinforcement",' +
      '"projectSummary": "Construction of a new 132kV substation at Thornbury with associated access and cable routes, reinforcing supply capacity for the south Gloucestershire network."},' +
    '"applicantDetails": {' +
      '"role": "APPLICANT",' +
      '"applicantName": "Northern Power Networks Ltd",' +
      '"applicantContactName": "Sarah Mitchell",' +
      '"email": "sarah.mitchell@example.gov.uk",' +
      '"phone": "01617 496 200",' +
      '"operatorRef": "NPN-CPO-2026-0042",' +
      '"organisationId": "11111111-1111-1111-1111-111111111111",' +
      '"contactPersonId": "22222222-2222-2222-2222-222222222222",' +
      '"additionalContacts": ["legal.team@example.gov.uk", "land.rights@example.gov.uk"],' +
      '"address": {"addressLine1": "Network House", "addressLine2": "3 Brunswick Row",' +
        '"city": "Manchester", "county": "Greater Manchester", "postcode": "M1 4JZ"}},' +
    '"preSubmissionMeeting": {"answer": "request-meeting", "reason": null}},' +
  '"eventType": "SUBMITTED",' +
  '"submittedAt": "2026-12-02T09:15:00.000Z",' +
  '"submittedBy": {"email": "sarah.mitchell@example.gov.uk",' +
    '"userId": "33333333-3333-3333-3333-333333333333",' +
    '"fullName": "Sarah Mitchell", "firstName": "Sarah", "lastName": "Mitchell"},' +
  '"applicationId": "' + APPLICATION_ID + '"' +
'}';

Inbound_Request__c req = new Inbound_Request__c(
    Payload__c = payload,
    Status__c = 'Received',
    External_System__c = 'AWS'
);
insert req;

// ---- Report what was created, ready to open on screen -------------------
Case__c c = [
    SELECT Id, Name, Status__c, Case_Type__c, RecordType.DeveloperName,
           Project_name__c, DNO_Name__c, Applicant_Reference__c,
           Newspaper_First_Published_Date__c, Newspaper_Second_Published_Date__c
    FROM Case__c
    WHERE AWS_Application_Id__c = :APPLICATION_ID
    LIMIT 1
];

System.debug('================ CPO DEMO SUBMITTED ================');
System.debug('Case           : ' + c.Name + '  (' + c.Id + ')');
System.debug('Record Type    : ' + c.RecordType.DeveloperName);
System.debug('Status         : ' + c.Status__c);
System.debug('Project        : ' + c.Project_name__c);
System.debug('Applicant      : ' + c.DNO_Name__c + '  ref ' + c.Applicant_Reference__c);
System.debug('Newspaper dates: ' + c.Newspaper_First_Published_Date__c +
             ' / ' + c.Newspaper_Second_Published_Date__c);
System.debug('Open           : https://saas-page-9942--devsyeia4.sandbox.my.salesforce.com/' + c.Id);
System.debug('---------------- child records ----------------');
System.debug('Order Details        : ' + [SELECT COUNT() FROM CPO_Order_Details__c WHERE Case__c = :c.Id]);
System.debug('Record Notices       : ' + [SELECT COUNT() FROM CPO_Record_Notices__c WHERE Case__c = :c.Id]);
System.debug('Pre-Submission Mtg   : ' + [SELECT COUNT() FROM CPO_Pre_Submission_Meeting__c WHERE Case__c = :c.Id]);
System.debug('Inspection Locations : ' + [SELECT COUNT() FROM CPO_Inspection_Location__c WHERE Case__c = :c.Id]);
System.debug('Newspaper Pubs       : ' + [SELECT COUNT() FROM CPO_Newspaper_Notice_Publication__c WHERE Case__c = :c.Id]);
System.debug('Documents            : ' + [SELECT COUNT() FROM CPO_Newspaper_Publication_Document__c WHERE Case__c = :c.Id]);
System.debug('Parties              : ' + [SELECT COUNT() FROM Party__c WHERE Case__c = :c.Id]);
System.debug('Addresses (on Case)  : ' + [SELECT COUNT() FROM Address__c WHERE Case__c = :c.Id]);
System.debug('====================================================');
