import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import createSampleRun from '@salesforce/apex/AgentLedgerSetupController.createSampleRun';
import removeSampleRuns from '@salesforce/apex/AgentLedgerSetupController.removeSampleRuns';
import getSetup from '@salesforce/apex/AgentLedgerSetupController.getSetup';
import saveSetting from '@salesforce/apex/AgentLedgerSetupController.saveSetting';
import getSaveStatus from '@salesforce/apex/AgentLedgerSetupController.getSaveStatus';
import setAutoClose from '@salesforce/apex/AgentLedgerSetupController.setAutoClose';
import runAutoCloseNow from '@salesforce/apex/AgentLedgerSetupController.runAutoCloseNow';
import { agentInstructions } from './instructions';

// Tamper-Evident + Anchored returns when anchoring is built; a saved Anchored
// setting records Tamper-Evident runs and is shown as Tamper-Evident.
const MODES = [
    { label: 'Activity Log', value: 'Activity_Log' },
    { label: 'Tamper-Evident', value: 'Tamper_Evident' }
];
// A combobox shows a blank value as "Select an Option", so "use the default" has its own value.
const DEFAULT = 'default';
/** Which pending save a setting belongs to: the org, or the Agentforce agent. */
const pendingKey = (setting, isSubagent) => (setting.developerName === 'Org_Default' ? 'Org_Default'
    : setting.agentforceAgent + '|' + (isSubagent ? (setting.agentApiName || '').toLowerCase() : ''));
const sameId = (a, b) => (a || '').trim().toLowerCase() === (b || '').trim().toLowerCase();
const shownMode = (m) => (m === 'Anchored' ? 'Tamper_Evident' : m);
const FAILURE = [
    { label: 'Default for the mode', value: DEFAULT },
    { label: 'Continue: keep the change', value: 'Continue' },
    { label: 'Roll back the change', value: 'Roll_Back' }
];
const PERMISSION_SETS = [
    { name: 'AgentLedger_Admin', label: 'AgentLedger Admin', note: 'Admins: see every run, open this page.' },
    { name: 'AgentLedger_User', label: 'AgentLedger User', note: 'Everyone who uses agents or owns records the agents work on.' },
    { name: 'AgentLedger_Agent', label: 'AgentLedger Agent', note: 'The user a service agent runs as.' },
    { name: 'AgentLedger_Tamper_Testing', label: 'AgentLedger Tamper Testing', note: 'Testing only. Should be 0 in production.' }
];
// Settings are custom metadata, deployed in the background (10 to 30 seconds).
// Reload a few times; until a save has applied, the page shows the saved values.
const RELOAD_AFTER_SAVE_MS = [5000, 15000, 30000];
const PENDING_FOR_MS = 90000;
// Ask the server whether a save applied, every few seconds for up to a minute and a half.
const SAVE_POLL_MS = 4000;
const SAVE_POLL_TRIES = 22;
const SETTING_FIELDS = ['developerName', 'agentApiName', 'agentforceAgent', 'enabled', 'mode', 'onLogFailure',
    'autoCloseMinutes', 'storeFieldValues', 'neverStoreFields', 'policyReference', 'policyText'];

/**
 * AgentLedger Setup: org-wide settings, settings per agent, and health.
 */
export default class AgentLedgerSetup extends NavigationMixin(LightningElement) {
    data;
    org;
    selectedAgent;
    // Saves not yet applied on the server: key -> { setting, until }.
    pending = {};
    agentForm;
    isLoading = true;
    isSaving = false;
    isCreatingSample = false;
    sampleAccountId;
    error;

    modeOptions = MODES;
    agentModeOptions = [{ label: 'Org default', value: DEFAULT }, ...MODES];
    failureOptions = FAILURE;

    connectedCallback() {
        this.load();
    }

    async load() {
        this.isLoading = true;
        try {
            this.data = this.withPendingSaves(await getSetup());
            this.sampleAccountId = this.data.checklist ? this.data.checklist.sampleAccountId : undefined;
            // Forms are filled once; a reload never overwrites what the user is editing.
            if (!this.org) {
                this.org = {
                    ...this.data.orgDefault,
                    mode: shownMode(this.data.orgDefault.mode),
                    onLogFailure: this.data.orgDefault.onLogFailure || DEFAULT
                };
            }
            this.error = undefined;
        } catch (e) {
            this.error = reduceError(e);
        } finally {
            this.isLoading = false;
        }
    }

    get readOnly() {
        return !this.data || !this.data.canEdit;
    }

    get health() {
        return this.data ? this.data.health : {};
    }

    get autoCloseLabel() {
        return this.health.autoCloseScheduled ? 'On (hourly)' : 'Off';
    }

