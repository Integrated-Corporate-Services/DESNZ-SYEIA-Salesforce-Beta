/**
 * CPO form type configuration. Defines the JSON paths and field mappings for
 * Compulsory Purchase Order applications received from the Applicant Portal.
 *
 * Every CPO child object has Case__c as a required master-detail, so each
 * collection below is linked directly to the Case. The secondary lookups
 * (CPO_Inspection_Location__c.Address__c and .Record_Notices__c,
 * CPO_Newspaper_Notice_Publication__c.Record_Notices__c and
 * CPO_Newspaper_Publication_Document__c.Newspaper_Publication__c) are wired up
 * by InboundForm_CPOHandler once the records have IDs.
 */
public class InboundForm_CPOConfig {

    public static final String FORM_TYPE = 'CPO';
    public static final String CASE_TYPE = 'Compulsory Purchase Order';
    public static final String RECORD_TYPE = 'Compulsory_Purchase_Order';

    // The payload carries no party ids we can join on, so Party__c and
    // Address__c are linked through these constant keys (same approach as NWL).
    public static final String ORGANISATION_LINK_KEY = 'CPO_ORGANISATION';
    public static final String CONTACT_LINK_KEY = 'CPO_CONTACT';

    public static final String STATUS_APPLICATION_RECEIVED = 'Application Received';
    public static final String STATUS_PRE_APPLICATION = 'Pre-application';

    /**
     * Get the complete CPO configuration.
     */
    public static InboundForm_MappingConfig.FormTypeConfig getConfig() {
        try {
            InboundForm_MappingConfig.FormTypeConfig config =
                new InboundForm_MappingConfig.FormTypeConfig()
                    .setFormType(FORM_TYPE)
                    .setDescription('Compulsory Purchase Order')
                    .setPrimaryObject('Case__c')
                    .setPrimaryRecordType(RECORD_TYPE)
                    .setApplicationIdField('AWS_Application_Id__c')
                    .setApplicationIdJsonPath('applicationId')
                    .setNameJsonPath('desnzRef')
                    // A CPO application arrives as two payloads - a DRAFT at
                    // pre-submission and a SUBMITTED one later - both carrying
                    // the same desnzRef. Matching on the field desnzRef is
                    // mapped to means the second payload lands on the Case the
                    // first one created rather than making a second Case.
                    .setMatchField('Name')
                    .setStatusField('Status__c')
                    .setDefaultStatus(STATUS_APPLICATION_RECEIVED)
                    .setHandlerClass(InboundForm_CPOHandler.class);

            addCaseFieldMappings(config);
            addCollectionConfigs(config);

            return config;
        } catch (Exception e) {
            Logger.error('Error building CPO form configuration: ' + e.getMessage());
            Logger.setScenario('InboundForm_CPOConfig.getConfig');
            Logger.saveLog();
            throw e;
        }
    }

    // ========================================================================
    // CASE FIELD MAPPINGS
    // ========================================================================

