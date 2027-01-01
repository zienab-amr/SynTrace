import React from 'react';
import { createRoot } from 'react-dom/client';
import MeetingsCenter from './src/features/meetings/MeetingsCenter.jsx';
import { tokenStore } from './src/services/tokenStore.js';
import { startProjectStatusRealtime, onProjectStatusEvent } from './src/realtime/projectStatusRealtimeClient.js';
import { PROJECT_HUB_EVENTS } from './src/realtime/hubContract.js';

window.startLab = async (password) => {
  const response = await fetch('/lab/login', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({email: 'host@meeting.invalid', password}),
  });
  if (!response.ok) throw new Error('Lab sign in failed');
  tokenStore.setPair(await response.json());
  const project = await (await fetch('/lab/project', {headers: {Authorization: 'Bearer ' + tokenStore.get()}})).json();
  window.roomEvents = [];
  onProjectStatusEvent(PROJECT_HUB_EVENTS.meetingRoomChanged, (value) => {
    window.roomEvents.push({status: value.meetingStatus, id: value.meetingId});
  });
  await startProjectStatusRealtime();
  createRoot(document.getElementById('lab')).render(<MeetingsCenter projects={[project]} />);
  return project.projectId;
};
