import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';

const BASE = '/api/notifications';

export function normalizeNotification(raw = {}) {
  const readAt = pick(raw, 'readAtUtc', 'ReadAtUtc', 'readAt', 'ReadAt');
  const isRead = pick(raw, 'isRead', 'IsRead', 'read', 'Read');
  const target = pick(raw, 'target', 'Target', 'link', 'Link') || {};
  return {
    id: str(pick(raw, 'id', 'Id', 'notificationId', 'NotificationId')),
    type: str(pick(raw, 'type', 'Type', 'category', 'Category'), 'general'),
    title: str(pick(raw, 'title', 'Title'), 'Notification'),
    body: str(pick(raw, 'body', 'Body', 'message', 'Message', 'text', 'Text')),
    createdAt: str(pick(raw, 'createdAtUtc', 'CreatedAtUtc', 'createdAt', 'CreatedAt')),
    read: isRead !== undefined ? bool(isRead) : Boolean(readAt),
    // Deep-link target is DATA: it is resolved against an allow-list in deepLink.js, never navigated to blindly.
    target: {
      kind: str(pick(target, 'kind', 'Kind', 'type', 'Type', 'entityType', 'EntityType')),
      id: str(pick(target, 'id', 'Id', 'entityId', 'EntityId')),
      conversationId: str(pick(target, 'conversationId', 'ConversationId')),
      projectId: str(pick(target, 'projectId', 'ProjectId')),
      path: str(pick(target, 'path', 'Path', 'url', 'Url') || (typeof target === 'string' ? target : '')),
    },
  };
}

export async function listNotifications({ limit = 30, cursor = '', unreadOnly = false, signal } = {}) {
  const query = new URLSearchParams({ limit: String(limit) });
  if (cursor) query.set('cursor', cursor);
  if (unreadOnly) query.set('unreadOnly', 'true');
  const payload = await request(`${BASE}?${query}`, { signal });
  const data = unwrap(payload);
  return {
    items: listOf(payload, 'notifications').map(normalizeNotification).filter((item) => item.id),
    nextCursor: str(pick(data, 'nextCursor', 'NextCursor', 'cursor', 'Cursor')) || null,
    unreadCount: pick(data, 'unreadCount', 'UnreadCount') === undefined ? null : num(pick(data, 'unreadCount', 'UnreadCount')),
  };
}

export async function getUnreadCount(options = {}) {
  const payload = await request(`${BASE}/unread-count`, options);
  const data = unwrap(payload);
  return typeof data === 'number' ? data : num(pick(data, 'count', 'Count', 'unreadCount', 'UnreadCount', 'unread', 'Unread'));
}

export const markNotificationRead = (id) => request(`${BASE}/${encodeURIComponent(id)}/read`, { method: 'PUT' });
export const markAllNotificationsRead = () => request(`${BASE}/read-all`, { method: 'POST' });

export async function getNotificationPreferences() {
  const data = unwrap(await request(`${BASE}/preferences`)) || {};
  const rows = pick(data, 'preferences', 'Preferences', 'items', 'Items') || (Array.isArray(data) ? data : []);
  return {
    revision: str(pick(data, 'revision', 'Revision')),
    items: rows.map((row) => ({
      type: str(pick(row, 'type', 'Type', 'key', 'Key', 'category', 'Category')),
      label: str(pick(row, 'label', 'Label', 'displayName', 'DisplayName', 'description', 'Description') || pick(row, 'type', 'Type', 'key', 'Key')),
      inApp: pick(row, 'inApp', 'InApp', 'enabled', 'Enabled') === undefined ? true : bool(pick(row, 'inApp', 'InApp', 'enabled', 'Enabled')),
      // Mandatory security notifications (permission / session changes) cannot be switched off by the user.
      locked: bool(pick(row, 'locked', 'Locked', 'mandatory', 'Mandatory', 'required', 'Required')),
    })).filter((row) => row.type),
  };
}

export const saveNotificationPreferences = ({ items, revision }) => request(`${BASE}/preferences`, {
  method: 'PUT',
  body: { revision: revision || undefined, preferences: items.map((item) => ({ type: item.type, inApp: item.inApp })) },
});
