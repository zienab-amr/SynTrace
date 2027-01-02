import { useRef, useState } from 'react';
import { consumeGuestInvitationToken } from './guestLink.js';
import { createGuestSessionToken, joinAsGuest, reconnectGuest, updateGuestConsent, leaveAsGuest } from './guestApiClient.js';
import { normalizeJoinResponse } from './meetingRoomService.js';
import { checkedConsent } from './meetingIdentity.js';
import MeetingRoomPanel from './MeetingRoomPanel.jsx';
import './live-meetings.css';
import './meeting-reference.css';
import ThemeToggle from '../../components/common/ThemeToggle.jsx';
import WorkspaceIcon from '../../components/Workspace/common/WorkspaceIcon.jsx';

let cachedInvitationToken;
function getInitialInvitationToken() {
  // React StrictMode may invoke the initializer twice; consume the URL fragment only once.
  if (cachedInvitationToken === undefined) cachedInvitationToken = consumeGuestInvitationToken();
  return cachedInvitationToken;
}

export default function MeetingJoinPage() {
  const [invitationToken] = useState(getInitialInvitationToken);
  const [displayName, setDisplayName] = useState('');
  const [consent, setConsent] = useState('');
  const [joinDetails, setJoinDetails] = useState(null);
  const [mediaVersion, setMediaVersion] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [left, setLeft] = useState(false);
  const session = useRef('');
  const lock = useRef(false);
  const attempt = useRef(0);

  const submit = async (event) => {
    event.preventDefault();
    if (!invitationToken || consent === '' || lock.current) return;
    lock.current = true; setBusy(true); setError('');
    const current = ++attempt.current;
    try {
      // Preserve the idempotent in-memory session key if the first response is lost.
      if (!session.current) session.current = createGuestSessionToken();
      const response = await joinAsGuest({ invitationToken, guestSessionToken: session.current, displayName, transcriptionConsent: consent === 'yes' });
      const details = normalizeJoinResponse(response);
      if (!details.meetingId || !details.participantId) throw new Error('The guest meeting identity was not confirmed.');
      checkedConsent(details, details.participantId, consent === 'yes');
      if (current === attempt.current) { setJoinDetails(details); setMediaVersion(v => v + 1); }
    } catch (err) { if (current === attempt.current) setError(err?.message || 'This invitation could not be used.'); }
    finally { if (current === attempt.current) { lock.current = false; setBusy(false); } }
  };
  const renew = async () => {
    const current = attempt.current;
    const next = normalizeJoinResponse(await reconnectGuest(session.current));
    if (current !== attempt.current) return;
    if (next.meetingId !== joinDetails.meetingId) throw new Error('The renewed credentials do not belong to this meeting.');
    setJoinDetails(next); setMediaVersion(v => v + 1);
  };
  const leave = async () => {
    attempt.current += 1;
    const token = session.current;
    session.current = ''; cachedInvitationToken = '';
    setLeft(true); setJoinDetails(null); setError('');
    if (token) try { await leaveAsGuest(token); }
    catch (err) { setError('Media closed locally. The server could not confirm departure: ' + (err?.message || 'Request failed.')); }
  };
  const changeConsent = async (value) => {
    if (lock.current || !joinDetails || !session.current) return;
    lock.current = true; setBusy(true); setError('');
    const current = attempt.current;
    try {
      const receipt = await updateGuestConsent(session.current, value);
      checkedConsent(receipt, joinDetails.participantId, value);
      if (current === attempt.current) setJoinDetails(prev => prev ? { ...prev, transcriptionConsent: value } : prev);
    } catch (err) { if (current === attempt.current) setError(err?.message || 'Consent could not be updated.'); }
    finally { if (current === attempt.current) { lock.current = false; setBusy(false); } }
  };

  return <main className="lm-guest-shell lm-reference"><header className="lm-guest-brand"><span className="lm-brand-mark">S</span><span><b>SynTrace</b><small>Guest meeting access</small></span><span className="lm-guest-pill">Private guest invitation</span><ThemeToggle className="lm-guest-theme"/></header>
    {joinDetails && error && <div className="lm-alert lm-guest-session-alert" role="alert">{error}</div>}
    {joinDetails ? <>
      <MeetingRoomPanel key={mediaVersion} joinDetails={joinDetails} onLeave={leave} onRenew={renew} onError={setError}/>
      <div className="lm-guest-consent-control"><span role="status">Transcription consent {joinDetails.transcriptionConsent === true ? "granted" : joinDetails.transcriptionConsent === false ? "declined" : "unconfirmed"}</span>
        <button type="button" className="lm-secondary" disabled={busy} onClick={() => changeConsent(joinDetails.transcriptionConsent !== true)}>{joinDetails.transcriptionConsent ? 'Withdraw transcription consent' : 'Consent to transcription'}</button>
      </div>
    </> : <section className="lm-guest-card"><div className="lm-icon"><WorkspaceIcon name="calendar" size={23}/></div><h1>{left ? 'You have left the meeting' : 'Join the conversation'}</h1><p>{left ? 'Your media connection has closed.' : 'Enter your display name and choose your transcription preference to continue.'}</p>
      {error && <div className="lm-alert" role="alert">{error}</div>}
      {!left && (invitationToken ? <form onSubmit={submit} className="lm-guest-form"><label>Your name<input value={displayName} onChange={(e) => setDisplayName(e.target.value)} maxLength={100} autoComplete="name" placeholder="How should others see you?" required disabled={busy}/></label><fieldset disabled={busy}><legend>Meeting transcription consent</legend><label><input type="radio" name="guest-consent" checked={consent === 'yes'} onChange={() => setConsent('yes')}/> I consent to transcription</label><label><input type="radio" name="guest-consent" checked={consent === 'no'} onChange={() => setConsent('no')}/> I do not consent to transcription</label></fieldset><button type="submit" className="lm-primary" disabled={busy || !displayName.trim() || consent === ''}>{busy ? 'Validating invitation…' : 'Continue to meeting'}</button><small>Your guest session token stays in memory and is never saved in browser storage.</small></form> : <div className="lm-alert">This invitation link is missing or invalid. Ask the meeting host for a new link.</div>)}
    </section>}
    <footer className="lm-guest-footer">SynTrace · Guest access</footer>
  </main>;
}