    get permissionRows() {
        const counts = (this.health && this.health.permissionSetUsers) || {};
        return PERMISSION_SETS.map((p) => ({
            ...p,
            users: counts[p.name] || 0,
            warn: p.name === 'AgentLedger_Tamper_Testing' && counts[p.name] > 0
        }));
    }

    get agentRows() {
        if (!this.data) {
            return [];
        }
        const modeLabel = (m) => (MODES.find((x) => x.value === m) || {}).label;
        const status = (s) => (!s ? 'Org default'
            : s.enabled === false ? 'Turned off earlier: now recorded'
                : (modeLabel(shownMode(s.mode)) || 'Org default'));
        const rows = [];
        this.data.agents.forEach((a) => {
            rows.push({
                key: a.apiName, isSub: false, label: a.label, apiName: a.apiName, kind: a.kind,
                isService: a.kind === 'Service agent',
                agentId: a.setting ? a.setting.agentApiName : a.apiName, status: status(a.setting),
                api: a.apiName, sub: '', rowClass: ''
            });
            (a.subagentSettings || []).forEach((s) => {
                rows.push({
                    key: a.apiName + '|' + s.agentApiName, isSub: true, kind: 'Subagent',
                    agentId: s.agentApiName, status: status(s), api: a.apiName, sub: s.agentApiName, rowClass: 'subagent-row'
                });
            });
        });
        return rows;
    }

    get hasAgents() {
        return this.data && this.data.agents.length > 0;
    }

    get hasServiceAgents() {
        return this.data && this.data.agents.some((a) => a.kind === 'Service agent');
    }

    // ── Getting started ──

    get checklistSteps() {
        const c = (this.data && this.data.checklist) || {};
        const users = (this.health && this.health.permissionSetUsers) || {};
        const step = (key, label, help, done) => ({
            key,
            label,
            help,
            state: done === null ? 'Manual step' : done ? 'Done' : 'To do',
            icon: done === null ? 'utility:info' : done ? 'utility:success' : 'utility:routing_offline',
            variant: done ? 'success' : undefined,
            textClass: done ? 'slds-text-color_weak done' : '',
            done
        });
        return [
            step('users', 'Assign AgentLedger User to the people who own records agents work on',
                'Also assign AgentLedger Agent to the user a service agent runs as.', (users.AgentLedger_User || 0) > 0),
            step('org', 'Save the org settings', 'Choose the default mode below and click Save org settings.',
                c.orgSaved === true),
            step('component', 'Add the AgentLedger Activity component to record pages',
                'In Lightning App Builder, on each object your agents work on. Not checked here.', null),
            step('agent', 'Connect an agent',
                'Under Agents: Edit, Save agent settings, then paste the instructions into the agent in Agentforce Builder.',
                c.agentConnected === true),
            step('run', 'Record a first agent run', 'Run the agent once. Its steps appear on the record it worked on.',
                (c.agentRuns || 0) > 0),
            step('autoclose', 'Turn on auto-close', 'Under Health. Closes runs an agent leaves open.',
                this.health.autoCloseScheduled === true)
        ];
    }

    get checklistRemaining() {
        return this.checklistSteps.filter((s) => s.done === false).length;
    }

    get showChecklist() {
        return this.checklistRemaining > 0;
    }

    get checklistTitle() {
        const left = this.checklistRemaining;
        return left === 0 ? 'Getting started: done' : 'Getting started: ' + left + ' to do';
    }

    get showSampleTimeline() {
        return this.hasSampleRuns && Boolean(this.sampleAccountId) && !this.isCreatingSample;
    }

    get hasSampleRuns() {
        return this.data && this.data.checklist && this.data.checklist.sampleRuns > 0;
    }

    get removeSampleLabel() {
        const n = this.hasSampleRuns ? this.data.checklist.sampleRuns : 0;
        return n === 1 ? 'Remove the sample run' : 'Remove ' + n + ' sample runs';
    }

    get sampleDisabled() {
        return this.readOnly || this.isCreatingSample;
    }

    async handleCreateSample() {
        this.isCreatingSample = true;
        try {
            await createSampleRun();
            this.toast('Sample run created', 'Open the sample Account to see it.', 'success');
            await this.load();
        } catch (e) {
            this.toast('Could not create the sample run', reduceError(e), 'error');
        } finally {
            this.isCreatingSample = false;
        }
    }

