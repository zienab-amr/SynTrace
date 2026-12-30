import assert from 'node:assert/strict';

// Deterministic review and Jira boundary for exercising UI decisions without
// accessing live data or dispatching anything to a customer project.
const source = 'fixture-review';
const evidence = 'The backend must automatically email inventory reports.';
const draft = {
  id: 'inventory-draft', revision: 1, title: 'Email inventory reports automatically',
  description: 'The backend must send inventory reports by email. Confirm recipients and schedule with the client before implementation.',
  status: 'pending', acceptance: ['An inventory report can be delivered to confirmed recipients on the agreed schedule.'],
  subtasks: [],
};
const item = { id: 'inventory', type: 'requirement', text: evidence, evidence, evidenceLines: [2],
  status: 'pending', needsReview: false, drafts: [draft] };
const suggestions = [
  ['ask_client', 'Should failed payments be retried automatically or manually?', 'بالنسبة للدفع. Automatic retry or manual retry?'],
  ['missing', 'Who should receive inventory reports and when?', evidence],
  ['conflict', 'Should access tokens expire in 15 or 60 minutes?', 'Access tokens must now expire after sixty minutes.', 'Access tokens must expire after 15 minutes.'],
  ['reminder', 'Which single sign-on providers should we support?', 'نرجع لتسجيل الدخول. Revisit the open question about SSO.', 'Which single sign-on providers should we support?'],
  ['unverified', 'Can we verify the Flutter deployment?', 'You already deployed the Flutter build last week.'],
  ['risk', 'A database migration without backups risks data loss.', 'We have ten minutes to migrate a database without backups.'],
].map(([kind, text, quote, ref], i) => ({id: String(i+1), kind, text, quote, lines:[i+1], done:false,
  ref: ref ? {text:ref, where:'Planning', id:'prior-'+i, type:i===2?'requirement':'open_question'} : null}));

export function review(projectKey) {
  const meeting = {sourceId:source, projectKey, title:'Inventory automation review', status:'pending_review',
    sourceType:'online', summary:'Review payment retries, report delivery, access policies and deployment risks.', items:[item]};
  let plan, requestId, approvedPayload;
  const attempts = [];
  const fingerprint = 'fixture-verified-plan';
  const root = '/api/meetings/'+source;
  const base = root+'/drafts/'+draft.id;
  const ok = (json) => ({json});
  function handle(path, method, input) {
    if (path === '/api/meetings/permissions') return ok({permissions:['ReadApproved','ReadPending','Approve','PublishJiraTasks'].map(k=>'Meetings.'+k)});
    if (path === root && method === 'GET') return ok(meeting);
    if (path === root+'/document') return ok({text:evidence});
    if (path === root+'/review') {
      assert.equal(method,'POST');
      assert.deepEqual(input.approve,[item.id]);
      assert.deepEqual(input.delete,[]);
      item.status = meeting.status = 'approved';
      return ok(meeting);
    }
    if (path === base+'/review') {
      assert.equal(meeting.status,'approved');
      assert.deepEqual(input, {action:'approve', expectedRevision:1});
      draft.status = 'approved';
      draft.revision++;
      return ok(meeting);
    }
    if (path === base+'/publication' && method==='GET') return plan ? ok(plan) : {status:404,json:{}};
    assert.equal(draft.status,'approved');
    assert.equal(input.expectedRevision,draft.revision);
    assert.ok(input.requestId);
    if (path === base+'/publish/prepare') {
      requestId = input.requestId;
      return ok({...input, title:draft.title, description:draft.description, acceptance:draft.acceptance,
        projectKey:'LAB', parentIssueTypeId:'task', parentIssueTypes:[{id:'task',name:'Task'}],
        publicationEnabled:true, readyForStaging:true, payloadFingerprint:fingerprint});
    }
    assert.equal(input.requestId,requestId);
    assert.equal(input.payloadFingerprint,fingerprint);
    if (path === base+'/publish/stage') {
      assert.equal(input.parentIssueTypeId,'task');
      assert.ok(!plan);
      plan = {publicationId:'plan',draftId:draft.id,meetingId:source,approvedRevision:draft.revision,
        payloadFingerprint:fingerprint, requestId, publicationEnabled:true, published:false, state:'staged',
        steps:[{stepIndex:0,state:'pending',operation:'Parent issue'}]};
      return ok(plan);
    }
    if (path === base+'/publication/steps/0/execute') {
      attempts.push(input.requestId);
      assert.equal(attempts.length,1);
      assert.equal(plan.state,'staged');
      approvedPayload = {issueType:'Task',summary:draft.title,description:draft.description,acceptance:draft.acceptance};
      plan.state='completionPending'; plan.published=true; plan.aiCompletionSynced=false;
      plan.steps[0].state='succeeded'; plan.steps[0].resultIssueKey=plan.jiraKey='LAB-101';
      draft.jiraKey=plan.jiraKey;
      return ok(plan);
    }
    if (path === base+'/publication/complete') {
      assert.equal(plan.state,'completionPending');
      plan.aiCompletionSynced=true; plan.state='completed';
      return ok(plan);
    }
    throw new Error('Unexpected publication request');
  }
  return {handle, source, suggestions, attempts, exportApproved:()=>{
    assert.equal(plan.state,'completed'); assert.equal(attempts.length,1); return approvedPayload;
  }};
}
