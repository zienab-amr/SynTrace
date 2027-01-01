// Six deterministic inputs for the rendering test. The backend owns publication.
const source = 'fixture-review';
const evidence = 'The backend must automatically email inventory reports.';
const suggestions = [
  ['ask_client', 'Should failed payments be retried automatically or manually?', 'بالنسبة للدفع. Automatic retry or manual retry?'],
  ['missing', 'Who should receive inventory reports and when?', evidence],
  ['conflict', 'Should access tokens expire in 15 or 60 minutes?', 'Access tokens must now expire after sixty minutes.', 'Access tokens must expire after 15 minutes.'],
  ['reminder', 'Which single sign-on providers should we support?', 'نرجع لتسجيل الدخول. Revisit the open question about SSO.', 'Which single sign-on providers should we support?'],
  ['unverified', 'Can we verify the Flutter deployment?', 'You already deployed the Flutter build last week.'],
  ['risk', 'A database migration without backups risks data loss.', 'We have ten minutes to migrate a database without backups.'],
].map(([kind, text, quote, ref], i) => ({id: String(i+1), kind, text, quote, lines:[i+1], done:false,
  ref: ref ? {text:ref, where:'Planning', id:'prior-'+i, type:i===2?'requirement':'open_question'} : null}));

export const review = {source, suggestions};
