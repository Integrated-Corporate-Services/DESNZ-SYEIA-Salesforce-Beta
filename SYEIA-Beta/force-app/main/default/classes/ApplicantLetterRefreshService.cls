/**
 * SYEIA-2483: keeps unsent applicant letters in step with the current applicant after an AWS reassignment.
 *
 * Applies only to letters generated after release, from templates with an active Letter_Refresh_Setting__mdt
 * record (NW06 Acknowledgement Letter - Applicant for the proof of concept). Historical files are never regenerated
 * and manually uploaded versions are never overwritten (see isTracked).
 *
 *  1. Generation completes (DocumentGenerationProcess trigger): the output version is stamped Draft with its
 *     template, template version, merge data and the time the merge data was captured.
 *  2. Reassignment (InboundForm_Processor): the applicant parties are stamped Applicant_Reassigned_On__c in the
 *     existing update, and Applicant_Letters_Refresh__e is published after a successful commit. Letters whose
 *     merge data predates the stamp are blocked from sending straight away, even if the event never runs.
 *  3. Event subscriber (runs as the DocGen-enabled user in PlatformEventSubscriberConfig): unsent Draft letters
 *     are regenerated with the same template version and only the applicant merge fields replaced.
 *  4. Refresh completes: the output is added as a new version of the same file (Draft); the previous version
 *     becomes Superseded. Only the latest refresh requested for a letter is applied.
 *
 * Sent letters (Letter_Status__c = Sent, or the document or version recorded on Email_Tracking__c) are never
 * changed. Runs without sharing because files belong to their creators and the subscriber runs as one user.
 */