    private static void addCaseFieldMappings(InboundForm_MappingConfig.FormTypeConfig config) {

        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'desnzRef',
            'Name'
        ));

        // Only the SUBMITTED payload carries submittedAt, which is what this
        // field means - a Case still at Pre-application has no application
        // date yet. The DRAFT payload's occurredAt is the meeting date and is
        // mapped to Pre_Application_Date__c in InboundForm_CPOHandler instead.
        config.addFieldMapping(InboundForm_MappingConfig.dateField(
            'submittedAt',
            'Date_of_Application__c'
        ));

        // ----- Project Overview -----
        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.projectOverview.projectName',
            'Project_name__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.projectOverview.projectSummary',
            'Project_Description__c'
        ));

        // ----- Order Details -----
        // Also written to CPO_Order_Details__c below. The Case copy is what
        // the Project Information section of the CPO case page reads, the
        // same way the newspaper publication dates are copied onto the Case
        // in InboundForm_CPOHandler.
        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.orderDetails.orderName',
            'Order_Title__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.orderDetails.purpose',
            'Order_Purpose__c'
        ));

        // ----- Applicant Details -----
        // The two payloads name the applicant organisation differently: the
        // SUBMITTED one uses applicantName, the DRAFT one organisationName and
        // leaves applicantName null. Both are mapped because a null value is
        // skipped rather than written, so whichever the payload carries wins
        // and the other is a no-op.
        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.applicantDetails.applicantName',
            'DNO_Name__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.applicantDetails.organisationName',
            'DNO_Name__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.applicantDetails.operatorRef',
            'Applicant_Reference__c'
        ));

        // ----- Pre-application -----
        // Carried on the DRAFT payload. Answer__c on the child object is a
        // restricted picklist and so is Pre_Application_Meeting_Status__c, so
        // the answer itself is translated in InboundForm_CPOHandler.
        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.preSubmissionMeeting.reason',
            'Pre_Application_Meeting_Reason__c'
        ));

        // ----- Public Notices -----
        // Also written to CPO_Record_Notices__c below, for the same reason as
        // the order details above: the Public Notices section of the CPO case
        // page shows these as Case fields.
        config.addFieldMapping(InboundForm_MappingConfig.stringField(
            'sections.recordNotices.orderMapsUrl',
            'Public_Notice_Website_URL__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.dateField(
            'sections.recordNotices.siteNotice.mostRecentDisplayedOn',
            'Site_Notice_Date__c'
        ));

        config.addFieldMapping(InboundForm_MappingConfig.dateField(
            'sections.recordNotices.statementOfService.lastPersonServedOn',
            'Statement_of_Service_Date__c'
        ));
    }

    // ========================================================================
    // COLLECTION CONFIGURATIONS
    // ========================================================================

    private static void addCollectionConfigs(InboundForm_MappingConfig.FormTypeConfig config) {
        config.addCollection(getApplicantConfig());
        config.addCollection(getApplicantContactConfig());
        config.addCollection(getApplicantAddressConfig());
        config.addCollection(getOrderDetailsConfig());
        config.addCollection(getRecordNoticesConfig());
        config.addCollection(getInspectionAddressConfig());
        config.addCollection(getInspectionLocationConfig());
        config.addCollection(getNewspaperPublicationConfig());
        config.addCollection(getPreSubmissionMeetingConfig());
    }

    // ----- Applicant organisation (Party__c) -----
    private static InboundForm_MappingConfig.CollectionConfig getApplicantConfig() {
        InboundForm_MappingConfig.CollectionConfig applicants =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('Applicants')
                .setJsonPath('sections.applicantDetails')
                .setTargetObject('Party__c')
                .setTargetRecordType('Organisation')
                .setParentLookupField('Case__c')
                .setParentLinkSfField('Application_Party_Id__c')
                .setProcessingOrder(19)
                // Both payloads describe the applicant, so the second must not
                // create a second organisation. InboundForm_CPOHandler fills
                // any blanks on the one that is already there.
                .setSkipOnMerge(true);

        applicants.addFieldMapping(InboundForm_MappingConfig.stringField('applicantName', 'Name'));
        applicants.addFieldMapping(
            InboundForm_MappingConfig.stringField('organisationName', 'Name'));
        applicants.addFieldMapping(
            InboundForm_MappingConfig.stringField('applicantName', 'Organisation__c'));
        applicants.addFieldMapping(
            InboundForm_MappingConfig.stringField('organisationName', 'Organisation__c'));
        applicants.addFieldMapping(InboundForm_MappingConfig.stringField('email', 'Email__c'));
        applicants.addFieldMapping(InboundForm_MappingConfig.stringField('phone', 'Phone__c'));
        applicants.addFieldMapping(InboundForm_MappingConfig.csvStringListField(
            'additionalContacts',
            'Additional_Contact_Email_Addresses__c'
        ));
        applicants.addFieldMapping(
            InboundForm_MappingConfig.defaultValue('DNO', 'Party_Type__c'));
        applicants.addFieldMapping(InboundForm_MappingConfig.defaultValue(
            ORGANISATION_LINK_KEY,
            'Application_Party_Id__c'
        ));

        return applicants;
    }

    // ----- Applicant contact person (Party__c) -----
    private static InboundForm_MappingConfig.CollectionConfig getApplicantContactConfig() {
        InboundForm_MappingConfig.CollectionConfig contacts =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('ApplicantContacts')
                .setJsonPath('sections.applicantDetails')
                .setTargetObject('Party__c')
                .setTargetRecordType('Individual')
                .setParentLookupField('Case__c')
                .setProcessingOrder(23)
                .setSkipOnMerge(true);

        // The SUBMITTED payload carries the contact flat on applicantDetails;
        // the DRAFT payload nests it under "contact". Both shapes are mapped -
        // nulls are skipped, so only the one the payload actually carries is
        // written.
        contacts.addFieldMapping(
            InboundForm_MappingConfig.stringField('applicantContactName', 'Name'));
        contacts.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.name', 'Name'));
        contacts.addFieldMapping(InboundForm_MappingConfig.stringField('email', 'Email__c'));
        contacts.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.email', 'Email__c'));
        contacts.addFieldMapping(InboundForm_MappingConfig.stringField('phone', 'Phone__c'));
        contacts.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.phone', 'Phone__c'));
        contacts.addFieldMapping(
            InboundForm_MappingConfig.stringField('contactPersonId', 'Person_Identification__c'));
        contacts.addFieldMapping(
            InboundForm_MappingConfig.defaultValue('Representative', 'Party_Type__c'));
        contacts.addFieldMapping(InboundForm_MappingConfig.defaultValue(
            CONTACT_LINK_KEY,
            'Application_Party_Id__c'
        ));

        return contacts;
    }

    // ----- Applicant address (Address__c, hung off the organisation) -----
    private static InboundForm_MappingConfig.CollectionConfig getApplicantAddressConfig() {
        InboundForm_MappingConfig.CollectionConfig addresses =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('ApplicantAddresses')
                .setJsonPath('sections.applicantDetails')
                .setTargetObject('Address__c')
                .setParentLookupField('Party__c')
                .setParentCollection('Applicants')
                .setParentLinkSfField('Application_Party_Id__c')
                .setChildLinkSfField('Application_Party_Identification__c')
                .setProcessingOrder(29)
                .setSkipOnMerge(true);

        // Two spellings again. The SUBMITTED payload puts the applicant address
        // on applicantDetails as addressLine1/city; the DRAFT payload puts the
        // same address under contact as line1/townCity. Mapping both keeps one
        // Address__c whichever payload arrives first.
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.addressLine1', 'Address_Line1__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.address.line1', 'Address_Line1__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.addressLine2', 'Address_Line_2__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.address.line2', 'Address_Line_2__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.city', 'Town_City__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.address.townCity', 'Town_City__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.county', 'County__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.address.county', 'County__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.postcode', 'Postcode__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('contact.address.postcode', 'Postcode__c'));
        addresses.addFieldMapping(InboundForm_MappingConfig.defaultValue(
            ORGANISATION_LINK_KEY,
            'Application_Party_Identification__c'
        ));

        return addresses;
    }

    // ----- Order details (one per case) -----
    private static InboundForm_MappingConfig.CollectionConfig getOrderDetailsConfig() {
        InboundForm_MappingConfig.CollectionConfig orderDetails =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoOrderDetails')
                .setJsonPath('sections.orderDetails')
                .setTargetObject('CPO_Order_Details__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(40);

        orderDetails.addFieldMapping(
            InboundForm_MappingConfig.stringField('orderName', 'Order_Name__c'));
        orderDetails.addFieldMapping(
            InboundForm_MappingConfig.stringField('purpose', 'Purpose__c'));

        return orderDetails;
    }

    // ----- Record notices (one per case) -----
    private static InboundForm_MappingConfig.CollectionConfig getRecordNoticesConfig() {
        InboundForm_MappingConfig.CollectionConfig recordNotices =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoRecordNotices')
                .setJsonPath('sections.recordNotices')
                .setTargetObject('CPO_Record_Notices__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(45);

        recordNotices.addFieldMapping(
            InboundForm_MappingConfig.stringField('orderMapsUrl', 'Order_Maps_URL__c'));
        recordNotices.addFieldMapping(InboundForm_MappingConfig.dateField(
            'siteNotice.mostRecentDisplayedOn',
            'Site_Notice_Date__c'
        ));
        recordNotices.addFieldMapping(InboundForm_MappingConfig.dateField(
            'statementOfService.lastPersonServedOn',
            'Statement_of_Service_Date__c'
        ));

        return recordNotices;
    }

    // ----- Inspection addresses (the Address__c records the locations point at) -----
    private static InboundForm_MappingConfig.CollectionConfig getInspectionAddressConfig() {
        InboundForm_MappingConfig.CollectionConfig addresses =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoInspectionAddresses')
                .setJsonPath('sections.recordNotices.inspectionAddresses')
                .setTargetObject('Address__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(50);

        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.line1', 'Address_Line1__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.line2', 'Address_Line_2__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.townCity', 'Town_City__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.county', 'County__c'));
        addresses.addFieldMapping(
            InboundForm_MappingConfig.stringField('address.postcode', 'Postcode__c'));
        // Carries the display order so the handler can pair each address with
        // its CPO_Inspection_Location__c record.
        addresses.addFieldMapping(InboundForm_MappingConfig.stringField(
            'displayOrder',
            'Application_Party_Identification__c'
        ));

        return addresses;
    }

    // ----- Inspection locations -----
    private static InboundForm_MappingConfig.CollectionConfig getInspectionLocationConfig() {
        InboundForm_MappingConfig.CollectionConfig locations =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoInspectionLocations')
                .setJsonPath('sections.recordNotices.inspectionAddresses')
                .setTargetObject('CPO_Inspection_Location__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(55);

        locations.addFieldMapping(
            InboundForm_MappingConfig.integerField('displayOrder', 'Display_Order__c'));
        locations.addFieldMapping(
            InboundForm_MappingConfig.dateField('availableFrom', 'Available_From__c'));

        return locations;
    }

    // ----- Newspaper notice publications -----
    private static InboundForm_MappingConfig.CollectionConfig getNewspaperPublicationConfig() {
        InboundForm_MappingConfig.CollectionConfig publications =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoNewspaperPublications')
                .setJsonPath('sections.recordNotices.newspaperPublications')
                .setTargetObject('CPO_Newspaper_Notice_Publication__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(60);

        publications.addFieldMapping(InboundForm_MappingConfig.integerField(
            'publicationNumber',
            'Publication_Number__c'
        ));
        publications.addFieldMapping(
            InboundForm_MappingConfig.dateField('publishedOn', 'Published_On__c'));
        publications.addFieldMapping(InboundForm_MappingConfig.stringField(
            'documents.documentId',
            'Source_Publication_Id__c'
        ));

        return publications;
    }

    // ----- Pre-submission meeting (one per case) -----
    private static InboundForm_MappingConfig.CollectionConfig getPreSubmissionMeetingConfig() {
        InboundForm_MappingConfig.CollectionConfig meetings =
            new InboundForm_MappingConfig.CollectionConfig()
                .setCollectionName('CpoPreSubmissionMeeting')
                .setJsonPath('sections.preSubmissionMeeting')
                .setTargetObject('CPO_Pre_Submission_Meeting__c')
                .setParentLookupField('Case__c')
                .setProcessingOrder(70)
                // Both payloads carry preSubmissionMeeting, so only the first
                // creates the record.
                .setSkipOnMerge(true);

        // Answer__c is a restricted picklist and the payload sends kebab-case
        // values, so it is translated in InboundForm_CPOHandler.afterBuild.
        meetings.addFieldMapping(
            InboundForm_MappingConfig.stringField('reason', 'Reason__c'));

        return meetings;
    }
}
