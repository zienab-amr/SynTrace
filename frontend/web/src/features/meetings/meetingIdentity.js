import { pick, unwrap } from '../../lib/unwrap.js';

export function checkedJoin(roomId, details) {
  if (!roomId || details?.meetingId !== roomId || !details.participantId) {
    throw new Error('Could not verify the meeting identity. Please rejoin.');
  }
  return details;
}

export function checkedConsent(payload, participantId, expected) {
  const value = unwrap(payload) || {};
  if (!participantId || pick(value, 'participantId', 'ParticipantId') !== participantId ||
      typeof expected !== 'boolean' || pick(value, 'transcriptionConsent', 'TranscriptionConsent') !== expected) {
    throw new Error('Consent change was not confirmed. Please retry.');
  }
  return expected;
}
