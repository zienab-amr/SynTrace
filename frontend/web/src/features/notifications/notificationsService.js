import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';

const BASE = '/api/notifications';

export function normalizeNotification(raw = {}) {
  const readAt = pick(raw, 'readAtUtc', 'ReadAtUtc', 'readAt', 'ReadAt');
  const isRead = pick(raw, 'isRead', 'IsRead', 'read', 'Read');
  const target = pick(raw, 'target', 'Target', 'link', 'Link') || {};
  const source = str(pick(raw, 'source', 'Source')).toLowerCase();
  const eventType = str(pick(raw, 'eventType', 'EventType', 'type', 'Type')).toLowerCase();
  const targetKind = source === 'jira' ? 'task'
    : source === 'github' ? 'project'
      : eventType.startsWith('assistant.') ? 'assistant'
        : eventType.startsWith('authorization.') ? 'authorization'
          : eventType.startsWith('membership.') ? 'overview' : '';
  return {
    id: str(pick(raw, 'id', 'Id', 'notificationId', 'NotificationId')),
    type: str(pick(raw, 'eventType', 'EventType', 'type', 'Type', 'source', 'Source'), 'general'),
    source,
    title: str(pick(raw, 'title', 'Title'), 'Notification'),
    body: str(pick(raw, 'description', 'Description', 'body', 'Body', 'message', 'Message', 'text', 'Text')),
    createdAt: str(pick(raw, 'createdAtUtc', 'CreatedAtUtc', 'createdAt', 'CreatedAt')),
    read: isRead !== undefined ? bool(isRead) : Boolean(readAt),
    // Deep-link target is DATA: it is resolved against an allow-list in deepLink.js, never navigated to blindly.
    target: {
      kind: str(pick(target, 'kind', 'Kind', 'type', 'Type', 'entityType', 'EntityType')) || targetKind,
      id: str(pick(target, 'id', 'Id', 'entityId', 'EntityId') || pick(raw, 'resourceId', 'ResourceId')),
      conversationId: str(pick(target, 'conversationId', 'ConversationId')),
      projectId: str(pick(target, 'projectId', 'ProjectId') || pick(raw, 'projectId', 'ProjectId')),
      path: str(pick(target, 'path', 'Path', 'url', 'Url') || (typeof target === 'string' ? target : '')),
    },
  };
}

export async function listNotifications({ limit = 30, cursor = '', unreadOnly = false, signal } = {}) {
  const offset = Math.max(0, Number(cursor) || 0);
  const query = new URLSearchParams({ offset: String(offset), limit: String(Math.min(100, Math.max(1, limit))) });
  if (unreadOnly) query.set('isRead', 'false');
  const payload = await request(`${BASE}?${query}`, { signal });
  const data = unwrap(payload) || {};
  const nextOffset = pick(data, 'nextOffset', 'NextOffset');
  return {
    items: listOf(payload, 'items').map(normalizeNotification).filter((item) => item.id),
    nextCursor: nextOffset === undefined || nextOffset === null ? null : String(nextOffset),
    unreadCount: num(pick(data, 'unreadCount', 'UnreadCount'), 0),
    total: num(pick(data, 'totalCount', 'TotalCount'), 0),
    offset: num(pick(data, 'offset', 'Offset'), offset),
    limit: num(pick(data, 'limit', 'Limit'), limit),
  };
}

export async function getUnreadCount(options = {}) {
  const payload = await request(`${BASE}/unread-count`, options);
  const data = unwrap(payload);
  return typeof data === 'number' ? data : num(pick(data, 'count', 'Count', 'unreadCount', 'UnreadCount', 'unread', 'Unread'));
}

export const markNotificationRead = (id, isRead = true) => request(`${BASE}/${encodeURIComponent(id)}/read`, { method: 'PUT', body: { isRead } });
export const markAllNotificationsRead = () => request(`${BASE}/read-all`, { method: 'POST' });

export async function getNotificationPreferences() {
  const data = unwrap(await request(`${BASE}/preferences`)) || {};
  const definitions = [
    ['jira', 'Jira activity', 'jiraEnabled', 'JiraEnabled'],
    ['github', 'GitHub activity', 'gitHubEnabled', 'GitHubEnabled'],
    ['internal', 'SynTrace updates', 'internalEnabled', 'InternalEnabled'],
  ];
  return {
    items: definitions.map(([type, label, camel, pascal]) => ({
      type, label, inApp: pick(data, camel, pascal) === undefined ? true : bool(pick(data, camel, pascal)), locked: false,
    })),
  };
}

export const saveNotificationPreferences = ({ items = [] }) => {
  const values = new Map(items.map((item) => [item.type, Boolean(item.inApp)]));
  return request(`${BASE}/preferences`, {
    method: 'PUT',
    body: {
      jiraEnabled: values.get('jira') ?? true,
      gitHubEnabled: values.get('github') ?? true,
      internalEnabled: values.get('internal') ?? true,
    },
  });
};
