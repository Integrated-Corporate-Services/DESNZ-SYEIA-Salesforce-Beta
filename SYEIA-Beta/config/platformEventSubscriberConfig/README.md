# ApplicantLettersRefreshTrigger: running user (SYEIA-2483)

`ApplicantLettersRefreshTrigger` regenerates unsent applicant letters after an AWS reassignment. It must run as an
existing user with DocGen access: the DocGen Designer permission set licence and the `force__DocGenUser` permission
set (for example through the Case Officer permission set group).

The user differs per environment, so it is **not** stored in `force-app`. Deploy this configuration once per
environment, after the trigger:

1. Copy `ApplicantLettersRefreshTriggerConfig.platformEventSubscriberConfig-meta.xml.template` to a working folder as
   `platformEventSubscriberConfigs/ApplicantLettersRefreshTriggerConfig.platformEventSubscriberConfig-meta.xml`.
2. Replace `__DOCGEN_RUN_AS_USERNAME__` with that environment's username.
3. Deploy it with the `PlatformEventSubscriberConfig` metadata type, for example:
   `sf project deploy start -o <org> -m PlatformEventSubscriberConfig:ApplicantLettersRefreshTriggerConfig --source-dir <working folder>`.

If it is not configured, the trigger runs as the Automated Process user, which has no DocGen access. Refreshes then fail
and the letters are marked **Refresh failed** and stay blocked from sending; the Case Officer is notified.