    handleOpenSample() {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: this.sampleAccountId, objectApiName: 'Account', actionName: 'view' }
        });
    }

    async handleRemoveSample() {
        try {
            const n = await removeSampleRuns();
            this.toast('Sample runs removed', n + ' removed. The sample Account is kept; delete it if you like.', 'success');
            await this.load();
        } catch (e) {
            this.toast('Could not remove the sample runs', reduceError(e), 'error');
        }
    }

    // ── Org default ──

    handleOrgChange(event) {
        const field = event.target.dataset.field;
        const value = event.target.type === 'toggle' || event.target.type === 'checkbox'
            ? event.target.checked : event.detail.value;
        this.org = { ...this.org, [field]: field === 'autoCloseMinutes' ? (value === '' ? null : Number(value)) : value };
    }

    async handleSaveOrg() {
        await this.save({ ...this.org, developerName: 'Org_Default' }, 'Org settings');
    }

    // ── Agents ──

    handleEditAgent(event) {
        this.openAgent(event.currentTarget.dataset.api, event.currentTarget.dataset.sub);
    }

    /** Open an agent's settings, or, with subagentId, one of its subagents' settings. */
    openAgent(apiName, subagentId) {
        const agent = this.data.agents.find((a) => a.apiName === apiName);
        if (!agent) {
            return;
        }
        this.selectedAgent = apiName;
        const sub = subagentId ? (agent.subagentSettings || []).find((x) => sameId(x.agentApiName, subagentId)) : null;
        const s = (subagentId ? sub : agent.setting) || {};
        this.agentForm = {
            developerName: s.developerName || null,
            isSubagent: !!subagentId,
            label: subagentId ? agent.label + ': subagent settings' : agent.label,
            agentApiName: s.agentApiName || agent.apiName,
            agentforceAgent: agent.apiName,
            enabled: true,
            wasTurnedOff: s.enabled === false,
            mode: shownMode(s.mode) || DEFAULT,
            onLogFailure: s.onLogFailure || DEFAULT,
            policyReference: s.policyReference || '',
            policyText: s.policyText || ''
        };
    }

    /** A new subagent setting for the open agent: its own Agent Id, mode and policy. */
    handleAddSubagent() {
        const agent = this.data.agents.find((a) => a.apiName === this.selectedAgent);
        if (!agent) {
            return;
        }
        this.agentForm = {
            developerName: null,
            isSubagent: true,
            label: agent.label + ': new subagent settings',
            agentApiName: agent.apiName + '_',
            agentforceAgent: agent.apiName,
            enabled: true,
            mode: DEFAULT,
            onLogFailure: DEFAULT,
            policyReference: '',
            policyText: ''
        };
    }

    get instructionsTitle() {
        return this.agentForm && this.agentForm.isSubagent ? 'Instructions for this subagent' : 'Instructions for this agent';
    }

    get instructionsHelp() {
        return this.agentForm && this.agentForm.isSubagent
            ? 'In Agentforce Builder, add these to this subagent only, after its own instructions. Save these settings too, so the Agent Id below is recognised.'
            : 'In Agentforce Builder, add these as a new instruction on each subagent that uses AgentLedger actions and has no subagent settings of its own, next to its own instructions. If those name the standard Get, Update or Create Record actions, change them to the AgentLedger ones. Save these settings too, so the Agent Id below is recognised.';
    }

    get saveAgentLabel() {
        return this.agentForm && this.agentForm.isSubagent ? 'Save subagent settings' : 'Save agent settings';
    }

    get showAddSubagent() {
        return this.agentForm && !this.agentForm.isSubagent;
    }

    handleAgentChange(event) {
        const field = event.target.dataset.field;
        const value = event.target.type === 'toggle' || event.target.type === 'checkbox'
            ? event.target.checked : event.detail.value;
        this.agentForm = { ...this.agentForm, [field]: value };
    }

    renderedCallback() {
        // A native textarea shows its value property, which templates cannot bind.
        const box = this.template.querySelector('textarea.instructions');
        if (box && box.value !== this.agentInstructionText) {
            box.value = this.agentInstructionText;
        }
    }

    /** The instruction to add to the agent, from the values in the form (saved or not). */
    get agentInstructionText() {
        return this.agentForm
            ? agentInstructions({ agentId: this.agentForm.agentApiName, policyReference: this.agentForm.policyReference })
            : '';
    }

    async handleCopyInstructions() {
        const text = this.agentInstructionText;
        const copiedByApi = navigator.clipboard
            ? await navigator.clipboard.writeText(text).then(() => true, () => false)
            : false;
        if (copiedByApi) {
            this.toast('Instructions copied', 'Paste them as a new instruction in the subagent of this agent.', 'success');
            return;
        }
        // Clipboard API not available here: copy from the selected text instead.
        const box = this.template.querySelector('textarea.instructions');
        box.focus();
        box.select();
        const copied = typeof document.execCommand === 'function' && document.execCommand('copy');
        if (copied) {
            this.toast('Instructions copied', 'Paste them as a new instruction in the subagent of this agent.', 'success');
        } else {
            this.toast('Press Ctrl+C (Cmd+C on a Mac) to copy', 'The instructions are selected.', 'info');
        }
    }

    handleCloseAgent() {
        this.selectedAgent = null;
        this.agentForm = null;
    }

    async handleSaveAgent() {
        await this.save({ ...this.agentForm }, this.agentForm.label, this.agentForm.isSubagent);
    }

    // ── Auto-close ──

    async handleAutoCloseToggle(event) {
        try {
            const h = await setAutoClose({ enabled: event.target.checked });
            this.data = { ...this.data, health: h };
            this.toast('Auto-close ' + (h.autoCloseScheduled ? 'on' : 'off'),
                h.autoCloseScheduled ? 'Checked every hour: runs an agent leaves open are closed after the auto-close time.' : 'Runs an agent leaves open now stay open.', 'success');
        } catch (e) {
            this.toast('Could not change auto-close', reduceError(e), 'error');
        }
    }

    async handleRunNow() {
        try {
            await runAutoCloseNow();
            this.toast('Auto-close started', 'Inactive runs are being closed. Refresh in a minute.', 'success');
        } catch (e) {
            this.toast('Could not start auto-close', reduceError(e), 'error');
        }
    }

    // ── Shared ──

    async save(setting, what, isSubagent) {
        this.isSaving = true;
        try {
            // Send only the fields the server knows.
            const payload = {};
            SETTING_FIELDS.forEach((f) => {
                if (setting[f] !== undefined) {
                    payload[f] = setting[f] === '' || setting[f] === DEFAULT ? null : setting[f];
                }
            });
            const jobId = await saveSetting({ setting: payload });
            const key = pendingKey(payload, isSubagent);
            this.pending[key] = { setting: payload, until: Date.now() + PENDING_FOR_MS, isSubagent: !!isSubagent, jobId };
            this.data = this.withPendingSaves(this.data);
            if (jobId) {
                this.toast('Saving ' + what, 'Salesforce applies the change in the background; this page will say when it is done.', 'info');
                this.watchSave(jobId, key, what, 0);
            } else {
                this.toast(what + ' saved', 'Changes apply within a few seconds.', 'success');
                RELOAD_AFTER_SAVE_MS.forEach((ms) => {
                    // eslint-disable-next-line @lwc/lwc/no-async-operation
                    setTimeout(() => this.load(), ms);
                });
            }
        } catch (e) {
            this.toast('Could not save', reduceError(e), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    /** Poll a save until Salesforce reports it applied or failed. */
    watchSave(jobId, key, what, tries) {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(async () => {
            let status;
            try {
                status = await getSaveStatus({ token: jobId });
            } catch {
                status = null;
            }
            if (status && status.done) {
                if (this.pending[key] && this.pending[key].jobId === jobId) {
                    delete this.pending[key];
                }
                if (status.succeeded) {
                    this.toast(what + ' saved', 'The change is applied.', 'success');
                } else {
                    this.toast(what + ' not saved', status.message || 'Salesforce did not apply the change.', 'error');
                }
                this.load();
            } else if (tries + 1 < SAVE_POLL_TRIES) {
                this.watchSave(jobId, key, what, tries + 1);
            } else {
                this.toast(what + ': still applying', 'Salesforce has not finished the save yet. Reload this page in a minute to see whether it applied.', 'warning');
                this.load();
            }
        }, SAVE_POLL_MS);
    }

    /** Server data with saves that have not applied yet laid over it. */
    withPendingSaves(data) {
        if (!data) {
            return data;
        }
        const now = Date.now();
        let result = data;
        Object.keys(this.pending).forEach((key) => {
            const { setting, until, isSubagent } = this.pending[key];
            if (until < now) {
                delete this.pending[key];
                return;
            }
            if (key === 'Org_Default') {
                result = { ...result, orgDefault: { ...result.orgDefault, ...setting } };
            } else if (!isSubagent) {
                result = {
                    ...result,
                    agents: (result.agents || []).map((a) => (a.apiName === setting.agentforceAgent
                        ? { ...a, setting: { ...(a.setting || {}), ...setting } } : a))
                };
            } else {
                result = {
                    ...result,
                    agents: (result.agents || []).map((a) => {
                        if (a.apiName !== setting.agentforceAgent) {
                            return a;
                        }
                        const subs = [...(a.subagentSettings || [])];
                        const i = subs.findIndex((x) => sameId(x.agentApiName, setting.agentApiName));
                        if (i >= 0) {
                            subs[i] = { ...subs[i], ...setting };
                        } else {
                            subs.push({ ...setting });
                        }
                        return { ...a, subagentSettings: subs };
                    })
                };
            }
        });
        return result;
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent(message ? { title, message, variant } : { title, variant }));
    }
}

function reduceError(error) {
    if (error && error.body && error.body.message) {
        return error.body.message;
    }
    return (error && error.message) || 'Unknown error';
}
