// Exact notification hub contract from backend NotificationHub.cs.
const env = import.meta.env;
export const HUB_PATH = (env.VITE_NOTIFICATION_HUB_PATH || '/hubs/notifications').trim();
export const HUB_EVENTS = Object.freeze({
  notificationsChanged: 'notificationsChanged',
});

// Events emitted by ProjectStatusHub (including private meeting invalidation hints).
export const PROJECT_HUB_EVENTS = Object.freeze({
  projectStatusChanged: 'ProjectStatusChanged',
  assistantAnswerReady: 'assistantAnswerReady',
  meetingRoomChanged: 'meetingRoomChanged',
});
