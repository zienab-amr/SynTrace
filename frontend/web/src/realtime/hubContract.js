// Hub + event contract for the SynTrace SignalR hub (backend commit 88d97dd). The names live in ONE file so a
// contract change never touches feature code. "Preserve existing Hub and Event contracts": do not rename these
// on the client; confirm them against the backend hub class before release (see docs/API-INTEGRATION-CHECKLIST.md).
const env = import.meta.env;

export const HUB_PATH = (env.VITE_SIGNALR_HUB_PATH || '/hubs/notifications').trim();

export const HUB_METHODS = Object.freeze({
  watchProject: 'WatchProject',
  unwatchProject: 'UnwatchProject',
});

// Server → client events. Values are the exact hub event names.
export const HUB_EVENTS = Object.freeze({
  notificationCreated: 'NotificationCreated',
  unreadCountChanged: 'UnreadCountChanged',
  assistantCompleted: 'AssistantAnswerCompleted',
  authorizationChanged: 'AuthorizationChanged', // role / permission / revision changed for this employee
  sessionRevoked: 'SessionRevoked',             // refresh token family revoked, organization suspended, logout elsewhere
  projectChanged: 'ProjectChanged',             // payload for projects the client called WatchProject on
  publicationChanged: 'PublicationChanged',     // meeting draft publication / Jira write execution progress
});
