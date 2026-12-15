import { isAmbiguous, nextExecutableStep, summarize } from './executionModel.js';
import './workflow.css';

const LABEL = { pending: 'Pending', claimed: 'Claimed', sending: 'Sending', succeeded: 'Succeeded', rejected: 'Rejected by Jira', notSent: 'Not sent', unknown: 'Outcome unknown' };
const HINT = {
  claimed: 'The server reserved this step but has not confirmed it reached Jira. Reconcile before doing anything else.',
  sending: 'The request to Jira is in progress or was interrupted. Reconcile to learn the real outcome.',
  unknown: 'The outcome could not be determined. It is never retried automatically: reconcile with Jira first.',
  notSent: 'This step definitely did not reach Jira. It can be explicitly re-armed and sent.',
  rejected: 'Jira refused this step. Nothing was created for it.',
};

/** Read-only ledger + the single action allowed by the state machine. Execution is always an explicit click. */
export default function ExecutionLedger({ publication, busyStep, disabledReason, onExecute, onRecover, executionEnabled = false }) {
  const next = nextExecutableStep(publication);
  const summary = summarize(publication);
  const locked = !executionEnabled || publication.dispatchLocked;
  return (
    <section className="st-ledger" aria-label="Execution ledger">
      {locked && <div className="st-wf-banner st-wf-banner--locked" role="status"><strong>Execution unavailable</strong><span>{!executionEnabled ? 'The Staging dispatch gate is off for this environment or project. Your staged plan is saved; nothing has been sent to Jira.' : 'The backend has not approved dispatch for this plan yet. Your staged plan is saved; nothing has been sent to Jira.'}</span></div>}
      {summary.partial && <div className="st-wf-banner" role="status"><strong>Partially executed</strong><span>{summary.parentSucceeded ? 'The parent issue already exists in Jira and will not be created again.' : 'Some steps succeeded.'} Remaining steps run one at a time.</span></div>}
      <ol className="st-ledger__steps">
        {[...publication.steps].sort((a, b) => a.index - b.index).map((step) => {
          const isNext = next?.step.index === step.index;
          return (
            <li key={step.index} className={`st-ledger__step is-${step.state}`}>
              <span className={`st-ledger__badge is-${step.state}`}>{LABEL[step.state]}</span>
              <div className="st-ledger__body">
                <strong dir="auto">{step.kind === 'parent' ? 'Parent issue' : `Subtask ${step.ordinal + 1}`}: {step.title}</strong>
                {step.assigneeName && <small dir="auto">Assignee: {step.assigneeName}</small>}
                {step.jiraKey && (step.jiraUrl ? <a href={step.jiraUrl} target="_blank" rel="noopener noreferrer" dir="ltr">{step.jiraKey}</a> : <span dir="ltr">{step.jiraKey}</span>)}
                {HINT[step.state] && <small>{HINT[step.state]}</small>}
                {step.error && <small className="st-ledger__error" dir="auto">{step.error}</small>}
              </div>
              <div className="st-ledger__actions">
                {isAmbiguous(step) && <button type="button" className="st-wf-button" onClick={() => onRecover(step)} disabled={busyStep !== null || !step.recoveryEligible} title={!step.recoveryEligible ? 'The backend recovery grace period or reconciliation condition has not been met yet.' : undefined}>{busyStep === step.index ? 'Reconciling…' : step.recoveryEligible ? 'Reconcile with Jira' : 'Recovery not yet available'}</button>}
                {isNext && <button type="button" className="st-wf-button st-wf-button--primary" onClick={() => onExecute(step, next.rearm)} disabled={locked || busyStep !== null || Boolean(disabledReason)} title={disabledReason || undefined}>{busyStep === step.index ? 'Processing…' : next.rearm ? 'Re-arm unsent step' : 'Send this step to Jira'}</button>}
              </div>
            </li>
          );
        })}
      </ol>
    </section>
  );
}