public without sharing class ApplicantLetterRefreshService {
    public static final String STATUS_DRAFT = 'Draft';
    public static final String STATUS_SENT = 'Sent';
    public static final String STATUS_REFRESHING = 'Refreshing';
    public static final String STATUS_REFRESH_FAILED = 'Refresh failed';
    public static final String STATUS_NEEDS_REVIEW = 'Needs review';
    public static final String STATUS_SUPERSEDED = 'Superseded';
    public static final Set<String> SEND_BLOCKED_STATUSES = new Set<String>{
        STATUS_REFRESHING,
        STATUS_REFRESH_FAILED,
        STATUS_NEEDS_REVIEW,
        STATUS_SUPERSEDED
    };
    public static final String NOTIFICATION_TYPE = 'Letter_Refresh_Notification';
    public static final String REASON_FOR_CHANGE = 'Applicant details updated after reassignment';
    private static final String SCENARIO = 'ApplicantLetterRefreshService';
    private static final String CASE_SOURCE = 'Case.';
    private static final String DNO_ADDRESS_SOURCE = 'DnoAddress.';
    private static final Pattern FIELD_PATH = Pattern.compile('^[A-Za-z0-9_.]+$');

    @TestVisible
    private static List<Letter_Refresh_Setting__mdt> settingsOverride;
    @TestVisible
    private static Map<String, String> templateNameByVersionIdOverride;
    @TestVisible
    private static List<String> notifiedCaseIds = new List<String>();
    @TestVisible
    private static Set<Id> publishedCaseIds = new Set<Id>();

    // ---------------------------------------------------------------------------------------------------
    // 2. Reassignment
    // ---------------------------------------------------------------------------------------------------

    /** Publishes one event for the reassigned cases. Publish After Commit: nothing is sent if the reassignment rolls back. */
    public static void publishForCases(Set<Id> caseIds) {
        if (caseIds == null || caseIds.isEmpty()) {
            return;
        }
        Database.SaveResult result = EventBus.publish(
            new Applicant_Letters_Refresh__e(Case_Ids__c = String.join(new List<Id>(caseIds), ','))
        );
        if (result.isSuccess()) {
            publishedCaseIds.addAll(caseIds);
        } else {
            // Letters stay blocked from sending through Applicant_Reassigned_On__c; they are just not regenerated
            logError('Applicant letter refresh event not published for cases ' + caseIds + ': ' + result.getErrors());
        }
    }

    // ---------------------------------------------------------------------------------------------------
    // 3. Event subscriber
    // ---------------------------------------------------------------------------------------------------

    public static void refreshForEvents(List<Applicant_Letters_Refresh__e> events) {
        Set<Id> caseIds = new Set<Id>();
        for (Applicant_Letters_Refresh__e event : events) {
            for (String value : String.isBlank(event.Case_Ids__c) ? new List<String>() : event.Case_Ids__c.split(',')) {
                if (String.isNotBlank(value)) {
                    caseIds.add(Id.valueOf(value.trim()));
                }
            }
        }
        refreshCases(caseIds);
    }

    public static void refreshCases(Set<Id> caseIds) {
        if (caseIds.isEmpty() || activeSettings().isEmpty()) {
            return;
        }
        Map<Id, Id> caseIdByDocumentId = new Map<Id, Id>();
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :caseIds
        ]) {
            caseIdByDocumentId.put(link.ContentDocumentId, link.LinkedEntityId);
        }
        refreshDocuments(caseIdByDocumentId);
    }

    /** Regenerates each unsent, outdated Draft letter. Safe to call repeatedly: current letters are skipped. */
    @TestVisible
    private static void refreshDocuments(Map<Id, Id> caseIdByDocumentId) {
        if (caseIdByDocumentId.isEmpty()) {
            return;
        }
        Map<String, Letter_Refresh_Setting__mdt> settings = activeSettings();
        Set<Id> caseIds = new Set<Id>(caseIdByDocumentId.values());
        Map<Id, List<ContentVersion>> versionsByDocument = versionsByDocument(caseIdByDocumentId.keySet());
        Set<Id> sentDocumentIds = sentDocumentIds(caseIds);
        Map<Id, Datetime> reassignedOnByCase = reassignedOnByCase(caseIds);
        Map<Id, DocumentGenerationProcess> pendingById = pendingRefreshes(versionsByDocument);

        List<ContentVersion> toRefresh = new List<ContentVersion>();
        List<ContentVersion> toFlag = new List<ContentVersion>();
        Set<Id> casesToNotify = new Set<Id>();

        for (Id documentId : versionsByDocument.keySet()) {
            Id caseId = caseIdByDocumentId.get(documentId);
            List<ContentVersion> versions = versionsByDocument.get(documentId);
            ContentVersion tracked = latestTracked(versions);
            Datetime reassignedOn = reassignedOnByCase.get(caseId);
            if (
                tracked == null ||
                !settings.containsKey(tracked.Letter_Template__c) ||
                isSent(versions, documentId, sentDocumentIds) ||
                reassignedOn == null ||
                !isOutdated(tracked, reassignedOn, pendingById)
            ) {
                continue;
            }
            ContentVersion latest = latestVersion(versions);
            if (latest.Id != tracked.Id) {
                // A newer, manually uploaded version must not be overwritten; it is blocked until reviewed
                if (latest.Letter_Status__c != STATUS_NEEDS_REVIEW) {
                    toFlag.add(
                        new ContentVersion(
                            Id = latest.Id,
                            Letter_Status__c = STATUS_NEEDS_REVIEW,
                            Letter_Template__c = tracked.Letter_Template__c
                        )
                    );
                    casesToNotify.add(caseId);
                }
            } else if (
                tracked.Letter_Status__c == STATUS_NEEDS_REVIEW ||
                tracked.Letter_Status__c == STATUS_SUPERSEDED
            ) {
                continue;
            } else {
                toRefresh.add(tracked);
            }
        }

        update toFlag;
        startRefresh(toRefresh, caseIdByDocumentId, settings, casesToNotify);
        notifyCaseOfficers(casesToNotify);
    }

    // A Refreshing letter whose pending refresh started after the latest reassignment is already being refreshed
    private static Boolean isOutdated(
        ContentVersion tracked,
        Datetime reassignedOn,
        Map<Id, DocumentGenerationProcess> pendingById
    ) {
        if (tracked.Letter_Status__c == STATUS_REFRESHING && tracked.Pending_Regeneration_Id__c != null) {
            DocumentGenerationProcess pending = pendingById.get(tracked.Pending_Regeneration_Id__c);
            return pending == null || pending.CreatedDate < reassignedOn;
        }
        return tracked.Letter_Data_Captured_At__c == null || tracked.Letter_Data_Captured_At__c < reassignedOn;
    }

    private static void startRefresh(
        List<ContentVersion> letters,
        Map<Id, Id> caseIdByDocumentId,
        Map<String, Letter_Refresh_Setting__mdt> settings,
        Set<Id> casesToNotify
    ) {
        if (letters.isEmpty()) {
            return;
        }
        Set<Id> caseIds = new Set<Id>();
        for (ContentVersion letter : letters) {
            caseIds.add(caseIdByDocumentId.get(letter.ContentDocumentId));
        }
        ApplicantValues values = new ApplicantValues(caseIds, settings.values());

        List<DocumentGenerationProcess> processes = new List<DocumentGenerationProcess>();
        List<ContentVersion> refreshed = new List<ContentVersion>();
        List<ContentVersion> failed = new List<ContentVersion>();
        for (ContentVersion letter : letters) {
            Id caseId = caseIdByDocumentId.get(letter.ContentDocumentId);
            try {
                DocGen_DocumentGenerationWrapper.DocumentGenerationRequest request = new DocGen_DocumentGenerationWrapper.DocumentGenerationRequest();
                request.templateContentVersionId = letter.Letter_Template_Version_Id__c;
                request.documentTitle = letter.Title;
                request.referenceObject = caseId;
                request.tokenData = values.refresh(
                    letter.Letter_Token_Data__c,
                    settings.get(letter.Letter_Template__c),
                    caseId
                );
                DocumentGenerationProcess process = DocGen_DocumentGenerationWrapper.buildProcess(request);
                process.Regenerates_Content_Document_Id__c = letter.ContentDocumentId;
                processes.add(process);
                refreshed.add(letter);
            } catch (Exception e) {
                logError(
                    'Letter ' + letter.ContentDocumentId + ' could not be prepared for refresh: ' + e.getMessage()
                );
                failed.add(new ContentVersion(Id = letter.Id, Letter_Status__c = STATUS_REFRESH_FAILED));
                casesToNotify.add(caseId);
            }
        }

        List<ContentVersion> updates = new List<ContentVersion>(failed);
        Database.SaveResult[] results = Database.insert(processes, false);
        for (Integer i = 0; i < results.size(); i++) {
            ContentVersion letter = refreshed[i];
            if (results[i].isSuccess()) {
                updates.add(
                    new ContentVersion(
                        Id = letter.Id,
                        Letter_Status__c = STATUS_REFRESHING,
                        Pending_Regeneration_Id__c = results[i].getId()
                    )
                );
            } else {
                // For example the running user has no DocGen access (PlatformEventSubscriberConfig not set)
                logError('Letter ' + letter.ContentDocumentId + ' refresh not started: ' + results[i].getErrors());
                updates.add(new ContentVersion(Id = letter.Id, Letter_Status__c = STATUS_REFRESH_FAILED));
                casesToNotify.add(caseIdByDocumentId.get(letter.ContentDocumentId));
            }
        }
        update updates;
    }

    // ---------------------------------------------------------------------------------------------------
    // 1 and 4. Generation completed (DocumentGenerationProcess after update)
    // ---------------------------------------------------------------------------------------------------

    public static void handleGenerationUpdates(List<DocumentGenerationProcess> processes, Map<Id, SObject> oldMap) {
        List<DocumentGenerationProcess> generated = new List<DocumentGenerationProcess>();
        List<DocumentGenerationProcess> refreshed = new List<DocumentGenerationProcess>();
        List<DocumentGenerationProcess> refreshFailed = new List<DocumentGenerationProcess>();
        for (DocumentGenerationProcess process : processes) {
            DocumentGenerationProcess old = (DocumentGenerationProcess) oldMap.get(process.Id);
            if (process.Status == old.Status) {
                continue;
            }
            Boolean isRefresh = process.Regenerates_Content_Document_Id__c != null;
            if (process.Status == 'Success') {
                (isRefresh ? refreshed : generated).add(process);
            } else if (process.Status == 'Failure' && isRefresh) {
                refreshFailed.add(process);
            }
        }
        if (generated.isEmpty() && refreshed.isEmpty() && refreshFailed.isEmpty()) {
            return;
        }
        // Never block the DocGen service's own update; problems are logged and the letter stays blocked
        try {
            Map<Id, Id> outdated = new Map<Id, Id>();
            outdated.putAll(stampGenerated(generated));
            outdated.putAll(applyRefreshes(refreshed));
            markRefreshFailed(refreshFailed);
            // Merge data captured before a reassignment (generation already in progress, or an event that never ran)
            refreshDocuments(outdated);
        } catch (Exception e) {
            logError('Letter generation update failed: ' + e.getTypeName() + ': ' + e.getMessage());
        }
    }

    /** Stamps first generations of active templates as Draft. Returns caseId by documentId for letters already outdated. */
    private static Map<Id, Id> stampGenerated(List<DocumentGenerationProcess> processes) {
        Map<Id, Id> outdated = new Map<Id, Id>();
        Map<String, Letter_Refresh_Setting__mdt> settings = activeSettings();
        if (processes.isEmpty() || settings.isEmpty()) {
            return outdated;
        }
        Map<Id, String> templateVersionByProcess = new Map<Id, String>();
        for (DocumentGenerationProcess process : processes) {
            templateVersionByProcess.put(process.Id, templateVersionId(process.RequestText));
        }
        Map<String, String> templateNames = templateNamesByVersionId(
            new Set<String>(templateVersionByProcess.values())
        );

        List<ContentVersion> stamps = new List<ContentVersion>();
        Map<Id, Id> caseIdByVersionId = new Map<Id, Id>();
        for (DocumentGenerationProcess process : processes) {
            String templateName = templateNames.get(templateVersionByProcess.get(process.Id));
            Id outputId = outputVersionId(process.ResponseText);
            Id caseId = caseId(process.ReferenceObject);
            if (templateName == null || !settings.containsKey(templateName) || outputId == null || caseId == null) {
                continue;
            }
            stamps.add(
                new ContentVersion(
                    Id = outputId,
                    Letter_Status__c = STATUS_DRAFT,
                    Letter_Template__c = templateName,
                    Letter_Template_Version_Id__c = templateVersionByProcess.get(process.Id),
                    Letter_Token_Data__c = process.TokenData,
                    Letter_Data_Captured_At__c = process.CreatedDate
                )
            );
            caseIdByVersionId.put(outputId, caseId);
        }
        update stamps;

        Map<Id, Datetime> reassignedOnByCase = reassignedOnByCase(new Set<Id>(caseIdByVersionId.values()));
        for (ContentVersion version : [
            SELECT Id, ContentDocumentId, Letter_Data_Captured_At__c
            FROM ContentVersion
            WHERE Id IN :caseIdByVersionId.keySet()
        ]) {
            Id caseId = caseIdByVersionId.get(version.Id);
            Datetime reassignedOn = reassignedOnByCase.get(caseId);
            if (reassignedOn != null && version.Letter_Data_Captured_At__c < reassignedOn) {
                outdated.put(version.ContentDocumentId, caseId);
            }
        }
        return outdated;
    }

    /** Adds each completed refresh as a new version of the original file. Returns letters still outdated. */
    private static Map<Id, Id> applyRefreshes(List<DocumentGenerationProcess> processes) {
        Map<Id, Id> outdated = new Map<Id, Id>();
        if (processes.isEmpty()) {
            return outdated;
        }
        Set<Id> documentIds = new Set<Id>();
        Set<Id> outputIds = new Set<Id>();
        for (DocumentGenerationProcess process : processes) {
            documentIds.add(process.Regenerates_Content_Document_Id__c);
            Id outputId = outputVersionId(process.ResponseText);
            if (outputId != null) {
                outputIds.add(outputId);
            }
        }
        Map<Id, ContentVersion> outputs = new Map<Id, ContentVersion>(
            [SELECT Id, ContentDocumentId, VersionData, PathOnClient FROM ContentVersion WHERE Id IN :outputIds]
        );
        Map<Id, List<ContentVersion>> versionsByDocument = versionsByDocument(documentIds);

        List<ContentVersion> newVersions = new List<ContentVersion>();
        List<ContentVersion> updates = new List<ContentVersion>();
        Set<Id> temporaryDocumentIds = new Set<Id>();
        Map<Id, Id> caseIdByDocumentId = new Map<Id, Id>();
        Set<Id> casesToNotify = new Set<Id>();

        for (DocumentGenerationProcess process : processes) {
            Id documentId = process.Regenerates_Content_Document_Id__c;
            ContentVersion output = outputs.get(outputVersionId(process.ResponseText));
            if (output != null && output.ContentDocumentId != documentId) {
                temporaryDocumentIds.add(output.ContentDocumentId);
            }
            List<ContentVersion> versions = versionsByDocument.get(documentId);
            ContentVersion tracked = versions == null ? null : latestTracked(versions);
            if (output == null || tracked == null || tracked.Pending_Regeneration_Id__c != process.Id) {
                continue; // superseded by a later refresh, or the letter has gone
            }
            Id caseId = caseId(process.ReferenceObject);
            ContentVersion latest = latestVersion(versions);
            if (latest.Id != tracked.Id) {
                // Manually amended while the refresh ran: keep the user's version and block it until reviewed
                updates.add(
                    new ContentVersion(
                        Id = latest.Id,
                        Letter_Status__c = STATUS_NEEDS_REVIEW,
                        Letter_Template__c = tracked.Letter_Template__c
                    )
                );
                updates.add(
                    new ContentVersion(
                        Id = tracked.Id,
                        Letter_Status__c = STATUS_SUPERSEDED,
                        Pending_Regeneration_Id__c = null
                    )
                );
                casesToNotify.add(caseId);
                continue;
            }
            newVersions.add(
                new ContentVersion(
                    ContentDocumentId = documentId,
                    VersionData = output.VersionData,
                    PathOnClient = output.PathOnClient,
                    Title = tracked.Title,
                    ReasonForChange = REASON_FOR_CHANGE,
                    Letter_Status__c = STATUS_DRAFT,
                    Letter_Template__c = tracked.Letter_Template__c,
                    Letter_Template_Version_Id__c = tracked.Letter_Template_Version_Id__c,
                    Letter_Token_Data__c = process.TokenData,
                    Letter_Data_Captured_At__c = process.CreatedDate
                )
            );
            updates.add(
                new ContentVersion(
                    Id = tracked.Id,
                    Letter_Status__c = STATUS_SUPERSEDED,
                    Pending_Regeneration_Id__c = null
                )
            );
            caseIdByDocumentId.put(documentId, caseId);
        }

        update updates;
        insert newVersions;
        if (!temporaryDocumentIds.isEmpty()) {
            delete [SELECT Id FROM ContentDocument WHERE Id IN :temporaryDocumentIds];
        }
        notifyCaseOfficers(casesToNotify);

        // Another reassignment may have happened after this refresh captured its data
        Map<Id, Datetime> reassignedOnByCase = reassignedOnByCase(new Set<Id>(caseIdByDocumentId.values()));
        for (ContentVersion version : newVersions) {
            Id caseId = caseIdByDocumentId.get(version.ContentDocumentId);
            Datetime reassignedOn = reassignedOnByCase.get(caseId);
            if (reassignedOn != null && version.Letter_Data_Captured_At__c < reassignedOn) {
                outdated.put(version.ContentDocumentId, caseId);
            }
        }
        return outdated;
    }

    private static void markRefreshFailed(List<DocumentGenerationProcess> processes) {
        if (processes.isEmpty()) {
            return;
        }
        Map<Id, DocumentGenerationProcess> byId = new Map<Id, DocumentGenerationProcess>(processes);
        Set<String> pendingIds = new Set<String>();
        for (Id processId : byId.keySet()) {
            pendingIds.add(processId);
        }
        List<ContentVersion> updates = new List<ContentVersion>();
        Set<Id> casesToNotify = new Set<Id>();
        for (ContentVersion version : [
            SELECT Id, ContentDocumentId, Pending_Regeneration_Id__c
            FROM ContentVersion
            WHERE Pending_Regeneration_Id__c IN :pendingIds
        ]) {
            DocumentGenerationProcess process = byId.get(version.Pending_Regeneration_Id__c);
            updates.add(
                new ContentVersion(
                    Id = version.Id,
                    Letter_Status__c = STATUS_REFRESH_FAILED,
                    Pending_Regeneration_Id__c = null
                )
            );
            casesToNotify.add(caseId(process.ReferenceObject));
            logError(
                'Letter ' + version.ContentDocumentId + ' refresh failed (DocumentGenerationProcess ' + process.Id + ')'
            );
        }
        update updates;
        notifyCaseOfficers(casesToNotify);
    }

    // ---------------------------------------------------------------------------------------------------
    // Sending (invoked by Screen_NWL_Send_Letter through LetterSendValidator and LetterSentRecorder)
    // ---------------------------------------------------------------------------------------------------

    /** Returns why the selected letters cannot be sent, or null when they can. Untracked (historical) files are not restricted. */
    public static String sendBlockReason(Id caseId, Set<Id> contentVersionIds) {
        if (contentVersionIds == null || contentVersionIds.isEmpty()) {
            return null;
        }
        Map<Id, ContentVersion> selected = new Map<Id, ContentVersion>(
            [SELECT Id, ContentDocumentId, Title FROM ContentVersion WHERE Id IN :contentVersionIds]
        );
        Set<Id> documentIds = new Set<Id>();
        for (ContentVersion version : selected.values()) {
            documentIds.add(version.ContentDocumentId);
        }
        Map<Id, List<ContentVersion>> versionsByDocument = versionsByDocument(documentIds);
        Datetime reassignedOn = reassignedOnByCase(new Set<Id>{ caseId }).get(caseId);

        List<String> blocked = new List<String>();
        for (ContentVersion chosen : selected.values()) {
            List<ContentVersion> versions = versionsByDocument.get(chosen.ContentDocumentId);
            ContentVersion tracked = latestTracked(versions);
            if (tracked == null) {
                continue;
            }
            ContentVersion latest = latestVersion(versions);
            Boolean isBlocked;
            if (chosen.Id != latest.Id) {
                isBlocked = true; // an older version of a tracked letter
            } else if (!isTracked(latest, versions)) {
                // A manual version is fine unless the applicant changed after the letter's data was captured
                isBlocked = reassignedOn != null && capturedBefore(tracked, reassignedOn);
            } else {
                isBlocked =
                    SEND_BLOCKED_STATUSES.contains(latest.Letter_Status__c) ||
                    (reassignedOn != null && capturedBefore(latest, reassignedOn));
            }
            if (isBlocked) {
                blocked.add(chosen.Title);
            }
        }
        if (blocked.isEmpty()) {
            return null;
        }
        return 'The applicant has changed or this letter is being updated, so it cannot be sent: ' +
            String.join(blocked, ', ') +
            '. Wait for the letter to be updated, or generate it again, then send the latest version.';
    }

    /** Records the sent document and version ids on the tracking record and marks tracked letters Sent. */
    public static void recordSent(Id emailTrackingId, Set<Id> contentVersionIds) {
        if (emailTrackingId == null || contentVersionIds == null || contentVersionIds.isEmpty()) {
            return;
        }
        List<String> documentIds = new List<String>();
        List<ContentVersion> sent = new List<ContentVersion>();
        for (ContentVersion version : [
            SELECT Id, ContentDocumentId, Letter_Status__c
            FROM ContentVersion
            WHERE Id IN :contentVersionIds
        ]) {
            documentIds.add(version.ContentDocumentId);
            if (version.Letter_Status__c != null) {
                sent.add(
                    new ContentVersion(
                        Id = version.Id,
                        Letter_Status__c = STATUS_SENT,
                        Pending_Regeneration_Id__c = null
                    )
                );
            }
        }
        update new Email_Tracking__c(
            Id = emailTrackingId,
            Sent_Content_Version_Ids__c = String.join(new List<Id>(contentVersionIds), ','),
            Sent_Content_Document_Ids__c = String.join(documentIds, ',')
        );
        update sent;
    }

    public static Set<Id> parseIds(String value) {
        Set<Id> ids = new Set<Id>();
        if (String.isBlank(value)) {
            return ids;
        }
        for (String part : value.split('[,;\\s]+')) {
            if (String.isNotBlank(part)) {
                ids.add(Id.valueOf(part.trim()));
            }
        }
        return ids;
    }

    // ---------------------------------------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------------------------------------

    private static Map<String, Letter_Refresh_Setting__mdt> activeSettings() {
        List<Letter_Refresh_Setting__mdt> rows = settingsOverride != null
            ? settingsOverride
            : [SELECT Template_Name__c, Applicant_Token_Map__c, Active__c FROM Letter_Refresh_Setting__mdt];
        Map<String, Letter_Refresh_Setting__mdt> settings = new Map<String, Letter_Refresh_Setting__mdt>();
        for (Letter_Refresh_Setting__mdt row : rows) {
            if (row.Active__c && String.isNotBlank(row.Template_Name__c)) {
                settings.put(row.Template_Name__c, row);
            }
        }
        return settings;
    }

    private static Map<Id, List<ContentVersion>> versionsByDocument(Set<Id> documentIds) {
        Map<Id, List<ContentVersion>> result = new Map<Id, List<ContentVersion>>();
        for (ContentVersion version : [
            SELECT
                Id,
                ContentDocumentId,
                IsLatest,
                Title,
                CreatedDate,
                Letter_Status__c,
                Letter_Template__c,
                Letter_Template_Version_Id__c,
                Letter_Token_Data__c,
                Letter_Data_Captured_At__c,
                Pending_Regeneration_Id__c
            FROM ContentVersion
            WHERE ContentDocumentId IN :documentIds
            ORDER BY CreatedDate DESC, Id DESC
        ]) {
            if (!result.containsKey(version.ContentDocumentId)) {
                result.put(version.ContentDocumentId, new List<ContentVersion>());
            }
            result.get(version.ContentDocumentId).add(version);
        }
        return result;
    }

    // Versions are newest first
    private static ContentVersion latestTracked(List<ContentVersion> versions) {
        for (ContentVersion version : versions) {
            if (isTracked(version, versions)) {
                return version;
            }
        }
        return null;
    }

    /**
     * True for a version this service generated or refreshed. Salesforce copies custom field values onto a new
     * version of a file, so a manual upload carries the previous version's tracking; it is recognised because its
     * Letter_Data_Captured_At__c duplicates an older version's, and is treated as a manual amendment.
     */
    private static Boolean isTracked(ContentVersion version, List<ContentVersion> versions) {
        if (
            version.Letter_Status__c == null ||
            version.Letter_Template__c == null ||
            version.Letter_Token_Data__c == null
        ) {
            return false;
        }
        Boolean isOlder = false;
        for (ContentVersion other : versions) {
            if (isOlder && other.Letter_Data_Captured_At__c == version.Letter_Data_Captured_At__c) {
                return false;
            }
            isOlder = isOlder || other.Id == version.Id;
        }
        return true;
    }

    private static ContentVersion latestVersion(List<ContentVersion> versions) {
        for (ContentVersion version : versions) {
            if (version.IsLatest) {
                return version;
            }
        }
        return versions[0];
    }

    private static Boolean capturedBefore(ContentVersion version, Datetime reassignedOn) {
        return version.Letter_Data_Captured_At__c == null || version.Letter_Data_Captured_At__c < reassignedOn;
    }

    private static Boolean isSent(List<ContentVersion> versions, Id documentId, Set<Id> sentDocumentIds) {
        if (sentDocumentIds.contains(documentId)) {
            return true;
        }
        for (ContentVersion version : versions) {
            if (version.Letter_Status__c == STATUS_SENT) {
                return true;
            }
        }
        return false;
    }

    // Documents recorded as sent on Email_Tracking__c, by document id or by version id
    private static Set<Id> sentDocumentIds(Set<Id> caseIds) {
        Set<Id> documentIds = new Set<Id>();
        Set<Id> versionIds = new Set<Id>();
        for (Email_Tracking__c tracking : [
            SELECT Sent_Content_Document_Ids__c, Sent_Content_Version_Ids__c
            FROM Email_Tracking__c
            WHERE Related_Case__c IN :caseIds
        ]) {
            documentIds.addAll(parseIds(tracking.Sent_Content_Document_Ids__c));
            versionIds.addAll(parseIds(tracking.Sent_Content_Version_Ids__c));
        }
        if (!versionIds.isEmpty()) {
            for (ContentVersion version : [SELECT ContentDocumentId FROM ContentVersion WHERE Id IN :versionIds]) {
                documentIds.add(version.ContentDocumentId);
            }
        }
        return documentIds;
    }

    private static Map<Id, Datetime> reassignedOnByCase(Set<Id> caseIds) {
        Map<Id, Datetime> result = new Map<Id, Datetime>();
        for (Party__c party : [
            SELECT Case__c, Applicant_Reassigned_On__c
            FROM Party__c
            WHERE Case__c IN :caseIds AND Applicant_Reassigned_On__c != NULL
        ]) {
            Datetime current = result.get(party.Case__c);
            if (current == null || party.Applicant_Reassigned_On__c > current) {
                result.put(party.Case__c, party.Applicant_Reassigned_On__c);
            }
        }
        return result;
    }

    private static Map<Id, DocumentGenerationProcess> pendingRefreshes(
        Map<Id, List<ContentVersion>> versionsByDocument
    ) {
        Set<Id> pendingIds = new Set<Id>();
        for (List<ContentVersion> versions : versionsByDocument.values()) {
            for (ContentVersion version : versions) {
                if (version.Pending_Regeneration_Id__c != null) {
                    pendingIds.add(version.Pending_Regeneration_Id__c);
                }
            }
        }
        return pendingIds.isEmpty()
            ? new Map<Id, DocumentGenerationProcess>()
            : new Map<Id, DocumentGenerationProcess>(
                  [SELECT Id, CreatedDate FROM DocumentGenerationProcess WHERE Id IN :pendingIds]
              );
    }

    @TestVisible
    private static String templateVersionId(String requestText) {
        if (String.isBlank(requestText)) {
            return null;
        }
        try {
            Object value = ((Map<String, Object>) JSON.deserializeUntyped(requestText)).get('templateContentVersionId');
            return value == null ? null : String.valueOf(value);
        } catch (Exception e) {
            return null;
        }
    }

    private static Map<String, String> templateNamesByVersionId(Set<String> versionIds) {
        if (templateNameByVersionIdOverride != null) {
            return templateNameByVersionIdOverride;
        }
        Map<String, String> result = new Map<String, String>();
        versionIds.remove(null);
        if (versionIds.isEmpty()) {
            return result;
        }
        Map<Id, String> versionIdByTemplate = new Map<Id, String>();
        for (DocumentTemplateContentDoc doc : [
            SELECT DocumentTemplateId, LatestContentVersionId
            FROM DocumentTemplateContentDoc
            WHERE LatestContentVersionId IN :versionIds
        ]) {
            versionIdByTemplate.put(doc.DocumentTemplateId, doc.LatestContentVersionId);
        }
        for (DocumentTemplate template : [
            SELECT Id, Name
            FROM DocumentTemplate
            WHERE Id IN :versionIdByTemplate.keySet()
        ]) {
            result.put(versionIdByTemplate.get(template.Id), template.Name);
        }
        return result;
    }

    /** ResponseText is the output ContentVersion Id, or JSON with pdfContentVersionId / docContentVersionId. The PDF is preferred. */
    @TestVisible
    private static Id outputVersionId(String responseText) {
        if (String.isBlank(responseText)) {
            return null;
        }
        String value = responseText.trim();
        if (value.startsWith('{')) {
            try {
                Map<String, Object> response = (Map<String, Object>) JSON.deserializeUntyped(value);
                Object id = response.containsKey('pdfContentVersionId')
                    ? response.get('pdfContentVersionId')
                    : response.get('docContentVersionId');
                value = id == null ? null : String.valueOf(id);
            } catch (Exception e) {
                return null;
            }
        }
        try {
            Id id = Id.valueOf(value);
            return id.getSObjectType() == ContentVersion.SObjectType ? id : null;
        } catch (Exception e) {
            return null;
        }
    }

    private static Id caseId(String referenceObject) {
        try {
            Id id = Id.valueOf(referenceObject);
            return id.getSObjectType() == Case__c.SObjectType ? id : null;
        } catch (Exception e) {
            return null;
        }
    }

    /** Bell notification to the case owner (Case Officer); nobody is notified while the case is in a queue. */
    private static void notifyCaseOfficers(Set<Id> caseIds) {
        caseIds.remove(null);
        if (caseIds.isEmpty()) {
            return;
        }
        try {
            List<CustomNotificationType> types = [
                SELECT Id
                FROM CustomNotificationType
                WHERE DeveloperName = :NOTIFICATION_TYPE
                LIMIT 1
            ];
            for (Case__c caseRecord : [
                SELECT Id, Name, OwnerId, Owner.IsActive
                FROM Case__c
                WHERE Id IN :caseIds
            ]) {
                if (caseRecord.OwnerId.getSObjectType() != User.SObjectType || caseRecord.Owner.IsActive != true) {
                    continue;
                }
                notifiedCaseIds.add(caseRecord.Id);
                if (types.isEmpty()) {
                    continue;
                }
                Messaging.CustomNotification notification = new Messaging.CustomNotification();
                notification.setNotificationTypeId(types[0].Id);
                notification.setTitle('Letter needs attention: ' + caseRecord.Name);
                notification.setBody(
                    'The applicant changed after a letter was generated and it could not be updated automatically. ' +
                    'Check the Documents and generate the letter again before sending.'
                );
                notification.setTargetId(caseRecord.Id);
                notification.send(new Set<String>{ caseRecord.OwnerId });
            }
        } catch (Exception e) {
            logError('Letter refresh notification failed: ' + e.getMessage());
        }
    }

    private static void logError(String message) {
        Logger.error(message);
        Logger.setScenario(SCENARIO);
        Logger.saveLog();
    }

    /** Current applicant values for each case, read from the sources in Applicant_Token_Map__c. */
    @TestVisible
    private class ApplicantValues {
        private Map<Id, Case__c> cases = new Map<Id, Case__c>();
        private Map<Id, Address__c> dnoAddressByParty = new Map<Id, Address__c>();

        ApplicantValues(Set<Id> caseIds, List<Letter_Refresh_Setting__mdt> settings) {
            Set<String> caseFields = new Set<String>{ 'Id', 'DNO__c' };
            Set<String> addressFields = new Set<String>{ 'Id', 'Party__c' };
            for (Letter_Refresh_Setting__mdt setting : settings) {
                for (Object source : tokenMap(setting).values()) {
                    String path = String.valueOf(source);
                    if (path.startsWith(CASE_SOURCE)) {
                        caseFields.add(safePath(path.removeStart(CASE_SOURCE)));
                    } else if (path.startsWith(DNO_ADDRESS_SOURCE)) {
                        addressFields.add(safePath(path.removeStart(DNO_ADDRESS_SOURCE)));
                    }
                }
            }
            for (
                Case__c caseRecord : Database.query(
                    'SELECT ' + String.join(new List<String>(caseFields), ', ') + ' FROM Case__c WHERE Id IN :caseIds'
                )
            ) {
                cases.put(caseRecord.Id, caseRecord);
            }
            Set<Id> dnoIds = new Set<Id>();
            for (Case__c caseRecord : cases.values()) {
                if (caseRecord.DNO__c != null) {
                    dnoIds.add(caseRecord.DNO__c);
                }
            }
            if (!dnoIds.isEmpty()) {
                for (
                    Address__c address : Database.query(
                        'SELECT ' +
                            String.join(new List<String>(addressFields), ', ') +
                            ' FROM Address__c WHERE Party__c IN :dnoIds ORDER BY CreatedDate ASC, Id ASC'
                    )
                ) {
                    if (!dnoAddressByParty.containsKey(address.Party__c)) {
                        dnoAddressByParty.put(address.Party__c, address);
                    }
                }
            }
        }

        // Replaces only the mapped applicant merge fields; everything else in the letter stays as generated
        String refresh(String tokenData, Letter_Refresh_Setting__mdt setting, Id caseId) {
            Map<String, Object> tokens = (Map<String, Object>) JSON.deserializeUntyped(tokenData);
            Case__c caseRecord = cases.get(caseId);
            Address__c address = caseRecord == null ? null : dnoAddressByParty.get(caseRecord.DNO__c);
            Map<String, Object> sources = tokenMap(setting);
            for (String key : sources.keySet()) {
                String path = String.valueOf(sources.get(key));
                Object value;
                if (path.startsWith(CASE_SOURCE)) {
                    value = read(caseRecord, path.removeStart(CASE_SOURCE));
                } else if (path.startsWith(DNO_ADDRESS_SOURCE)) {
                    value = read(address, path.removeStart(DNO_ADDRESS_SOURCE));
                }
                // Same as the generation flows, which concatenate blank values as ''
                tokens.put(key, value == null ? '' : String.valueOf(value));
            }
            return JSON.serialize(tokens);
        }
    }

    private static Map<String, Object> tokenMap(Letter_Refresh_Setting__mdt setting) {
        return String.isBlank(setting.Applicant_Token_Map__c)
            ? new Map<String, Object>()
            : (Map<String, Object>) JSON.deserializeUntyped(setting.Applicant_Token_Map__c);
    }

    private static String safePath(String path) {
        if (!FIELD_PATH.matcher(path).matches()) {
            throw new IllegalArgumentException('Invalid field path in Letter_Refresh_Setting__mdt: ' + path);
        }
        return path;
    }

    private static Object read(SObject record, String path) {
        SObject current = record;
        List<String> parts = path.split('\\.');
        for (Integer i = 0; i < parts.size() - 1; i++) {
            if (current == null) {
                return null;
            }
            current = current.getSObject(parts[i]);
        }
        return current == null ? null : current.get(parts[parts.size() - 1]);
    }
}
