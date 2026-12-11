/**
 * AgentLedgerSettingsCallback
 *
 * Receives the result of saving AgentLedger settings through the Metadata API
 * and keeps it, named by a token the Setup page polls with, so it can tell the
 * admin whether the save applied. Results older than a day are removed.
 */
public with sharing class AgentLedgerSettingsCallback implements Metadata.DeployCallback {
    // Metadata.DeployCallbackContext gives the Apex job Id, not the deployment
    // Id enqueueDeployment returns, so the save carries its own token.
    private final String token;

    public AgentLedgerSettingsCallback(String token) {
        this.token = token;
    }

    public void handleResult(Metadata.DeployResult result, Metadata.DeployCallbackContext context) {
        Boolean ok = result != null && result.status == Metadata.DeployStatus.Succeeded;
        String message = ok ? null : describeFailure(result);
        if (!ok) {
            System.debug(LoggingLevel.ERROR, 'AgentLedger settings were not saved: ' + message);
        }
        record(token, ok, message);
    }

    @TestVisible
    private static void record(String token, Boolean ok, String message) {
        if (String.isBlank(token)) {
            return;
        }
        try {
            AgentLedger_Save_Status__c status = new AgentLedger_Save_Status__c(
                Name = token.left(38),
                Succeeded__c = ok,
                Message__c = message == null ? null : message.abbreviate(255),
                Completed_At__c = System.now()
            );
            upsert status Name;
            DateTime cutoff = System.now().addDays(-1);
            List<AgentLedger_Save_Status__c> old = [
                SELECT Id FROM AgentLedger_Save_Status__c
                WHERE Completed_At__c < :cutoff
                LIMIT 200
            ];
            if (!old.isEmpty()) {
                delete old;
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'AgentLedger could not keep the save result: ' + e.getMessage());
        }
    }

    @TestVisible
    private static String describeFailure(Metadata.DeployResult result) {
        if (result == null) {
            return 'Salesforce did not report a result.';
        }
        List<String> parts = new List<String>();
        if (String.isNotBlank(result.errorMessage)) {
            parts.add(result.errorMessage);
        }
        if (result.details != null && result.details.componentFailures != null) {
            for (Metadata.DeployMessage m : result.details.componentFailures) {
                if (m != null && String.isNotBlank(m.problem)) {
                    parts.add(m.problem);
                }
            }
        }
        return parts.isEmpty() ? 'The save did not apply (status ' + result.status + ').' : String.join(parts, ' ');
    }
}
