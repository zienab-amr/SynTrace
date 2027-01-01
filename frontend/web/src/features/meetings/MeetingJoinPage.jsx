import { useEffect, useState } from 'react';
import { consumeGuestInvitationToken } from './guestLink.js';
import { createGuestSessionToken, joinAsGuest, leaveAsGuest, updateGuestConsent } from './guestApiClient.js';
import { normalizeJoinResponse } from './meetingRoomService.js';
import { checkedConsent } from './meetingIdentity.js';
import MeetingRoomPanel from './MeetingRoomPanel.jsx';
import './live-meetings.css';
import './meeting-reference.css';

let cachedInvitationToken;
function getInitialInvitationToken() {
  // React StrictMode may invoke a lazy state initializer twice; consume the URL fragment only once.
  if (cachedInvitationToken === undefined) cachedInvitationToken = consumeGuestInvitationToken();
  return cachedInvitationToken;
}

export default function MeetingJoinPage() {
  const [invitationToken] = useState(getInitialInvitationToken);
  const [displayName, setDisplayName] = useState('');
  const [consent, setConsent] = useState('');
  const [guestSessionToken, setGuestSessionToken] = useState('');
  const [joinDetails, setJoinDetails] = useState(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [left, setLeft] = useState(false);

  useEffect(() => () => {
    // Guest credentials are intentionally memory-only. Do not persist or automatically reconnect.
  }, []);

  const submit = async (event) => {
    event.preventDefault();
    if (!invitationToken || consent === '' || busy) return;
    setBusy(true); setError('');
    try {
      const session = createGuestSessionToken();
      const response = await joinAsGuest({ invitationToken, guestSessionToken: session, displayName, transcriptionConsent: consent === 'yes' });
      setGuestSessionToken(session);
      setJoinDetails(normalizeJoinResponse(response));
    } catch (err) { setError(err?.data?.detail || err?.data?.message || err?.message || 'This invitation could not be used.'); }
    finally { setBusy(false); }
  };
  const changeConsent = async () => {
    if (!joinDetails || !guestSessionToken || busy) return;
    const requested = joinDetails.transcriptionConsent !== true;
    setBusy(true); setError('');
    try {
      const receipt = await updateGuestConsent(guestSessionToken, requested);
      checkedConsent(receipt, joinDetails.participantId, requested);
      setJoinDetails(current => current === joinDetails ? { ...current, transcriptionConsent: requested } : current);
    } catch {
      setError('Consent change not confirmed. Retry or leave the meeting.');
    } finally { setBusy(false); }
  };
  const leave = async () => {
    setBusy(true);
    try { if (guestSessionToken) await leaveAsGuest(guestSessionToken); setLeft(true); setJoinDetails(null); setGuestSessionToken(''); }
    catch (err) { setError(err?.message || 'The guest session could not be closed.'); }
    finally { setBusy(false); }
  };

  return <main className="lm-guest-shell lm-reference"><header className="lm-guest-brand"><span className="lm-brand-mark">S</span><span><b>SynTrace</b><small>Guest meeting access</small></span><span className="lm-guest-pill">SECURE INVITATION</span></header>
    {joinDetails && error && <div className="lm-alert lm-guest-session-alert" role="alert">{error}</div>}
    {joinDetails && <div className="lm-actions">
      <span role="status">Transcription consent {joinDetails.transcriptionConsent === true ? 'granted' :
        joinDetails.transcriptionConsent === false ? 'declined' : 'unconfirmed'}</span>
      <button type="button" disabled={busy} onClick={changeConsent}>
        {joinDetails.transcriptionConsent ? 'Withdraw transcription consent' : 'Allow transcription'}
      </button>
    </div>}
    {joinDetails ? <MeetingRoomPanel joinDetails={joinDetails} onLeave={leave} onError={setError}/> : <section className="lm-guest-card"><div className="lm-guest-icon">◉</div><span className="lm-eyebrow">YOU'RE INVITED</span><h1>{left ? 'You have left the meeting' : 'Join the conversation'}</h1><p>{left ? 'Your guest session has been closed.' : 'Enter your display name and choose your transcription preference to continue.'}</p>
      {error && <div className="lm-alert" role="alert">{error}</div>}
      {!left && (invitationToken ? <form onSubmit={submit} className="lm-guest-form"><label>Your name<input value={displayName} onChange={(e) => setDisplayName(e.target.value)} maxLength={100} autoComplete="name" placeholder="How should others see you?" required/></label><fieldset><legend>Meeting transcription consent</legend><label><input type="radio" name="guest-consent" checked={consent === 'yes'} onChange={() => setConsent('yes')}/> I consent to transcription</label><label><input type="radio" name="guest-consent" checked={consent === 'no'} onChange={() => setConsent('no')}/> I do not consent to transcription</label></fieldset><button type="submit" className="lm-primary" disabled={busy || !displayName.trim() || consent === ''}>{busy ? 'Validating invitation…' : 'Continue to meeting'}</button><small>Your guest session token stays in memory and is never saved in browser storage.</small></form> : <div className="lm-alert">This invitation link is missing or invalid. Ask the meeting host for a new link.</div>)}
    </section>}
    <footer className="lm-guest-footer">Powered by SynTrace · Secure guest session</footer>
  </main>;
}
