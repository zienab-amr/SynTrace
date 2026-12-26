import { describe, expect, it } from 'vitest';
import { canComplete, nextExecutableStep, normalizeStepState, recoverableSteps, summarize } from './executionModel.js';
import { normalizePublication } from '../publication/meetingPublicationService.js';

const pub = (states, extra = {}) => ({ dispatchLocked: false, completed: false, steps: states.map((state, index) => ({ index, kind: index === 0 ? 'parent' : 'subtask', state })), ...extra });

describe('execution state machine', () => {
  it('runs strictly in order, one explicit step at a time', () => {
    expect(nextExecutableStep(pub(['pending', 'pending'])).step.index).toBe(0);
    expect(nextExecutableStep(pub(['succeeded', 'pending'])).step.index).toBe(1);
    expect(nextExecutableStep(pub(['succeeded', 'succeeded']))).toBeNull();
  });
  it('never offers execution while the dispatch is locked', () => {
    expect(nextExecutableStep(pub(['pending'], { dispatchLocked: true }))).toBeNull();
  });
  it('blocks everything while any outcome is ambiguous; only recovery is offered', () => {
    for (const ambiguous of ['claimed', 'sending', 'unknown']) {
      const p = pub(['succeeded', ambiguous, 'pending']);
      expect(nextExecutableStep(p)).toBeNull();
      expect(recoverableSteps(p)).toHaveLength(1);
      expect(canComplete(p)).toBe(false);
    }
  });
  it('never re-creates a succeeded parent after a subtask failure', () => {
    const p = pub(['succeeded', 'rejected']);
    expect(nextExecutableStep(p)).toBeNull();
    expect(summarize(p).parentSucceeded).toBe(true);
  });
  it('a definitely-unsent step needs an explicit re-arm', () => {
    expect(nextExecutableStep(pub(['succeeded', 'notSent']))).toMatchObject({ rearm: true });
  });
  it('unknown server states are treated as ambiguous, never as success', () => {
    expect(normalizeStepState('???')).toBe('unknown');
    expect(normalizeStepState('Not_Sent')).toBe('notSent');
  });
  it('only verified Jira keys and https links are surfaced', () => {
    const publication = normalizePublication({ requestId: 'r', steps: [
      { stepIndex: 0, kind: 'parent', state: 'succeeded', jiraKey: 'ERP-12', jiraUrl: 'https://x.atlassian.net/browse/ERP-12' },
      { stepIndex: 1, kind: 'subtask', state: 'succeeded', jiraKey: '<img src=x onerror=alert(1)>', jiraUrl: 'javascript:alert(1)' },
    ] });
    expect(publication.steps[0].jiraUrl).toContain('ERP-12');
    expect(publication.steps[1].jiraKey).toBe('');
    expect(publication.steps[1].jiraUrl).toBe('');
  });
});
