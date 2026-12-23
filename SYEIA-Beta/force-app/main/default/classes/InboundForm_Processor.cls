/**
 * Core processor for inbound form requests. Reads configuration from InboundForm_ConfigRegistry and 
 * creates Salesforce records based on JSON payloads.
 */
public with sharing class InboundForm_Processor {
    private static final String WITHDRAWAL_EVENT_TYPE = 'WITHDRAWAL_REQUESTED';
    private static final String S37_FORM_TYPE = 'S37';
    private static final String NWL_FORM_TYPE = 'NWL';
    private static final String S37_WITHDRAWAL_FORM_TYPE = 'S37_WITHDRAWAL_REQUEST';
    private static final String NWL_WITHDRAWAL_FORM_TYPE = 'NWL_WITHDRAWAL_REQUEST';
    private static final String BACS_PAYMENT_EVENT = 'BACS_PAYMENT_EVENT';
    
    private static final String FIR_RESPONSE_SUBMITTED = 'FIR_RESPONSE_SUBMITTED';
    private static final String APPLICATION_REASSIGNED = 'APPLICATION_REASSIGNED';

    // Schema cache to avoid repeated getGlobalDescribe calls
    private static Map<String, Schema.SObjectType> sObjectTypeCache = 
        new Map<String, Schema.SObjectType>();
    private static Map<String, Map<String, Id>> recordTypeCache = 
        new Map<String, Map<String, Id>>();
    private static Boolean schemaCacheInitialized = false;
    
    // Maximum field length for error log
    private static final Integer MAX_ERROR_LOG_LENGTH = 131072;
    
    // Handler cache to avoid multiple instantiations per request
    private static Map<String, IFormHandler> handlerCache = new Map<String, IFormHandler>();

    private static final String DEFAULT_PAYMENT_PATH = 'sections.payment';

 
    /**
    * Single entry point for payment rules.
    */
    public static void setPaymentDateRulesDisabled(Boolean disabled) {
           Validation_Bypass__c s = Validation_Bypass__c.getOrgDefaults();
           s.Disable_Payment_Date_Rules__c = disabled;
           upsert s;
     }

    public static void applyPaymentRules(InboundForm_JSONParser parser,
                                        Map<String, List<SObject>> records) {
        applyPaymentRules(parser, records, DEFAULT_PAYMENT_PATH);
    } 

    private static void applyPaymentRules(InboundForm_JSONParser parser,
                                        Map<String, List<SObject>> records,
                                        String paymentJsonPath) {
        if (parser == null || records == null) {
            return;
        }
        List<SObject> payments = records.get('Payment__c');
        if (payments == null || payments.isEmpty()) {
            return;
        }

        setPaymentDateFromSubmittedAt(parser, records, paymentJsonPath);
        setBacsPaymentDetails(parser, payments, paymentJsonPath);
        setGovUkPayCardDetails(parser, payments, paymentJsonPath);
    }

    /**
     * Overload for forms whose payment object is at a different JSON path.
     */
    public static void setPaymentDateFromSubmittedAt(InboundForm_JSONParser parser,
                                                     Map<String, List<SObject>> records,
                                                     String paymentJsonPath) {
        if (parser == null || records == null) {
            return;
        }
    
        List<SObject> payments = records.get('Payment__c');
        List<SObject> cases = records.get('Case__c');

        if (payments == null || payments.isEmpty()) {
            return;
        }
    
        String kind = parser.getString(paymentJsonPath + '.kind');
        Boolean isCardPayment = String.isNotBlank(kind)
            && (kind.toLowerCase().contains('credit') || kind.toLowerCase().contains('debit'));
        if (!isCardPayment) {
            return;
        }
    
        // Reuses the processor's own date conversion ("2026-10-12T14:05:00Z" -> 2026-10-12)
        Date submittedDate = convertToDate(parser.getString('submittedAt'));
        if (submittedDate == null) {
            return;
        }
    
        for (SObject payment : payments) {
            payment.put('Payment_Date__c', submittedDate);
        }

        if (cases != null && !cases.isEmpty()) {
         setPaymentDateRulesDisabled(true);     
            for (SObject caseRecord : cases) {
                caseRecord.put('Payment_Date__c', submittedDate);
            }
         setPaymentDateRulesDisabled(false);
        }
        
    }

   private static void setBacsPaymentDetails(InboundForm_JSONParser parser,
                                              List<SObject> payments,
                                              String paymentJsonPath) {
        Boolean isBacs = 'bacs'.equalsIgnoreCase(parser.getString(paymentJsonPath + '.provider'));
        if (!isBacs) {
            return;
        }

        String transactionNumber =
            parser.getString(paymentJsonPath + '.proofOfPayment.transactionNumber');

        for (SObject payment : payments) {
            payment.put('Payment_Method__c', 'BACS');
            payment.put('Transaction_Number__c',
                String.isNotBlank(transactionNumber) ? transactionNumber : 'N/A');
        }
    }

    private static void setGovUkPayCardDetails(InboundForm_JSONParser parser,
                                            List<SObject> payments,
                                            String paymentJsonPath) {
        String provider = parser.getString(paymentJsonPath + '.provider');
        if (!'govuk-pay'.equalsIgnoreCase(provider)
                || !isCardPayment(parser.getString(paymentJsonPath + '.kind'))) {
            return;
        }

        String status = parser.getString(paymentJsonPath + '.status');
        Boolean isSuccess = 'success'.equalsIgnoreCase(status);
        String transactionNumber =
            parser.getString(paymentJsonPath + '.proofOfPayment.transactionNumber');
                                                
        for (SObject payment : payments) {
            
            payment.put('Transaction_Number__c',
                String.isNotBlank(transactionNumber) ? transactionNumber : 'N/A');
            
            if (isSuccess) {
                payment.put('Status__c', 'PAID');
            }
        }
    }   
      

    private static Boolean isCardPayment(String kind) {
        if (String.isBlank(kind)) {
            return false;
        }
        String k = kind.toLowerCase();
        return k.contains('credit') || k.contains('debit');
    }    

    /**
     * Process a list of Inbound Request records
     */
    public static Map<Id, ProcessingResult> processRequests(List<Inbound_Request__c> requests) {
        Map<Id, ProcessingResult> results = new Map<Id, ProcessingResult>();
        

        // Clear handler cache at start of each batch
        handlerCache.clear();
        
        // Initialize schema cache once
        initializeSchemaCache();
        
        // Phase 1: Parse, validate, and build records for each request
        List<ProcessingResult> orderedResults = new List<ProcessingResult>();
        for (Inbound_Request__c req : requests) {
            ProcessingResult result = processRequest(req);
            results.put(req.Id, result);
            orderedResults.add(result);
        }

        // Phase 1.5: Apply applicant profile updates to existing Party__c records (bulk SOQL/DML)
        InboundForm_ProfileUpdateHandler.processBulk(orderedResults);
        processReassignmentsBulk(orderedResults);

        // Phase 2: Commit successful records (consolidated DML)
        commitAllRecords(results);
        
        // Phase 3: Queue status updates asynchronously
        queueStatusUpdates(results);
        
        return results;
    }

    private static void handlePaymentEvent(
        InboundForm_JSONParser parser,
        ProcessingResult result)
    {
        try
        {
            String applicationId = parser.getString('applicationId');
            List<Case__c> cases;
            if (String.isBlank(applicationId))
            {
                result.addError(
                    'applicationId missing from payment event payload'
                );
                return;
            }

            // Find Case using AWS Application Id
                cases = [
                SELECT Id,
                    AWS_Application_Id__c,Payment_Date__c,Payment__c
                FROM Case__c
                WHERE AWS_Application_Id__c = :applicationId
                LIMIT 1
            ];

            if (cases.isEmpty())
            {
                result.addError(
                    'No Case found for applicationId: ' +
                    applicationId
                );
                return;
            }

            Case__c parentCase = cases[0];

            // Only the application fee payment is updated here; additional payment requests are never touched
            List<Payment__c> existingPayments;
            if (parentCase.Payment__c != null)
            {
                existingPayments = [
                    SELECT Id,
                        Case__c,
                        Total_Amount__c,
                        Status__c,
                        Payment_Date__c
                    FROM Payment__c
                    WHERE Id = :parentCase.Payment__c
                    LIMIT 1
                ];
            }
            else
            {
                existingPayments = [
                    SELECT Id,
                        Case__c,
                        Total_Amount__c,
                        Status__c,
                        Payment_Date__c
                    FROM Payment__c
                    WHERE Case__c = :parentCase.Id
                    AND Payment_Type__c != :AdditionalPaymentService.PAYMENT_TYPE_ADDITIONAL
                    ORDER BY CreatedDate ASC
                    LIMIT 1
                ];
            }

            if (existingPayments.isEmpty())
            {
                result.addError(
                    'No Payment record found for Case: ' +
                    parentCase.Id
                );
                return;
            }

            Payment__c payment = existingPayments[0];

            Object amountObj = getValueFromMap(
                parser.getRootMap(),
                'payment.amount'
            );

            if (amountObj != null)
            {
                payment.Total_Amount__c =
                    convertToCurrency(amountObj)
                    .divide(100, 2);
            }

            String paymentStatus =
                parser.getString('payment.status');

            if (String.isNotBlank(paymentStatus))
            {
                payment.Status__c = paymentStatus;
            }

            String paymentDate =
                parser.getString('payment.paymentDate');

            if (String.isNotBlank(paymentDate))
            {
                payment.Payment_Date__c =
                    convertToDate(paymentDate);
                    parentCase.Payment_Date__c = 
                                convertToDate(paymentDate);
            }

            update payment;
            setPaymentDateRulesDisabled(true);
             update parentCase;
            setPaymentDateRulesDisabled(false);

            result.formType = 'BACS_PAYMENT_EVENT';

            Logger.info(
                'Payment updated successfully. ' +
                'ApplicationId=' + applicationId +
                ', CaseId=' + parentCase.Id +
                ', PaymentId=' + payment.Id
            );
        }
        catch (Exception e)
        {
            result.addError(
                'Payment processing failed: ' +
                e.getMessage()
            );

            Logger.error(
                'Payment processing failed: ' +
                e.getMessage()
            );

            Logger.setScenario(
                'InboundForm_Processor.handlePaymentEvent'
            );

            Logger.saveLog();
        }
    }    

   
    private static void handleReassignmentEvent(
        InboundForm_JSONParser parser,
        ProcessingResult result)
    
    {
        result.formType = APPLICATION_REASSIGNED;

        String applicationId = parser.getString('applicationId');
        String applicantEmail = parser.getString('assignment.current.contact.email');

        if (String.isBlank(applicationId)) 
        {
            result.addError('Missing applicationId');
            return;
        }

        if (String.isBlank(applicantEmail)) 
        {
            result.addError('Missing applicant email');
            return;
        }
    }
        

    private static void processReassignmentsBulk(List<ProcessingResult> allResults) 
    {
        Savepoint sp = null;


        try
        {
            List<ProcessingResult> reassignmentResults = new List<ProcessingResult>();
            for (ProcessingResult result : allresults) 
            {
                if (result.success && result.formType == APPLICATION_REASSIGNED ) {
                    reassignmentResults.add(result);
                }
            }

            if (reassignmentResults.isEmpty()) 
            {
                return;
            }

            Set<String> applicationIds = new Set<String>();

            for (ProcessingResult result : reassignmentResults) 
            {
                applicationIds.add(result.parser.getString('applicationId'));
            }

            List<Case__c> cases = [
                SELECT Id, AWS_Application_Id__c,
                    RecordType.DeveloperName 
                FROM Case__c
                WHERE AWS_Application_Id__c IN :applicationIds
            ];

            Map<String, List<Case__c>> casesByApplicationId = new Map<String, List<Case__c>>();

            for (Case__c caseRecord : cases) 
            {
                String applicationId = caseRecord.AWS_Application_Id__c;

                if (!casesByApplicationId.containsKey(applicationId)) 
                {
                    casesByApplicationId.put(applicationId, new List<Case__c>());
                }
                casesByApplicationId.get(applicationId).add(caseRecord);
            }

            Set<Id> caseIds = new Set<Id>();

            for (ProcessingResult result : reassignmentResults) 
            {
                String applicationId = result.parser.getString('applicationId');
                List<Case__c> matchingCases = casesByApplicationId.get(applicationId);

                if (matchingCases == null || matchingCases.isEmpty()) 
                {
                    result.addError('No Case found for applicationId: ' + applicationId);
                    continue;
                }

                if (matchingCases.size() > 1) 
                {
                    result.addError('Multiple Cases found for applicationId: ' + applicationId);
                    continue;
                }

                Case__c parentCase = matchingCases[0];
                caseIds.add(parentCase.Id);
            }

            if (caseIds.isEmpty()) 
            {
                return;
            }

            List<Party__c> parties = [
                SELECT Id, Name, Case__c, Email__C, Phone__c, 
                    Person_Identification__c, 
                    Application_Party_Id__c,
                    RecordType.DeveloperName, 
                    Representative__c,
                    (SELECT Id, Address_Line1__c,
                            Address_Line_2__c, Town_City__c, 
                            County__c, Postcode__c, Country__c
                        FROM Addresses__r)
                FROM Party__c
                WHERE Case__c IN :caseIds
            ];

            Map<Id, List<Party__c>> partiesByCaseId = new Map<Id, List<Party__c>>();
            for (Party__c party : parties) {
                if (!partiesByCaseId.containsKey(party.Case__c)) {
                    partiesByCaseId.put(party.Case__c, new List<Party__c>());
                }
                partiesByCaseId.get(party.Case__c).add(party);
            }

            Map<Id, Party__c> partiesToUpdate = new Map<Id, Party__c>();
            Map<Id, Address__c> addressesToUpdate = new Map<Id, Address__c>();
            Map<Id, List<ProcessingResult>> resultsByRecordId = new Map<Id, List<ProcessingResult>>();
            Map<Id, Address__c> addressesToInsert = new Map<Id, Address__c>();
            Set<Id> reassignedCaseIds = new Set<Id>();
            Datetime reassignedOn = System.now();

            for (ProcessingResult result : reassignmentResults) 
            {
                if (!result.success) 
                {
                    continue;
                }  

                String applicationId = result.parser.getString('applicationId');
                List<Case__c> matchingCases = casesByApplicationId.get(applicationId);

                if (matchingCases == null || matchingCases.isEmpty()) 
                {
                    continue;
                }

                Case__c parentCase = matchingCases[0];
                List<Party__c> caseParties = partiesByCaseId.get(parentCase.Id);

                if (caseParties == null || caseParties.isEmpty()) 
                {
                    result.addError('No Party records found for Case: ' + parentCase.Id);
                    continue;
                }

                List<Party__c> matchingParties = new List<Party__c>();

                String caseRecordType = parentCase.RecordType.DeveloperName;

                if (caseRecordType == 'Section_37')
                {
                    Set<Id> representativeIds = new Set<Id>();

                    for (Party__c party : caseParties) 
                    {
                        if (party.RecordType.DeveloperName =='Organisation' && party.Representative__c != null)
                        {
                            representativeIds.add(party.Representative__c);
                        }
                    }

                    for (Party__c party : caseParties) 
                    {
                        if (party.RecordType.DeveloperName == 'Individual' && representativeIds.contains(party.Id)) 
                        {
                            matchingParties.add(party);
                        }
                    }
                }
                else if (caseRecordType == 'Necessary_Wayleaves') 
                {
                    for (Party__c party : caseParties) 
                    {
                        if (party.RecordType.DeveloperName == 'Individual' && party.Application_Party_Id__c == 'NWL_ORGANISATION') 
                        {
                            matchingParties.add(party);
                        }
                    }
                }
                else 
                {
                    result.addError('Unsupported Case record type: ' + caseRecordType);
                    continue;
                }

                if (matchingParties.isEmpty()) 
                {
                    result.addError('No applicant found for Case:' + parentCase.Id);
                    continue;
                }

                if (matchingParties.size() > 1) 
                {
                    result.addError('Multiple applicants found for Case:' + parentCase.Id);
                    continue;
                }

                Party__c applicant = matchingParties[0];

                Party__c updatedApplicant = new Party__c(Id = applicant.Id);

                updatedApplicant.Name =
                    result.parser.getString('assignment.current.contact.name');

                updatedApplicant.Email__c =
                    result.parser.getString('assignment.current.contact.email');
                
                updatedApplicant.Phone__c =
                    result.parser.getString('assignment.current.contact.phone');
                
                updatedApplicant.Person_Identification__c =
                    result.parser.getString('assignment.current.personId');



                String addressLine1 =
                    result.parser.getString('assignment.current.contact.address.addressLine1');
                
                String addressLine2 =
                    result.parser.getString('assignment.current.contact.address.addressLine2');

                String townCity =
                    result.parser.getString('assignment.current.contact.address.townCity');

                String county =
                    result.parser.getString('assignment.current.contact.address.county');

                String postcode =
                    result.parser.getString('assignment.current.contact.address.postcode');

                String countryCode= 
                    result.parser.getString('assignment.current.contact.address.countryCode');

                List<Address__c> applicantAddresses = new List<Address__c>();
                List<Party__c> matchingOrganisations = new List<Party__c>();
                List<Address__c> individualAddresses = applicant.Addresses__r;

                if (caseRecordType == 'Necessary_Wayleaves')
                {
                    for (Party__c party : caseParties) 
                    {
                        if (party.RecordType.DeveloperName == 'Organisation' && party.Application_Party_Id__c == 'NWL_ORGANISATION') 
                        {
                            matchingOrganisations.add(party);
                            applicantAddresses.addAll(party.Addresses__r);
                        }  
                    }
                }
                else if (caseRecordType == 'Section_37')
                {
                    for (Party__c party : caseParties) 
                    {
                        if (party.RecordType.DeveloperName == 'Organisation' && party.Representative__c == applicant.Id) 
                        {
                            matchingOrganisations.add(party);
                            applicantAddresses.addAll(party.Addresses__r);
                        }  
                    }
                }




                if (matchingOrganisations.size() != 1)
                {
                    result.addError('Expected one applicant organisation for Case: ' + parentCase.Id);
                    continue;
                }

                Party__c organisationParty = matchingOrganisations[0];
                Party__c updatedOrganisation = new Party__c(Id = organisationParty.Id);

                updatedOrganisation.Email__c = updatedApplicant.Email__c;
                updatedOrganisation.Phone__c = updatedApplicant.Phone__c;

                if (applicantAddresses.size() > 1)
                {
                    result.addError('Multiple addresses found for applicant: ' + applicant.Id);
                    continue;
                }

                if (individualAddresses.size() > 1)
                {
                    result.addError('Multiple addresses found for  individual: ' + applicant.Id);
                    continue;
                }

                if ((applicantAddresses.isEmpty() || individualAddresses.isEmpty())
                    && (String.isBlank(addressLine1)
                    && String.isBlank(addressLine2)
                    && String.isBlank(townCity)
                    && String.isBlank(county)
                    && String.isBlank(postcode)
                    && String.isBlank(countryCode)))
                {
                    
                    result.addError('No address details supplied for applicant: ' + applicant.Id);
                    continue;
                }




                Address__c updatedAddress;

                if (applicantAddresses.isEmpty())
                {
                    updatedAddress = new Address__c( 
                        Party__c = organisationParty.Id
                    );
                }
                else
                {
                    updatedAddress = new Address__c(
                        Id = applicantAddresses[0].Id);
                }
        

                updatedAddress.Address_Line1__c = addressLine1;
                updatedAddress.Address_Line_2__c = addressLine2;
                updatedAddress.Town_City__c = townCity;
                updatedAddress.County__c = county;
                updatedAddress.Postcode__c = postcode;
                updatedAddress.Country__c = countryCode;
                
                Address__c updatedIndividualAddress;

                if (individualAddresses.isEmpty())
                {
                    updatedIndividualAddress = new Address__c (Party__c = applicant.Id);
                }
                else
                {
                    updatedIndividualAddress = new Address__c (Id = individualAddresses[0].Id);
                }

                updatedIndividualAddress.Address_Line1__c = addressLine1;
                updatedIndividualAddress.Address_Line_2__c = addressLine2;
                updatedIndividualAddress.Town_City__c = townCity;
                updatedIndividualAddress.County__c = county;
                updatedIndividualAddress.Postcode__c = postcode;
                updatedIndividualAddress.Country__c = countryCode;

                partiesToUpdate.put(applicant.Id, updatedApplicant);
                partiesToUpdate.put(organisationParty.Id, updatedOrganisation);
                // SYEIA-2483: stamped in the existing party update so outdated letters are blocked from sending
                updatedApplicant.Applicant_Reassigned_On__c = reassignedOn;
                updatedOrganisation.Applicant_Reassigned_On__c = reassignedOn;
                reassignedCaseIds.add(parentCase.Id);

                if (applicantAddresses.isEmpty())
                {
                    addressesToInsert.put(organisationParty.Id, updatedAddress);
                } 
                else 
                {
                    addressesToUpdate.put(updatedAddress.Id, updatedAddress);
                }

                if (individualAddresses.isEmpty())
                {
                    addressesToInsert.put(applicant.Id, updatedIndividualAddress);
                } 
                else 
                {
                    addressesToUpdate.put(updatedIndividualAddress.Id, updatedIndividualAddress);
                }

                if (!resultsByRecordId.containsKey(applicant.Id)) 
                {
                    resultsByRecordId.put(applicant.Id, new List<ProcessingResult>());
                }

                resultsByRecordId.get(applicant.Id).add(result);

                if (!resultsByRecordId.containsKey(organisationParty.Id)) 
                {
                    resultsByRecordId.put(organisationParty.Id, new List<ProcessingResult>());
                }

                resultsByRecordId.get(organisationParty.Id).add(result);


                Id addressKey = applicantAddresses.isEmpty()
                    ? organisationParty.Id
                    : updatedAddress.Id;

                if (!resultsByRecordId.containsKey(addressKey))
                {
                    resultsByRecordId.put(addressKey, new List<ProcessingResult>());
                }


                if (!resultsByRecordId.get(addressKey).contains(result))
                {
                    resultsByRecordId.get(addressKey).add(result);
                }

                if (!individualAddresses.isEmpty())
                {
                    Id individualAddressKey = updatedIndividualAddress.Id;

                    if (!resultsByRecordId.containsKey(individualAddressKey))
                    {
                        resultsByRecordId.put(individualAddressKey, new List<ProcessingResult>());
                    }

                    resultsByRecordId.get(individualAddressKey).add(result);
                }

            }

            if (partiesToUpdate.isEmpty() 
                && addressesToUpdate.isEmpty()
                && addressesToInsert.isEmpty()) 
            {
                return;
            }

            sp = Database.setSavepoint();

            Boolean reassignmentFailed=False;

            //Bulk update applicant contact details
            if (!partiesToUpdate.isEmpty())
            {
                List<Party__c> partyRecords = partiesToUpdate.values();

                Database.SaveResult[] partyResults = Database.update(partyRecords, false);
                handleReassignmentDmlResults(partyResults, partyRecords, resultsByRecordId);

                for (Database.SaveResult savResult : partyResults)
                {
                    if (!savResult.isSuccess())
                    {
                        reassignmentFailed=True;
                    }
                }
            }

            //Bulk update applicant address details
            if (!reassignmentFailed && !addressesToUpdate.isEmpty())
            {
                List<Address__c> addressRecords = addressesToUpdate.values();
                Database.SaveResult[] addressResults = Database.update(addressRecords, false);
                handleReassignmentDmlResults(addressResults, addressRecords, resultsByRecordId);

                for (Database.SaveResult savResult : addressResults)
                {
                    if (!savResult.isSuccess())
                    {
                        reassignmentFailed=True;
                    }
                }
            }

            // Bulk insert new applicant addresses
            if (!reassignmentFailed && !addressesToInsert.isEmpty())
            {
                List<Address__c> newAddressRecords = addressesToInsert.values();
                Database.SaveResult[] insertResults = Database.insert(newAddressRecords, false);
                
                handleReassignmentDmlResults(insertResults, newAddressRecords, resultsByRecordId);

                for (Database.SaveResult savResult : insertResults)
                {
                    if (!savResult.isSuccess())
                    {
                        reassignmentFailed=True;
                    }
                }
            }

            // Roll back reassignment changes if any DML operation failed
            if (reassignmentFailed)
            {
                Database.rollback(sp);
                sp = null;
                for (ProcessingResult result : reassignmentResults)
                {
                    if (result.success)
                    {
                        result.addError('Reassignment rolled back due to a database failure');
                    }
                }
            }
            else
            {
                publishApplicantLetterRefresh(reassignedCaseIds);
            }
        }


        

        catch (Exception e)
        {

            if (sp != null)
            {
                Database.rollback(sp);
                sp = null;
            }

            for (ProcessingResult result : allResults)
            {
                if (result.formType == APPLICATION_REASSIGNED && result.success)
                {
                    result.addError('Reassignment processing failed: ' + e.getMessage());
                }
            }

            Logger.error('Reassignment processing failed: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.processReassignmentsBulk');
            Logger.saveLog();
        }
    }


    // SYEIA-2483: refresh unsent applicant letters after a successful reassignment; never affects the reassignment itself
    private static void publishApplicantLetterRefresh(Set<Id> caseIds)
    {
        try
        {
            ApplicantLetterRefreshService.publishForCases(caseIds);
        }
        catch (Exception e)
        {
            Logger.error('Applicant letter refresh not requested: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.processReassignmentsBulk');
            Logger.saveLog();
        }
    }

    private static void handleReassignmentDmlResults( Database.SaveResult[] saveResults, List<SObject> records, Map<Id, List<ProcessingResult>> resultsByRecordId) {
        for (Integer i = 0; i < saveResults.size(); i++) 
        {
            if (!saveResults[i].isSuccess()) 
            {
                Id recordId = records[i].Id;

                if (recordId == null && records[i] instanceof Address__c) 
                {
                    Address__c addressRecord = (Address__c)records[i];
                    recordId = addressRecord.Party__c;
                }
                
                String errorMessage = formatDmlErrors(saveResults[i].getErrors());

                List<ProcessingResult> relatedResults = resultsByRecordId.get(recordId);

                if (relatedResults != null) 
                {
                    for (ProcessingResult result : relatedResults) 
                    {
                        result.addError(errorMessage);
                    }
                }
            }
        }
    }


            
   
        
   
    private static void handleFIRResponseSubmittedEvent(
        InboundForm_JSONParser parser,
        ProcessingResult result)
    {
        try
        {
            String applicationId = parser.getString('applicationId');
            String applicantComment = parser.getString('response.comment');
            string salesforceFirId = parser.getString('salesforceFirId');
            List<Case__c> cases;
            if (String.isBlank(applicationId))
            {
                result.addError(
                    'applicationId missing from FIR response submitted event payload'
                );
                return;
            }

                cases = [
                SELECT Id,
                    AWS_Application_Id__c,
                     (SELECT Id, Comment_From_Applicant__c,
                        Date_Information_was_Received__c
                FROM Further_Information_Requested__r 
                WHERE ID  = :salesforceFirId ) 
                FROM Case__c
                WHERE AWS_Application_Id__c = :applicationId
                ORDER BY CreatedDate DESC
                LIMIT 1];
            

              if (cases.isEmpty() || cases[0].Further_Information_Requested__r.isEmpty()) 
            {
                result.addError(
                    'No Case or FIR found for applicationId: ' +
                    applicationId
                );
                return;
            }

             // 3. Assign the comment and update
            Further_Information_Requested__c fir = 
                    cases[0].Further_Information_Requested__r[0];
            fir.Comment_From_Applicant__c = applicantComment;
            fir.Date_Information_was_Received__c = System.now().date();
            
            update fir;

            result.formType = 'FIR_RESPONSE_SUBMITTED';

            Logger.info(
                'FIR response updated successfully. ' +
                'ApplicationId=' + applicationId +
                ', CaseId=' + cases[0].Id +
                ', FIRId=' + fir.Id
            );
        }
        catch (Exception e)
        {
            result.addError(
                'FIR response processing failed: ' +
                e.getMessage()
            );

            Logger.error(
                'FIR response processing failed: ' +
                e.getMessage()
            );

            Logger.setScenario(
                'InboundForm_Processor.handleFIRResponseSubmittedEvent'
            );

            Logger.saveLog();
        }
    }     

    
    /**
     * Initialize schema cache for all registered objects
     */
    private static void initializeSchemaCache() {
        if (schemaCacheInitialized) return;
        
        Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
        
        // Cache SObjectTypes for all configured objects
        for (InboundForm_MappingConfig.FormTypeConfig config : 
                InboundForm_ConfigRegistry.getAllActiveConfigs()) {
            
            cacheSObjectType(config.primaryObject, globalDescribe);
            
            for (InboundForm_MappingConfig.CollectionConfig coll : config.collections) {
                cacheSObjectType(coll.targetObject, globalDescribe);
            }
        }
        
        schemaCacheInitialized = true;
    }
    
    private static void cacheSObjectType(String objectName, 
                                          Map<String, Schema.SObjectType> globalDescribe) {
        if (String.isNotBlank(objectName) && !sObjectTypeCache.containsKey(objectName)) {
            Schema.SObjectType sObjType = globalDescribe.get(objectName);
            if (sObjType != null) {
                sObjectTypeCache.put(objectName, sObjType);
                
                // Also cache record types
                Map<String, Id> rtMap = new Map<String, Id>();
                for (Schema.RecordTypeInfo rti : 
                        sObjType.getDescribe().getRecordTypeInfosByDeveloperName().values()) {
                    rtMap.put(rti.getDeveloperName(), rti.getRecordTypeId());
                }
                recordTypeCache.put(objectName, rtMap);
            }
        }
    }
    
    /**
     * Get or create cached handler instance for a form type
     */
    private static IFormHandler getHandler(InboundForm_MappingConfig.FormTypeConfig config) {
        if (config.handlerClass == null) {
            return null;
        }
        
        String handlerKey = config.formType;
        if (!handlerCache.containsKey(handlerKey)) {
            try {
                IFormHandler handler = (IFormHandler) config.handlerClass.newInstance();
                handlerCache.put(handlerKey, handler);
            } catch (Exception e) {
                System.debug(LoggingLevel.ERROR, 'Failed to instantiate handler for ' + 
                    config.formType + ': ' + e.getMessage());
                Logger.error('Failed to instantiate handler for ' + config.formType + ': ' + e.getMessage());
                Logger.setScenario('InboundForm_Processor.getHandler');
                Logger.saveLog();
                return null;
            }
        }
        return handlerCache.get(handlerKey);
    }
    
    /**
     * Process a single Inbound Request
     */
    private static ProcessingResult processRequest(Inbound_Request__c req) {
        ProcessingResult result = new ProcessingResult(req.Id);
        
        if (String.isBlank(req.Payload__c)) {
            result.addError('Payload is empty');
            return result;
        }
        
        try {
            // Parse JSON
            InboundForm_JSONParser parser = new InboundForm_JSONParser(req.Payload__c);
            
            // Store parser in result for use in afterPrimaryInsert hook
            result.parser = parser;
            
            String eventType = parser.getString('event_type');
    
            if(eventType == BACS_PAYMENT_EVENT)
            {
                System.debug('Raghu-test' + eventType);
                handlePaymentEvent(parser, result);
                return result;
            }
            if (eventType == AdditionalPaymentResponseHandler.EVENT_TYPE) {
                AdditionalPaymentResponseHandler.handle(parser, result);
                return result;
            }
             if(eventType == FIR_RESPONSE_SUBMITTED)
            {
                System.debug('Raghu-test' + eventType);
                handleFIRResponseSubmittedEvent(parser, result);
                return result;
            }

            if(parser.getString('eventType') == APPLICATION_REASSIGNED)
            {
                System.debug('Processing event' + APPLICATION_REASSIGNED);
                handleReassignmentEvent(parser, result);
                return result;
            }

            // Applicant Portal profile updates carry no formType - they update existing
            // Party__c records, which is applied in bulk in processRequests (Phase 1.5)
            if (InboundForm_ProfileUpdateConfig.isProfileUpdateEvent(
                    parser.getString(InboundForm_ProfileUpdateConfig.EVENT_TYPE_PATH))) {
                result.formType = InboundForm_ProfileUpdateConfig.FORM_TYPE;
                for (String error : InboundForm_ProfileUpdateHandler.validate(parser)) {
                    result.addError(error);
                }
                return result;
            }

            // Get configured form type (may be derived from event type)
            String payloadFormType = parser.getString('formType');
            if (String.isBlank(payloadFormType)) {
                result.addError('formType not found in payload');
                return result;
            }

            String formType = resolveConfiguredFormType(parser, payloadFormType);
            
            // Get configuration
            InboundForm_MappingConfig.FormTypeConfig formConfig = 
                InboundForm_ConfigRegistry.getConfig(formType);
            
            if (formConfig == null) {
                result.addError('No configuration found for form type: ' + formType + 
                    '. Registered types: ' + InboundForm_ConfigRegistry.getRegisteredFormTypes());
                return result;
            }
            
            if (!formConfig.active) {
                result.addError('Form type is not active: ' + formType);
                return result;
            }
            
            result.formType = formType;
            result.formConfig = formConfig;
            
            // Get cached handler instance (FIX: handler now cached, not instantiated twice)
            IFormHandler handler = getHandler(formConfig);
            
            // Run validation BEFORE building records
            if (handler != null) {
                List<String> validationErrors = handler.validate(parser);
                if (!validationErrors.isEmpty()) {
                    for (String error : validationErrors) {
                        result.addError(error);
                    }
                    return result; // Exit early - don't build records
                }
            }
            
            // Build primary record
            SObject primaryRecord = buildPrimaryRecord(parser, formConfig, req, result);
            if (primaryRecord != null && result.success) {
                result.addRecords(formConfig.primaryObject, new List<SObject>{ primaryRecord });
            }
            
            // Build child records from collections
            if (result.success) {
                buildChildRecords(parser, formConfig, result);
            }
            
            // Run post-build handler (using cached handler)
            if (result.success && handler != null) {
                try {
                    handler.afterBuild(parser, result.createdRecords);
                } catch (Exception e) {
                    Logger.error('Error in afterBuild handler: ' + e.getMessage());
                    Logger.setScenario('InboundForm_Processor.afterBuild');
                    Logger.saveLog();
                    result.addWarning('After-build handler error: ' + e.getMessage());
                    System.debug(LoggingLevel.WARN, 'After-build handler error: ' + e.getMessage());
                }
            }
            
        } catch (Exception e) {
            Logger.error('Error processing request: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.processRequest');
            result.addError('Processing error: ' + e.getMessage() + 
                ' [Line: ' + e.getLineNumber() + ']');
        }
        finally{
            Logger.saveLog();
        }
        
        return result;
    }

    /**
     * Resolve inbound payload into a configured form type key.
     * S37 and NWL withdrawal events are processed by a dedicated withdrawal config.
     */
    private static String resolveConfiguredFormType(InboundForm_JSONParser parser, String payloadFormType) {
        if (isWithdrawalPayload(parser, payloadFormType)) {
            return getWithdrawalConfiguredFormType(payloadFormType);
        }
        return payloadFormType;
    }

    private static String getWithdrawalConfiguredFormType(String payloadFormType) {
        if (payloadFormType == NWL_WITHDRAWAL_FORM_TYPE || payloadFormType == NWL_FORM_TYPE) {
            return NWL_WITHDRAWAL_FORM_TYPE;
        }

        return S37_WITHDRAWAL_FORM_TYPE;
    }

    private static Boolean isWithdrawalPayload(InboundForm_JSONParser parser, String payloadFormType) {
        if (payloadFormType == S37_WITHDRAWAL_FORM_TYPE ||
            payloadFormType == NWL_WITHDRAWAL_FORM_TYPE) {
            return true;
        }

        if (!supportsWithdrawalRouting(payloadFormType)) {
            return false;
        }

        String eventType = parser.getString('eventType');
        if (isWithdrawalRequestedEvent(eventType)) {
            return true;
        }

        return parser.hasValue('Withdraw') || parser.hasValue('Withdraw.withdrawalReason');
    }

    private static Boolean supportsWithdrawalRouting(String payloadFormType) {
        return payloadFormType == S37_FORM_TYPE || payloadFormType == NWL_FORM_TYPE;
    }

    private static Boolean isWithdrawalRequestedEvent(String eventType) {
        if (String.isBlank(eventType)) {
            return false;
        }

        String normalizedEventType = eventType
            .toUpperCase()
            .replace('_', '')
            .replace('-', '')
            .replace(' ', '');

        return normalizedEventType == 'WITHDRAWALREQUESTED' ||
            normalizedEventType == 'WITHDRAWALREQUEST' ||
            normalizedEventType == WITHDRAWAL_EVENT_TYPE.replace('_', '');
    }
    
    /**
     * Build the primary record
     */
    private static SObject buildPrimaryRecord(InboundForm_JSONParser parser, 
                                               InboundForm_MappingConfig.FormTypeConfig config,
                                               Inbound_Request__c req,
                                               ProcessingResult result) {
        try {
            SObject record = createSObjectInstance(config.primaryObject);
            if (record == null) {
                result.addError('Cannot create instance of: ' + config.primaryObject);
                return null;
            }
            
            // Set record type
            if (String.isNotBlank(config.primaryRecordType)) {
                Id rtId = getRecordTypeId(config.primaryObject, config.primaryRecordType);
                if (rtId != null) {
                    record.put('RecordTypeId', rtId);
                }
            }
            
            // Set Inbound Request lookup
            if (String.isNotBlank(config.inboundRequestLookupField)) {
                record.put(config.inboundRequestLookupField, req.Id);
            }
            
            // Set Application ID
            if (String.isNotBlank(config.applicationIdField)) {
                String appId = parser.getString(config.applicationIdJsonPath);
                if (String.isNotBlank(appId)) {
                    record.put(config.applicationIdField, appId);
                }
            }
            
            // Set Name
            if (String.isNotBlank(config.nameField)) {
                String namePath = String.isNotBlank(config.nameJsonPath) 
                    ? config.nameJsonPath : config.applicationIdJsonPath;
                String name = parser.getString(namePath);
                if (String.isNotBlank(name)) {
                    record.put(config.nameField, name);
                }
            }
            
            // Set default status
            if (String.isNotBlank(config.statusField) && String.isNotBlank(config.defaultStatus)) {
                record.put(config.statusField, config.defaultStatus);
            }
            
            // Apply field mappings (using Map directly for efficiency)
            applyFieldMappings(record, parser.getRootMap(), config.fieldMappings, result);
            
            return record;
            
        } catch (Exception e) {
            Logger.error('Error building primary record: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.buildPrimaryRecord');
            Logger.saveLog();
            result.addError('Error building primary record: ' + e.getMessage());
            return null;
        }
    }
    
    /**
     * Build all child records based on collection configurations
     */
    private static void buildChildRecords(InboundForm_JSONParser parser, 
                                           InboundForm_MappingConfig.FormTypeConfig config,
                                           ProcessingResult result) {
        List<InboundForm_MappingConfig.CollectionConfig> sortedCollections = 
            new List<InboundForm_MappingConfig.CollectionConfig>(config.collections);
        sortedCollections.sort();
        
        for (InboundForm_MappingConfig.CollectionConfig collConfig : sortedCollections) {
            try {
                List<SObject> records = buildCollectionRecords(parser, collConfig, result);
                if (!records.isEmpty()) {
                    result.addRecords(collConfig.targetObject, records);
                    result.collectionRecords.put(collConfig.collectionName, records);
                }
            } catch (Exception e) {
                result.addWarning('Error processing collection ' + collConfig.collectionName + 
                    ': ' + e.getMessage());
                Logger.error('Error processing collection ' + collConfig.collectionName + ': ' + e.getMessage());
                Logger.setScenario('InboundForm_Processor.buildChildRecords');
                Logger.saveLog();
            }
        }
    }
    
    /**
     * Build records from a single collection
     * OPTIMIZED: Reduced object creation by working with Maps directly
     */
    private static List<SObject> buildCollectionRecords(
            InboundForm_JSONParser parser,
            InboundForm_MappingConfig.CollectionConfig collConfig,
            ProcessingResult result) {
        
        List<SObject> records = new List<SObject>();
        
        // Handle simple arrays (array of strings)
        if (collConfig.isSimpleArray) {
            List<Object> simpleItems = parser.getList(collConfig.jsonPath);
            for (Object item : simpleItems) {
                if (item != null) {
                    SObject record = createSObjectInstance(collConfig.targetObject);
                    if (record != null) {
                        applyRecordType(record, collConfig);
                        record.put(collConfig.simpleArrayTargetField, String.valueOf(item));
                        records.add(record);
                    }
                }
            }
            return records;
        }
        
        // Handle nested arrays
        if (collConfig.isNestedArray) {
            return buildNestedCollectionRecords(parser, collConfig, result);
        }
        
        // Handle standard object arrays - OPTIMIZED: work with Maps directly
        List<Map<String, Object>> items = parser.getObjectList(collConfig.jsonPath);
        
        for (Map<String, Object> item : items) {
            SObject record = createSObjectInstance(collConfig.targetObject);
            
            if (record != null) {
                applyRecordType(record, collConfig);
                
                // Store link field for parent-child linking
                if (String.isNotBlank(collConfig.childLinkSfField) && 
                    String.isNotBlank(collConfig.parentLinkJsonField)) {
                    Object linkObj = item.get(collConfig.parentLinkJsonField);
                    String linkValue = linkObj != null ? String.valueOf(linkObj) : null;
                    if (String.isNotBlank(linkValue)) {
                        record.put(collConfig.childLinkSfField, linkValue);
                    }
                }
                
                // Apply field mappings using Map directly (OPTIMIZED)
                applyFieldMappings(record, item, collConfig.fieldMappings, result);
                if (hasRequiredValue(record, collConfig)) {
                    records.add(record);
                }
            }
        }

        return records;
    }
    
    /**
     * True unless the collection lists required fields (setRequireAnyOf) and none of them got a
     * value - e.g. an address block whose lines are all empty does not create a blank record.
     */
    @TestVisible
    private static Boolean hasRequiredValue(
            SObject record,
            InboundForm_MappingConfig.CollectionConfig collConfig) {

        if (collConfig.requireAnyOfFields == null || collConfig.requireAnyOfFields.isEmpty()) {
            return true;
        }
        for (String field : collConfig.requireAnyOfFields) {
            Object value = record.get(field);
            if (value != null && String.isNotBlank(String.valueOf(value))) {
                return true;
            }
        }
        return false;
    }

    /**
     * Build records from nested arrays
     * OPTIMIZED: Work with Maps directly instead of creating parser instances
     */
    private static List<SObject> buildNestedCollectionRecords(
            InboundForm_JSONParser parser,
            InboundForm_MappingConfig.CollectionConfig collConfig,
            ProcessingResult result) {
        
        List<SObject> records = new List<SObject>();
        List<Map<String, Object>> parentItems = parser.getObjectList(collConfig.jsonPath);
        
        for (Map<String, Object> parentItem : parentItems) {
            String parentLinkValue = null;
            if (String.isNotBlank(collConfig.parentLinkJsonField)) {
                Object linkObj = parentItem.get(collConfig.parentLinkJsonField);
                parentLinkValue = linkObj != null ? String.valueOf(linkObj) : null;
            }
            
            Object nestedObj = parentItem.get(collConfig.nestedArrayPath);
            if (nestedObj instanceof List<Object>) {
                for (Object childItem : (List<Object>) nestedObj) {
                    if (childItem instanceof Map<String, Object>) {
                        Map<String, Object> childMap = (Map<String, Object>) childItem;
                        SObject record = createSObjectInstance(collConfig.targetObject);
                        
                        if (record != null) {
                            applyRecordType(record, collConfig);
                            
                            if (String.isNotBlank(collConfig.childLinkSfField) && 
                                String.isNotBlank(parentLinkValue)) {
                                record.put(collConfig.childLinkSfField, parentLinkValue);
                            }
                            
                            // Apply field mappings using Map directly (OPTIMIZED)
                            applyFieldMappings(record, childMap, collConfig.fieldMappings, result);
                            if (hasRequiredValue(record, collConfig)) {
                                records.add(record);
                            }
                        }
                    }
                }
            }
        }
        
        return records;
    }
    
    /**
     * Apply field mappings to a record
     * REFACTORED: Now accepts Map<String, Object> directly to avoid creating parser instances
     */
    private static void applyFieldMappings(
            SObject record, 
            Map<String, Object> dataMap,
            List<InboundForm_MappingConfig.FieldMapping> mappings,
            ProcessingResult result) {
        
        for (InboundForm_MappingConfig.FieldMapping mapping : mappings) {
            try {
                Object value = getTypedValueFromMap(dataMap, mapping);
                
                // Apply default if null
                if (value == null && String.isNotBlank(mapping.defaultValue)) {
                    value = convertDefault(mapping.defaultValue, mapping.dataType);
                }
                
                if (value != null) {
                    record.put(mapping.targetField, value);
                }
                
                // Check required
                if (mapping.isRequired && value == null) {
                    result.addError('Required field missing: ' + mapping.targetField + 
                        ' (JSON path: ' + mapping.jsonPath + ')');
                }
                
            } catch (Exception e) {
                Logger.error('Error mapping ' + mapping.jsonPath + ' to ' + mapping.targetField + ': ' + e.getMessage());
                Logger.setScenario('InboundForm_Processor.applyFieldMappings');
                Logger.saveLog();
                System.debug(LoggingLevel.WARN, 
                    'Error mapping ' + mapping.jsonPath + ' to ' + mapping.targetField + 
                    ': ' + e.getMessage());
            }
        }
    }
    
    /**
     * Get value from Map using dot-notation path
     * OPTIMIZED: Navigate Map directly without creating parser instance
     */
    private static Object getValueFromMap(Map<String, Object> dataMap, String path) {
        if (String.isBlank(path) || dataMap == null) {
            return null;
        }
        
        List<String> pathParts = path.split('\\.');
        Object current = dataMap;
        
        for (String part : pathParts) {
            if (current == null) {
                return null;
            }
            
            if (part.contains('[')) {
                current = handleArrayAccessFromMap(current, part);
            } else if (current instanceof Map<String, Object>) {
                current = ((Map<String, Object>) current).get(part);
            } else {
                return null;
            }
        }
        
        return current;
    }
    
    /**
     * Handle array access notation like "routes[0]"
     */
    private static Object handleArrayAccessFromMap(Object current, String part) {
        Integer bracketStart = part.indexOf('[');
        Integer bracketEnd = part.indexOf(']');
        
        if (bracketStart < 0 || bracketEnd < 0 || bracketEnd <= bracketStart) {
            return null;
        }
        
        String arrayName = part.substring(0, bracketStart);
        String indexStr = part.substring(bracketStart + 1, bracketEnd);
        
        Integer index;
        try {
            index = Integer.valueOf(indexStr);
        } catch (Exception e) {
            return null;
        }
        
        Object arrayObj = null;
        if (current instanceof Map<String, Object>) {
            arrayObj = ((Map<String, Object>) current).get(arrayName);
        }
        
        if (arrayObj instanceof List<Object>) {
            List<Object> arr = (List<Object>) arrayObj;
            if (index >= 0 && index < arr.size()) {
                return arr.get(index);
            }
        }
        
        return null;
    }
    
    /**
     * Get typed value from Map based on data type
     * OPTIMIZED: Work with Map directly
     */
    private static Object getTypedValueFromMap(
            Map<String, Object> dataMap, 
            InboundForm_MappingConfig.FieldMapping mapping) {
        
            Object value = getValueFromMap(dataMap, mapping.jsonPath);

             // Payment Method fallback: use provider when kind is blank
            if (mapping.targetField == 'Payment_Method__c' && isBlankValue(value)) {
                Object provider = getValueFromMap(dataMap, 'provider');
                if (!isBlankValue(provider)) {
                    value = provider;
                }
            }   

        if (value == null) {
            return null;
        }
        
        switch on mapping.dataType {
            when STRING_TYPE {
                return String.valueOf(value);
            }
            when CSV_STRING_LIST {
                return convertToCsvString(value);
            }
            when INTEGER_TYPE {
                return convertToInteger(value);
            }
            when DECIMAL_TYPE {
                return convertToDecimal(value);
            }
            when BOOLEAN_TYPE {
                return convertToBoolean(value);
            }
            when BOOLEAN_YES_NO {
                Boolean boolVal = convertToBoolean(value);
                if (boolVal == null) return null;
                return boolVal ? mapping.booleanTrueValue : mapping.booleanFalseValue;
            }
            when CURRENCY_TYPE {
                return convertToCurrency(value);
            }
            when DATE_TYPE {
                return convertToDate(value);
            }
            when DATETIME_TYPE {
                return convertToDateTime(value);
            }
            when else {
                return String.valueOf(value);
            }
        }
    }

    private static Boolean isBlankValue(Object v) {
        return v == null || String.isBlank(String.valueOf(v));
    }     
    /**
     * Convert a list-like JSON value to comma-separated text.
     */
    private static String convertToCsvString(Object value) {
        if (value == null) {
            return null;
        }

        if (value instanceof List<Object>) {
            List<String> parts = new List<String>();
            for (Object item : (List<Object>) value) {
                if (item != null) {
                    String text = String.valueOf(item).trim();
                    if (String.isNotBlank(text)) {
                        parts.add(text);
                    }
                }
            }
            return parts.isEmpty() ? null : String.join(parts, ',');
        }

        String singleValue = String.valueOf(value).trim();
        return String.isNotBlank(singleValue) ? singleValue : null;
    }
    
    /**
     * Convert value to Integer
     */
    private static Integer convertToInteger(Object value) {
        if (value == null) return null;
        if (value instanceof Integer) return (Integer) value;
        if (value instanceof Decimal) return ((Decimal) value).intValue();
        if (value instanceof Long) return ((Long) value).intValue();
        if (value instanceof String) {
            try {
                return Integer.valueOf((String) value);
            } catch (Exception e) {
                return null;
            }
        }
        return null;
    }
    
    /**
     * Convert value to Decimal
     */
    private static Decimal convertToDecimal(Object value) {
        if (value == null) return null;
        if (value instanceof Decimal) return (Decimal) value;
        if (value instanceof Integer) return Decimal.valueOf((Integer) value);
        if (value instanceof Long) return Decimal.valueOf((Long) value);
        if (value instanceof Double) return Decimal.valueOf((Double) value);
        if (value instanceof String) {
            try {
                return Decimal.valueOf((String) value);
            } catch (Exception e) {
                return null;
            }
        }
        return null;
    }
    
    /**
     * Convert value to Boolean
     */
    private static Boolean convertToBoolean(Object value) {
        if (value == null) return null;
        if (value instanceof Boolean) return (Boolean) value;
        if (value instanceof String) {
            String strVal = ((String) value).toLowerCase().trim();
            if (strVal == 'true' || strVal == 'yes' || strVal == '1') return true;
            if (strVal == 'false' || strVal == 'no' || strVal == '0') return false;
        }
        return null;
    }

    /**
     * Convert value to Currency (Decimal)
     */
    private static Decimal convertToCurrency(Object value) {
        if (value == null) return null;
        if (value instanceof Decimal) return (Decimal)value;
        if (value instanceof Double) return Decimal.valueOf((Double)value);
        if (value instanceof Integer) return Decimal.valueOf((Integer)value);

        String strValue = String.valueOf(value).trim();

        if (String.isBlank(strValue)) return null;
        strValue = strValue.replaceAll('[£$€]','').replace(',','').trim();
        try {
            return Decimal.valueOf((String) strValue);
        } catch (Exception e) {
            return null;
        }
    }
    
    /**
     * Convert value to Date
     */
    private static Date convertToDate(Object value) {
        if (value == null) return null;
        String strValue = String.valueOf(value);
        if (String.isBlank(strValue)) return null;
        
        try {
            // Handle ISO datetime format (take date portion)
            if (strValue.length() >= 10) {
                String datePart = strValue.substring(0, 10);
                // Handle both YYYY-MM-DD and YYYY/MM/DD
                datePart = datePart.replace('/', '-');
                return Date.valueOf(datePart);
            }
            return Date.valueOf(strValue);
        } catch (Exception e) {
            Logger.error('Failed to parse date: ' + strValue + '. Error: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.convertToDate');
            Logger.saveLog();
            System.debug(LoggingLevel.WARN, 'Failed to parse date: ' + strValue);
            return null;
        }
    }
    
    /**
     * Convert value to DateTime
     */
    private static DateTime convertToDateTime(Object value) {
        if (value == null) return null;
        String strValue = String.valueOf(value);
        if (String.isBlank(strValue)) return null;
        
        try {
            // Normalize ISO 8601 format
            String normalized = strValue.replace('T', ' ');
            
            // Remove timezone indicator
            normalized = normalized.replace('Z', '');
            
            // Handle timezone offsets like +00:00 or -05:00
            Integer plusIdx = normalized.lastIndexOf('+');
            Integer minusIdx = normalized.lastIndexOf('-');
            // Only consider minus after the date portion (position > 10)
            if (plusIdx > 10) {
                normalized = normalized.substring(0, plusIdx);
            } else if (minusIdx > 10) {
                normalized = normalized.substring(0, minusIdx);
            }
            
            // Remove milliseconds if present (e.g., .000, .123456)
            Integer dotIdx = normalized.indexOf('.');
            if (dotIdx > 0) {
                normalized = normalized.substring(0, dotIdx);
            }
            
            // Trim any whitespace
            normalized = normalized.trim();
            
            return DateTime.valueOfGmt(normalized);
        } catch (Exception e) {
            Logger.error('Failed to parse datetime: ' + strValue + '. Error: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.convertToDateTime');
            Logger.saveLog();
            System.debug(LoggingLevel.WARN, 'Failed to parse datetime: ' + strValue);
            return null;
        }
    }
    
    /**
     * Convert default value string to appropriate type
     */
    private static Object convertDefault(String defaultValue, 
                                          InboundForm_MappingConfig.DataType dataType) {
        if (String.isBlank(defaultValue)) return null;
        
        try {
            switch on dataType {
                when INTEGER_TYPE {
                    return Integer.valueOf(defaultValue);
                }
                when DECIMAL_TYPE {
                    return Decimal.valueOf(defaultValue);
                }
                when BOOLEAN_TYPE {
                    return Boolean.valueOf(defaultValue);
                }
                when DATE_TYPE {
                    return Date.valueOf(defaultValue);
                }
                when else {
                    return defaultValue;
                }
            }
        } catch (Exception e) {
            Logger.error('Failed to convert default value: ' + defaultValue + ' for type: ' + dataType + '. Error: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.convertDefault');
            Logger.saveLog();
            return defaultValue;
        }
    }
    
    // ========================================================================
    // COMMIT LOGIC - Consolidated DML
    // REFACTORED: Reduced DML statements by grouping all records by SObject type
    // ========================================================================
    
    /**
     * Commit all records with consolidated DML operations
     * REFACTORED: Now performs minimum DML statements by grouping records by SObject type
     */
    private static void commitAllRecords(Map<Id, ProcessingResult> results) {
        // Group results by form type
        Map<String, List<ProcessingResult>> byFormType = new Map<String, List<ProcessingResult>>();
        
        for (ProcessingResult result : results.values()) {
            if (!result.success || String.isBlank(result.formType)) continue;
            
            if (!byFormType.containsKey(result.formType)) {
                byFormType.put(result.formType, new List<ProcessingResult>());
            }
            byFormType.get(result.formType).add(result);
        }
        
        // Process each form type
        for (String formType : byFormType.keySet()) {
            commitFormTypeRecordsConsolidated(formType, byFormType.get(formType));
        }
    }
    
    /**
     * Commit records for a single form type with consolidated DML
     * REFACTORED: Minimizes DML operations while maintaining proper ordering
     */
    private static void commitFormTypeRecordsConsolidated(String formType, List<ProcessingResult> results) {
        InboundForm_MappingConfig.FormTypeConfig config = 
            InboundForm_ConfigRegistry.getConfig(formType);

        if (config == null) return;
        
        // Step 1: Insert all primary records (single DML)
        List<SObject> allPrimaryRecords = new List<SObject>();
        List<ProcessingResult> primaryRecordOwners = new List<ProcessingResult>();
        for (ProcessingResult result : results) {
            if (result.createdRecords.containsKey(config.primaryObject)) {
                for (SObject primaryRecord : result.createdRecords.get(config.primaryObject)) {
                    allPrimaryRecords.add(primaryRecord);
                    primaryRecordOwners.add(result);
                }
            }
        }

        // Step 0.5: Where the config declares a match field, recognise payloads
        // that belong to a primary record already in Salesforce. Those records
        // are given the existing Id and taken out of the insert, so a second
        // payload for the same application updates one record rather than
        // creating another.
        List<SObject> primaryRecordsToInsert =
            applyExistingPrimaryMatches(config, allPrimaryRecords, primaryRecordOwners);

        if (!primaryRecordsToInsert.isEmpty()) {
            List<ProcessingResult> insertOwners = new List<ProcessingResult>();
            for (Integer i = 0; i < allPrimaryRecords.size(); i++) {
                if (allPrimaryRecords[i].Id == null) {
                    insertOwners.add(primaryRecordOwners[i]);
                }
            }

            Database.SaveResult[] saveResults = Database.insert(primaryRecordsToInsert, false);
            logDmlErrors(saveResults, config.primaryObject);

            for (Integer i = 0; i < saveResults.size(); i++) {
                if (saveResults[i].isSuccess()) {
                    continue;
                }

                ProcessingResult owner = insertOwners[i];
                owner.addError(
                    'Failed to create ' + config.primaryObject + ' record: ' +
                    formatDmlErrors(saveResults[i].getErrors())
                );
            }
        }

        // Build inbound to primary map for linking child records
        Map<Id, Id> inboundToPrimaryMap = buildInboundToPrimaryMap(allPrimaryRecords, config);

        // Step 1.5: Call afterPrimaryInsert handler for each result
        // This allows handlers to create records that need the primary record ID (e.g., Related_Case__c)
        IFormHandler handler = getHandler(config);
        if (handler != null) {
            for (ProcessingResult result : results) {
                if (!result.success) continue;
                
                Id primaryId = inboundToPrimaryMap.get(result.inboundRequestId);
                if (primaryId == null
                        && result.createdRecords.containsKey(config.primaryObject)
                        && !result.createdRecords.get(config.primaryObject).isEmpty()) {
                    primaryId = result.createdRecords.get(config.primaryObject)[0].Id;
                }
                if (primaryId != null && result.parser != null) {
                    try {
                        handler.afterPrimaryInsert(result.parser, primaryId, result);
                    } catch (Exception e) {
                        Logger.error('After-primary-insert handler error: ' + e.getMessage());
                        Logger.setScenario('InboundForm_Processor.afterPrimaryInsert');
                        Logger.saveLog();
                        result.addWarning('After-primary-insert handler error: ' + e.getMessage());
                        System.debug(LoggingLevel.WARN, 'After-primary-insert handler error: ' + e.getMessage());
                    }
                }
            }
        }
        
        // Step 1.6: Insert all postPrimaryRecords (records created by afterPrimaryInsert)
        Map<String, List<SObject>> allPostPrimaryByObject = new Map<String, List<SObject>>();
        Map<String, List<ProcessingResult>> postPrimaryOwnersByObject =
            new Map<String, List<ProcessingResult>>();
        for (ProcessingResult result : results) {
            if (!result.success) continue;
            
            for (String objectType : result.postPrimaryRecords.keySet()) {
                if (!allPostPrimaryByObject.containsKey(objectType)) {
                    allPostPrimaryByObject.put(objectType, new List<SObject>());
                    postPrimaryOwnersByObject.put(objectType, new List<ProcessingResult>());
                }

                for (SObject record : result.postPrimaryRecords.get(objectType)) {
                    allPostPrimaryByObject.get(objectType).add(record);
                    postPrimaryOwnersByObject.get(objectType).add(result);
                }
            }
        }
        
        for (String objectType : allPostPrimaryByObject.keySet()) {
            List<SObject> recordsToInsert = allPostPrimaryByObject.get(objectType);
            if (!recordsToInsert.isEmpty()) {
                Database.SaveResult[] saveResults = Database.insert(recordsToInsert, false);
                logDmlErrors(saveResults, objectType);

                List<ProcessingResult> owners = postPrimaryOwnersByObject.get(objectType);
                for (Integer i = 0; i < saveResults.size(); i++) {
                    if (saveResults[i].isSuccess()) {
                        continue;
                    }

                    owners[i].addWarning(
                        'Failed to create ' + objectType + ' record: ' +
                        formatDmlErrors(saveResults[i].getErrors())
                    );
                }
            }
        }
        
        // Step 2: Build insertion order for collections based on dependencies
        List<List<InboundForm_MappingConfig.CollectionConfig>> collectionLevels = 
            buildCollectionInsertionLevels(config);
        
        // Step 3: Insert collections level by level
        // Each level contains collections that can be inserted together
        // (collections in the same level don't depend on each other)
        Map<String, Map<String, Id>> allLinkMaps = new Map<String, Map<String, Id>>();
        Set<String> collectionsUsedAsParents = new Set<String>();
        for (InboundForm_MappingConfig.CollectionConfig coll : config.collections) {
            if (String.isNotBlank(coll.parentCollection)) {
                collectionsUsedAsParents.add(coll.parentCollection);
            }
        }
        
        // Track all inserted records by object type for afterAllInserts hook
        Map<String, List<SObject>> allInsertedByObject = new Map<String, List<SObject>>();
        
        for (List<InboundForm_MappingConfig.CollectionConfig> level : collectionLevels) {
            // Group all records at this level by target object for consolidated DML
            Map<String, List<SObject>> recordsByObject = new Map<String, List<SObject>>();
            Map<String, List<ProcessingResult>> ownersByObject =
                new Map<String, List<ProcessingResult>>();
            Map<String, List<SObject>> recordsByCollection = new Map<String, List<SObject>>();
            Map<String, List<ProcessingResult>> ownersByCollection = new Map<String, List<ProcessingResult>>();
            Map<String, InboundForm_MappingConfig.CollectionConfig> configByCollection =
                new Map<String, InboundForm_MappingConfig.CollectionConfig>();
            
            for (InboundForm_MappingConfig.CollectionConfig collConfig : level) {
                CollectionGatherResult gathered = gatherCollectionRecords(
                    collConfig, results, inboundToPrimaryMap, allLinkMaps);
                
                if (!gathered.records.isEmpty()) {
                    String targetObj = collConfig.targetObject;
                    if (!recordsByObject.containsKey(targetObj)) {
                        recordsByObject.put(targetObj, new List<SObject>());
                        ownersByObject.put(targetObj, new List<ProcessingResult>());
                    }
                    recordsByObject.get(targetObj).addAll(gathered.records);
                    ownersByObject.get(targetObj).addAll(gathered.owners);

                    recordsByCollection.put(collConfig.collectionName, gathered.records);
                    ownersByCollection.put(collConfig.collectionName, gathered.owners);
                    configByCollection.put(collConfig.collectionName, collConfig);
                }
            }
            
            // Consolidated DML per object type at this level
            for (String objectType : recordsByObject.keySet()) {
                List<SObject> recordsToInsert = recordsByObject.get(objectType);
                if (!recordsToInsert.isEmpty()) {
                    Database.SaveResult[] saveResults = Database.insert(recordsToInsert, false);
                    logDmlErrors(saveResults, objectType);

                    List<ProcessingResult> owners = ownersByObject.get(objectType);
                    for (Integer i = 0; i < saveResults.size(); i++) {
                        if (saveResults[i].isSuccess()) {
                            continue;
                        }

                        owners[i].addWarning(
                            'Failed to create ' + objectType + ' record: ' +
                            formatDmlErrors(saveResults[i].getErrors())
                        );
                    }
                    
                    // Track inserted records for afterAllInserts
                    if (!allInsertedByObject.containsKey(objectType)) {
                        allInsertedByObject.put(objectType, new List<SObject>());
                    }
                    allInsertedByObject.get(objectType).addAll(recordsToInsert);
                }
            }

            // Update link maps for next level's parent-child linking per collection.
            for (String collectionName : recordsByCollection.keySet()) {
                InboundForm_MappingConfig.CollectionConfig collConfig =
                    configByCollection.get(collectionName);
                if (collConfig != null
                        && collectionsUsedAsParents.contains(collectionName)
                        && String.isNotBlank(collConfig.parentLinkSfField)) {
                    Map<String, Id> linkMap = buildLinkMapFromRecords(
                        recordsByCollection.get(collectionName),
                        collConfig.parentLinkSfField,
                        ownersByCollection.get(collectionName)
                    );
                    allLinkMaps.put(collectionName, linkMap);
                }
            }
        }
        
        // Step 4: Call afterAllInserts handler for post-insert processing (e.g., setting DNO__c on Case)
        if (handler != null && !allInsertedByObject.isEmpty()) {
            for (ProcessingResult result : results) {
                if (!result.success) continue;
                
                Id primaryId = inboundToPrimaryMap.get(result.inboundRequestId);
                if (primaryId == null
                        && result.createdRecords.containsKey(config.primaryObject)
                        && !result.createdRecords.get(config.primaryObject).isEmpty()) {
                    primaryId = result.createdRecords.get(config.primaryObject)[0].Id;
                }

                if (primaryId != null) {
                    try {
                        // Filter inserted records to only those belonging to this result's primary record
                        Map<String, List<SObject>> resultInsertedRecords = 
                            filterRecordsByPrimaryId(allInsertedByObject, primaryId, config);
                        handler.afterAllInserts(primaryId, resultInsertedRecords);
                    } catch (Exception e) {
                        System.debug(LoggingLevel.WARN, 'After-all-inserts handler error: ' + e.getMessage());
                        Logger.error('After-all-inserts handler error: ' + e.getMessage());
                        Logger.setScenario('InboundForm_Processor.afterAllInserts');
                        Logger.saveLog();
                        result.addWarning('After-all-inserts handler error: ' + e.getMessage());
                    }
                }
            }
        }
    }
    
    /**
     * Filter inserted records to only those belonging to a specific primary record
     */
    private static Map<String, List<SObject>> filterRecordsByPrimaryId(
            Map<String, List<SObject>> allRecords, 
            Id primaryId,
            InboundForm_MappingConfig.FormTypeConfig config) {
        
        Map<String, List<SObject>> filtered = new Map<String, List<SObject>>();
        
        // Build a map of object type to parent lookup field
        Map<String, String> objectToParentField = new Map<String, String>();
        for (InboundForm_MappingConfig.CollectionConfig coll : config.collections) {
            if (String.isBlank(coll.parentCollection)) {
                // Direct child of primary - use parentLookupField
                objectToParentField.put(coll.targetObject, coll.parentLookupField);
            }
        }
        
        for (String objectType : allRecords.keySet()) {
            String parentField = objectToParentField.get(objectType);
            if (String.isBlank(parentField)) continue;
            
            List<SObject> filteredList = new List<SObject>();
            for (SObject rec : allRecords.get(objectType)) {
                Object parentIdObj = rec.get(parentField);
                if (parentIdObj != null && (Id)parentIdObj == primaryId) {
                    filteredList.add(rec);
                }
            }
            
            if (!filteredList.isEmpty()) {
                filtered.put(objectType, filteredList);
            }
        }
        
        return filtered;
    }
    
    /**
     * Build collection insertion levels based on dependencies
     * Collections in the same level can be inserted in a single batch
     */
    private static List<List<InboundForm_MappingConfig.CollectionConfig>> buildCollectionInsertionLevels(
            InboundForm_MappingConfig.FormTypeConfig config) {
        
        List<List<InboundForm_MappingConfig.CollectionConfig>> levels = 
            new List<List<InboundForm_MappingConfig.CollectionConfig>>();
        
        // Separate collections by whether they have parent collection dependencies
        List<InboundForm_MappingConfig.CollectionConfig> noDependency = 
            new List<InboundForm_MappingConfig.CollectionConfig>();
        Map<String, List<InboundForm_MappingConfig.CollectionConfig>> byParent = 
            new Map<String, List<InboundForm_MappingConfig.CollectionConfig>>();
        
        for (InboundForm_MappingConfig.CollectionConfig coll : config.collections) {
            if (String.isBlank(coll.parentCollection)) {
                noDependency.add(coll);
            } else {
                if (!byParent.containsKey(coll.parentCollection)) {
                    byParent.put(coll.parentCollection, new List<InboundForm_MappingConfig.CollectionConfig>());
                }
                byParent.get(coll.parentCollection).add(coll);
            }
        }
        
        // Sort each group by processing order
        noDependency.sort();
        
        // Level 0: Collections with no parent collection dependency (link to primary)
        if (!noDependency.isEmpty()) {
            levels.add(noDependency);
        }
        
        // Subsequent levels: Collections that depend on previous level
        Set<String> processedCollections = new Set<String>();
        for (InboundForm_MappingConfig.CollectionConfig coll : noDependency) {
            processedCollections.add(coll.collectionName);
        }
        
        // Keep adding levels until all collections are processed
        Integer maxIterations = 10; // Safety limit
        Integer iteration = 0;
        while (iteration < maxIterations) {
            List<InboundForm_MappingConfig.CollectionConfig> nextLevel = 
                new List<InboundForm_MappingConfig.CollectionConfig>();
            
            for (String parentName : byParent.keySet()) {
                if (processedCollections.contains(parentName)) {
                    for (InboundForm_MappingConfig.CollectionConfig child : byParent.get(parentName)) {
                        if (!processedCollections.contains(child.collectionName)) {
                            nextLevel.add(child);
                        }
                    }
                }
            }
            
            if (nextLevel.isEmpty()) {
                break;
            }
            
            nextLevel.sort();
            levels.add(nextLevel);
            
            for (InboundForm_MappingConfig.CollectionConfig coll : nextLevel) {
                processedCollections.add(coll.collectionName);
            }
            
            iteration++;
        }
        
        return levels;
    }
    
    /**
     * Recognise payloads whose primary record already exists and merge into it
     * instead of inserting a second one.
     *
     * A CPO application, for example, arrives as two payloads - a DRAFT at
     * pre-submission and a SUBMITTED one later - both carrying the same
     * desnzRef. Both must land on one Case.
     *
     * Only blank fields on the existing record are filled. A later payload
     * never overwrites a value that is already there, whether it came from an
     * earlier payload or from a caseworker. The matched Id is written back onto
     * the in-memory record so every downstream step - the afterPrimaryInsert
     * hook and all child linking - works against the existing record without
     * knowing a merge happened.
     *
     * Returns the records that still need inserting. Configs with no match
     * field behave exactly as before.
     */
    private static List<SObject> applyExistingPrimaryMatches(
            InboundForm_MappingConfig.FormTypeConfig config,
            List<SObject> allPrimaryRecords,
            List<ProcessingResult> owners) {

        List<SObject> toInsert = new List<SObject>();

        if (String.isBlank(config.matchField) || allPrimaryRecords.isEmpty()) {
            toInsert.addAll(allPrimaryRecords);
            return toInsert;
        }

        try {
            // Collect the keys this batch is carrying.
            Set<String> matchKeys = new Set<String>();
            for (SObject record : allPrimaryRecords) {
                Object keyValue = record.get(config.matchField);
                if (keyValue != null && String.isNotBlank(String.valueOf(keyValue))) {
                    matchKeys.add(String.valueOf(keyValue));
                }
            }

            if (matchKeys.isEmpty()) {
                toInsert.addAll(allPrimaryRecords);
                return toInsert;
            }

            // Read back every field this config could write, so we can tell
            // which ones are already populated.
            Set<String> mergeableFields = getMergeableFields(config);
            Map<String, SObject> existingByKey =
                queryExistingPrimaryRecords(config, matchKeys, mergeableFields);

            if (existingByKey.isEmpty()) {
                toInsert.addAll(allPrimaryRecords);
                return toInsert;
            }

            List<SObject> toUpdate = new List<SObject>();

            for (Integer i = 0; i < allPrimaryRecords.size(); i++) {
                SObject record = allPrimaryRecords[i];
                Object keyValue = record.get(config.matchField);
                String key = keyValue == null ? null : String.valueOf(keyValue);

                SObject existing = String.isBlank(key) ? null : existingByKey.get(key);
                if (existing == null) {
                    toInsert.add(record);
                    continue;
                }

                SObject merged = buildBlankFillUpdate(
                    config, record, existing, mergeableFields);
                if (merged != null) {
                    toUpdate.add(merged);
                }

                // Point the in-memory record at the existing row so children
                // link to it, and tell the handler this was a merge.
                record.put('Id', existing.Id);
                owners[i].mergedIntoExisting = true;
            }

            if (!toUpdate.isEmpty()) {
                Database.SaveResult[] updateResults = Database.update(toUpdate, false);
                logDmlErrors(updateResults, config.primaryObject);
            }

        } catch (Exception e) {
            // Matching must never lose a payload. Fall back to inserting
            // everything and let the normal error handling take over.
            Logger.error('Error matching existing ' + config.primaryObject +
                ' records: ' + e.getMessage());
            Logger.setScenario('InboundForm_Processor.applyExistingPrimaryMatches');
            Logger.saveLog();

            toInsert.clear();
            for (SObject record : allPrimaryRecords) {
                if (record.Id == null) {
                    toInsert.add(record);
                }
            }
        }

        return toInsert;
    }

    /**
     * Every field on the primary object this config is able to populate.
     */
    private static Set<String> getMergeableFields(
            InboundForm_MappingConfig.FormTypeConfig config) {

        Set<String> fields = new Set<String>();

        for (InboundForm_MappingConfig.FieldMapping mapping : config.fieldMappings) {
            if (String.isNotBlank(mapping.targetField)) {
                fields.add(mapping.targetField);
            }
        }
        if (String.isNotBlank(config.applicationIdField)) {
            fields.add(config.applicationIdField);
        }
        if (String.isNotBlank(config.statusField)) {
            fields.add(config.statusField);
        }

        // The match field itself is never rewritten.
        fields.remove(config.matchField);

        return fields;
    }

    private static Map<String, SObject> queryExistingPrimaryRecords(
            InboundForm_MappingConfig.FormTypeConfig config,
            Set<String> matchKeys,
            Set<String> mergeableFields) {

        Map<String, SObject> existingByKey = new Map<String, SObject>();

        // Only query fields that actually exist on the object.
        Map<String, Schema.SObjectField> fieldMap = getFieldMap(config.primaryObject);
        if (fieldMap == null) {
            return existingByKey;
        }

        Set<String> selectFields = new Set<String>{ 'Id', config.matchField };
        for (String field : mergeableFields) {
            if (fieldMap.containsKey(field.toLowerCase())) {
                selectFields.add(field);
            }
        }

        String soql =
            'SELECT ' + String.join(new List<String>(selectFields), ', ') +
            ' FROM ' + String.escapeSingleQuotes(config.primaryObject) +
            ' WHERE ' + String.escapeSingleQuotes(config.matchField) + ' IN :matchKeys';

        // Keep the earliest record if a key somehow has more than one, so the
        // result is stable rather than dependent on query order.
        soql += ' ORDER BY CreatedDate ASC';

        for (SObject record : Database.query(soql)) {
            Object keyValue = record.get(config.matchField);
            if (keyValue == null) {
                continue;
            }
            String key = String.valueOf(keyValue);
            if (!existingByKey.containsKey(key)) {
                existingByKey.put(key, record);
            }
        }

        return existingByKey;
    }

    /**
     * Build an update carrying only the fields the incoming payload can fill
     * that are blank on the existing record. Returns null when there is
     * nothing to change.
     */
    private static SObject buildBlankFillUpdate(
            InboundForm_MappingConfig.FormTypeConfig config,
            SObject incoming,
            SObject existing,
            Set<String> mergeableFields) {

        Map<String, Schema.SObjectField> fieldMap = getFieldMap(config.primaryObject);
        if (fieldMap == null) {
            return null;
        }

        SObject mergeRecord = createSObjectInstance(config.primaryObject);
        if (mergeRecord == null) {
            return null;
        }
        mergeRecord.put('Id', existing.Id);

        Boolean hasChange = false;

        for (String field : mergeableFields) {
            if (!fieldMap.containsKey(field.toLowerCase())) {
                continue;
            }

            Object incomingValue;
            Object existingValue;
            try {
                incomingValue = incoming.get(field);
                existingValue = existing.get(field);
            } catch (Exception e) {
                continue;
            }

            if (incomingValue == null) {
                continue;
            }
            if (incomingValue instanceof String &&
                    String.isBlank((String) incomingValue)) {
                continue;
            }

            // Already carrying something real - leave it alone.
            if (!isEffectivelyBlank(existingValue, fieldMap.get(field.toLowerCase()))) {
                continue;
            }

            mergeRecord.put(field, incomingValue);
            hasChange = true;
        }

        return hasChange ? mergeRecord : null;
    }

    /**
     * Whether a field on the existing record still counts as empty.
     *
     * Null and blank obviously do. So does a value that is only there because
     * the field carries a default - Case__c.Applicant_Reference__c defaults to
     * "-", so a Case created by a payload that had no applicant reference
     * looks populated when nothing was ever supplied. Treating that as empty
     * lets a later payload put the real reference in, which is the point of
     * the merge, while a value a person or an earlier payload actually chose
     * is still left alone.
     */
    private static Boolean isEffectivelyBlank(Object value, Schema.SObjectField field) {
        if (value == null) {
            return true;
        }
        if (!(value instanceof String)) {
            return false;
        }

        String text = (String) value;
        if (String.isBlank(text)) {
            return true;
        }

        String defaultLiteral = getDefaultLiteral(field);
        return defaultLiteral != null && defaultLiteral == text;
    }

    private static Map<Schema.SObjectField, String> defaultLiteralCache =
        new Map<Schema.SObjectField, String>();

    /**
     * The field's default when it is a plain quoted literal such as '-'.
     * Anything more involved than that is not second-guessed.
     */
    private static String getDefaultLiteral(Schema.SObjectField field) {
        if (field == null) {
            return null;
        }
        if (defaultLiteralCache.containsKey(field)) {
            return defaultLiteralCache.get(field);
        }

        String literal = null;
        String formula = field.getDescribe().getDefaultValueFormula();

        if (String.isNotBlank(formula)) {
            String trimmed = formula.trim();
            if (trimmed.length() >= 2 &&
                    trimmed.startsWith('\'') && trimmed.endsWith('\'')) {
                literal = trimmed.substring(1, trimmed.length() - 1);
            }
        }

        defaultLiteralCache.put(field, literal);
        return literal;
    }

    // Field names are already lower-cased by fields.getMap(), but describe
    // calls are not free, so the result is cached per object for the
    // transaction.
    private static Map<String, Map<String, Schema.SObjectField>> fieldMapCache =
        new Map<String, Map<String, Schema.SObjectField>>();

    private static Map<String, Schema.SObjectField> getFieldMap(String objectName) {
        if (fieldMapCache.containsKey(objectName)) {
            return fieldMapCache.get(objectName);
        }

        Schema.SObjectType sObjType = sObjectTypeCache.get(objectName);
        Map<String, Schema.SObjectField> fields =
            sObjType == null ? null : sObjType.getDescribe().fields.getMap();

        fieldMapCache.put(objectName, fields);
        return fields;
    }

    private static Map<Id, Id> buildInboundToPrimaryMap(
            List<SObject> primaryRecords,
            InboundForm_MappingConfig.FormTypeConfig config) {
        
        Map<Id, Id> inboundToPrimaryMap = new Map<Id, Id>();
        
        for (SObject rec : primaryRecords) {
            if (rec.Id != null && String.isNotBlank(config.inboundRequestLookupField)) {
                Object inboundIdObj = rec.get(config.inboundRequestLookupField);
                Id inboundId = inboundIdObj != null ? (Id) inboundIdObj : null;
                if (inboundId != null) {
                    inboundToPrimaryMap.put(inboundId, rec.Id);
                }
            }
        }
        
        return inboundToPrimaryMap;
    }
    
    /**
     * Build link map from inserted records for parent-child linking
     */
    private static Map<String, Id> buildLinkMapFromRecords(
            List<SObject> records,
            String linkField,
            List<ProcessingResult> owners) 
    {
        Map<String, Id> linkMap = new Map<String, Id>();
        
        for (Integer i = 0; i < records.size(); i++) {
            SObject rec = records[i];
            
            if (rec.Id != null && String.isNotBlank(linkField)) {
                Object linkObj = rec.get(linkField);

                String linkValue = linkObj != null ? String.valueOf(linkObj) : null;
                if (String.isNotBlank(linkValue)) 
                {
                    String uniqueKey = String.valueOf(owners[i].inboundRequestId) + ':' + linkValue;
                    linkMap.put(uniqueKey, rec.Id);
                }
            }
        }
        return linkMap;
    }
    
    private static CollectionGatherResult gatherCollectionRecords(
            InboundForm_MappingConfig.CollectionConfig collConfig,
            List<ProcessingResult> results,
            Map<Id, Id> inboundToPrimaryMap,
            Map<String, Map<String, Id>> allLinkMaps) {

        CollectionGatherResult gathered = new CollectionGatherResult();
        List<SObject> recordsToInsert = gathered.records;
        
        // Get parent link map if this collection links to another collection
        Map<String, Id> parentLinkMap = new Map<String, Id>();
        if (String.isNotBlank(collConfig.parentCollection)) {
            parentLinkMap = allLinkMaps.containsKey(collConfig.parentCollection) 
                ? allLinkMaps.get(collConfig.parentCollection) 
                : new Map<String, Id>();
        }
        
        for (ProcessingResult result : results) {
            if (!result.success) continue;

            // This payload landed on a primary record that already exists, and
            // this collection is one more than one payload carries. Creating it
            // again would duplicate a child that is already there, so the
            // handler back-fills the existing one instead.
            if (collConfig.skipOnMerge == true && result.mergedIntoExisting == true) {
                continue;
            }

            Id primaryId = inboundToPrimaryMap.get(result.inboundRequestId);
            List<SObject> records = result.collectionRecords.get(collConfig.collectionName);
            if (records == null) continue;
            
            for (SObject record : records) {
                if (String.isNotBlank(collConfig.parentCollection)) {
                    // Link to parent collection
                    Object linkObj = record.get(collConfig.childLinkSfField);
                    String linkValue = linkObj != null ? String.valueOf(linkObj) : null;
                    String uniqueKey = String.valueOf(result.inboundRequestId) + ':' + linkValue;
                    Id parentId = parentLinkMap.get(uniqueKey);
                    if (parentId != null && String.isNotBlank(collConfig.parentLookupField)) {
                        record.put(collConfig.parentLookupField, parentId);
                    }
                } else if (primaryId != null && String.isNotBlank(collConfig.parentLookupField)) {
                    // Link to primary record
                    record.put(collConfig.parentLookupField, primaryId);
                }
                recordsToInsert.add(record);
                gathered.owners.add(result);
            }
        }

        return gathered;
    }

    private static String formatDmlErrors(Database.Error[] errors) {
        List<String> details = new List<String>();
        for (Database.Error err : errors) {
            details.add(err.getMessage() + ' [Fields: ' + err.getFields() + ']');
        }
        return String.join(details, '; ');
    }
    
    private static void logDmlErrors(Database.SaveResult[] results, String objectName) {
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                for (Database.Error err : results[i].getErrors()) {
                    System.debug(LoggingLevel.ERROR, 
                        'DML Error on ' + objectName + ': ' + err.getMessage() + 
                        ' [Fields: ' + err.getFields() + ']');
                    Logger.error('DML Error on ' + objectName + ': ' + err.getMessage() + 
                        ' [Fields: ' + err.getFields() + ']');
                    Logger.setScenario('InboundForm_Processor.logDmlErrors');
                    Logger.saveLog();
                }
            }
        }
    }
    
    // ========================================================================
    // HELPER METHODS
    // ========================================================================
    
    private static SObject createSObjectInstance(String objectType) {
        Schema.SObjectType sObjType = sObjectTypeCache.get(objectType);
        return sObjType?.newSObject();
    }
    
    private static Id getRecordTypeId(String objectName, String developerName) {
        Map<String, Id> rtMap = recordTypeCache.get(objectName);
        return rtMap?.get(developerName);
    }
    
    private static void applyRecordType(
            SObject record, 
            InboundForm_MappingConfig.CollectionConfig config) {
        
        if (String.isNotBlank(config.targetRecordType)) {
            Id rtId = getRecordTypeId(config.targetObject, config.targetRecordType);
            if (rtId != null) {
                record.put('RecordTypeId', rtId);
            }
        }
    }
    
    // ========================================================================
    // STATUS UPDATE - Via Queueable
    // ========================================================================
    
    private static void queueStatusUpdates(Map<Id, ProcessingResult> results) {
        List<InboundForm_StatusUpdateQueueable.StatusUpdateData> statusUpdates = 
            new List<InboundForm_StatusUpdateQueueable.StatusUpdateData>();
        
        for (Id reqId : results.keySet()) {
            ProcessingResult result = results.get(reqId);
            
            // Determine status based on success and warnings
            String status;
            String errorText;
            
            if (!result.success) {
                status = 'Failed';
                errorText = truncateErrors(result.errors, MAX_ERROR_LOG_LENGTH);
            } else if (result.hasWarnings()) {
                status = 'Partial Success';
                errorText = truncateErrors(result.warnings, MAX_ERROR_LOG_LENGTH);
            } else {
                status = 'Processed';
                errorText = null;
            }
            
            statusUpdates.add(new InboundForm_StatusUpdateQueueable.StatusUpdateData(
                reqId,
                status,
                errorText
            ));
        }
        
        if (!statusUpdates.isEmpty()) {
            try {
                Id jobId = System.enqueueJob(new InboundForm_StatusUpdateQueueable(statusUpdates));
                // logging is handled in the queueable class, but we can log the enqueueing here
                Logger.info('Enqueued status update job: ' + jobId + 
                    ' for ' + statusUpdates.size() + ' records');
                Logger.saveLog();
                System.debug(LoggingLevel.INFO, 'Enqueued status update job: ' + jobId + 
                    ' for ' + statusUpdates.size() + ' records');
            } catch (Exception e) {
                Logger.error('Failed to enqueue status update job: ' + e.getMessage());
                Logger.setScenario('InboundForm_Processor.queueStatusUpdates');
                Logger.saveLog();
                System.debug(LoggingLevel.ERROR, 'Failed to enqueue status update job: ' + e.getMessage());
            }
        }
    }
    
    /**
     * Truncate errors while preserving first and last errors for better diagnostics
     */
    private static String truncateErrors(List<String> errors, Integer maxLength) {
        String joined = String.join(errors, '\n');
        if (joined.length() <= maxLength) {
            return joined;
        }
        
        // Keep first and last portions
        Integer halfLength = (maxLength - 50) / 2;
        return joined.left(halfLength) + '\n\n... [TRUNCATED ' + 
            (joined.length() - maxLength) + ' chars] ...\n\n' + joined.right(halfLength);
    }
    
    // ========================================================================
    // INNER CLASSES
    // ========================================================================

    private class CollectionGatherResult {
        public List<SObject> records = new List<SObject>();
        public List<ProcessingResult> owners = new List<ProcessingResult>();
    }
    
    /**
     * Processing result for a single request
     */
    public class ProcessingResult {
        public Id inboundRequestId { get; set; }
        public String formType { get; set; }
        public InboundForm_MappingConfig.FormTypeConfig formConfig { get; set; }
        public Boolean success { get; set; }
        public List<String> errors { get; set; }
        public List<String> warnings { get; set; }
        public Map<String, List<SObject>> createdRecords { get; set; }
        public Map<String, List<SObject>> collectionRecords { get; set; }
        // Records to insert after primary record is inserted (for lookups requiring parent ID)
        public Map<String, List<SObject>> postPrimaryRecords { get; set; }
        // Parser instance for use in afterPrimaryInsert hook
        public InboundForm_JSONParser parser { get; set; }
        // True when the primary record was matched to one already in Salesforce
        // rather than inserted, so this payload is a second one for the same
        // application. Handlers use it to decide what to back-fill.
        public Boolean mergedIntoExisting { get; set; }

        public ProcessingResult(Id reqId) {
            this.inboundRequestId = reqId;
            this.success = true;
            this.mergedIntoExisting = false;
            this.errors = new List<String>();
            this.warnings = new List<String>();
            this.createdRecords = new Map<String, List<SObject>>();
            this.collectionRecords = new Map<String, List<SObject>>();
            this.postPrimaryRecords = new Map<String, List<SObject>>();
        }
        
        public void addError(String error) {
            this.errors.add(error);
            this.success = false;
        }
        
        public void addWarning(String warning) {
            this.warnings.add(warning);
        }
        
        public Boolean hasWarnings() {
            return !this.warnings.isEmpty();
        }
        
        public void addRecords(String objectType, List<SObject> records) {
            if (!createdRecords.containsKey(objectType)) {
                createdRecords.put(objectType, new List<SObject>());
            }
            createdRecords.get(objectType).addAll(records);
        }
        
        public void addPostPrimaryRecords(String objectType, List<SObject> records) {
            if (!postPrimaryRecords.containsKey(objectType)) {
                postPrimaryRecords.put(objectType, new List<SObject>());
            }
            postPrimaryRecords.get(objectType).addAll(records);
        }
    }
    
    /**
     * Interface for custom form handlers
     */
    public interface IFormHandler {
        List<String> validate(InboundForm_JSONParser parser);
        void afterBuild(InboundForm_JSONParser parser, Map<String, List<SObject>> records);
        void afterPrimaryInsert(InboundForm_JSONParser parser, Id primaryRecordId, ProcessingResult result);
        void afterAllInserts(Id primaryRecordId, Map<String, List<SObject>> insertedRecords);
    }
    
    /**
     * Clear all static caches (useful for testing)
     */
    @TestVisible
    private static void clearAllCaches() {
        sObjectTypeCache.clear();
        recordTypeCache.clear();
        handlerCache.clear();
        schemaCacheInitialized = false;
    }
}