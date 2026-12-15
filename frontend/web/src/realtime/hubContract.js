// Exact notification hub contract from backend NotificationHub.cs.
const env = import.meta.env;
export const HUB_PATH = (env.VITE_NOTIFICATION_HUB_PATH || '/hubs/notifications').trim();
export const HUB_EVENTS = Object.freeze({
  notificationsChanged: 'notificationsChanged',
});
