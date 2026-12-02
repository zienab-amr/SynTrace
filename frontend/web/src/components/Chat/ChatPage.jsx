import { useEffect, useMemo, useRef, useState } from 'react';
import ChatIcon, { SynTraceMark } from './components/ChatIcons.jsx';
import ChatSidebar from './components/ChatSidebar.jsx';
import ChatHeader from './components/ChatHeader.jsx';
import MessageThread from './components/MessageThread.jsx';
import ChatComposer from './components/ChatComposer.jsx';
import ContextPanel from './components/ContextPanel.jsx';
import { listConversations, getConversationMessages, deleteConversation } from '../../services/workspaceService.js';
import { chatService } from '../../services/chatService.js';
import { usePermissions } from '../../context/PermissionsContext.jsx';
import { PK } from '../../config/permissionKeys.js';
import { getMeetingPermissions } from '../../services/meetingAIService.js';
import { suggestedPrompts } from './data/chatDemoData.js';
import './chat.css';

function localDateValue() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
}

function initialsFor(user) {
  const value = user?.name || user?.email?.split('@')[0] || 'ST';
  return value.split(/[\s._-]+/).filter(Boolean).slice(0, 2).map((part) => part[0]).join('').toUpperCase();
}

function uuid() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (char) => {
    const random = Math.floor(Math.random() * 16);
    return (char === 'x' ? random : (random & 0x3) | 0x8).toString(16);
  });
}

function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function unwrapPayload(value) {
  let current = value;
  for (let depth = 0; depth < 3; depth += 1) {
    if (!current || typeof current !== 'object' || Array.isArray(current)) break;
    const nested = current.data ?? current.result ?? current.payload;
    if (!nested || nested === current) break;
    current = nested;
  }
  return current;
}
function unwrapItems(value, keys = []) {
  const current = unwrapPayload(value);
  if (Array.isArray(current)) return current;
  for (const key of [...keys, 'items', 'results']) {
    if (Array.isArray(current?.[key])) return current[key];
  }
  return [];
}
function formatTime(value) {
  if (!value) return 'Just now';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? 'Just now' : date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}
function dateGroup(value) {
  const date = new Date(value || 0);
  if (Number.isNaN(date.getTime())) return 'Earlier';
  const start = new Date(); start.setHours(0, 0, 0, 0);
  const yesterday = new Date(start); yesterday.setDate(start.getDate() - 1);
  if (date >= start) return 'Today';
  if (date >= yesterday) return 'Yesterday';
  return 'Earlier';
}
function mapConversation(raw) {
  const id = read(raw, 'id', 'Id') || read(raw, 'conversationId', 'ConversationId');
  const updatedAt = read(raw, 'updatedAt', 'UpdatedAt') || read(raw, 'lastActivityAt', 'LastActivityAt') || read(raw, 'createdAt', 'CreatedAt');
  return {
    id,
    title: read(raw, 'title', 'Title') || 'Conversation',
    project: 'Accessible workspace',
    group: dateGroup(updatedAt),
    updated: formatTime(updatedAt),
    pinned: false,
    messages: [],
    isDraft: false,
  };
}
function mapLinks(links, messageId) {
  return (Array.isArray(links) ? links : []).map((link, index) => {
    const key = read(link, 'key', 'Key') || `Source ${index + 1}`;
    const rawUrl = read(link, 'url', 'Url') || '';
    let url = '';
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol === 'https:') url = parsed.href;
    } catch { /* A source key can be useful even when no safe browser URL is returned. */ }
    const id = `${messageId}-source-${index}`;
    const isJira = /^[A-Z][A-Z0-9]+-\d+$/.test(key);
    return {
      id,
      type: isJira ? 'Jira reference' : 'Source reference',
      label: key,
      record: key,
      project: 'Accessible workspace',
      date: 'Referenced in this answer',
      snippet: url ? 'This source link was returned by the Jarvis service.' : 'The assistant returned this source key without a browser URL.',
      provenance: 'Assistant source reference',
      url,
      tone: isJira ? 'blue' : 'mint',
    };
  });
}
function errorText(error) {
  const data = error?.data;
  if (typeof data?.detail === 'string') return data.detail;
  if (typeof data?.message === 'string') return data.message;
  if (typeof data?.title === 'string') return data.title;
  if (error?.status === 403) return 'Your current permissions do not allow this request, or they changed while it was running. Your permissions and conversation history were refreshed and the question was not sent again.';
  if (error?.status === 503) return 'The AI service is currently unavailable. Your request was not automatically replayed; refresh the conversation before deciding whether to send it again.';
  if (error?.status === 409) return 'The conversation changed while this request was being processed. Refresh the conversation history before sending another edit.';
  if (error?.status === 429) return 'The assistant request limit has been reached. Please wait a moment and try again.';
  if (error?.name === 'TypeError') return 'Could not reach the SynTrace API. Check that the backend is running and VITE_API_URL points to it.';
  return error?.message || 'The request could not be completed. Please try again.';
}
const CHAT_PREFS_STORAGE_KEY = 'syntrace.chat.preferences.v1';
const REPLY_START = '[[JARVIS_REPLY_CONTEXT_V1]]';
const REPLY_END = '[[/JARVIS_REPLY_CONTEXT_V1]]';
const MESSAGE_START = '[[JARVIS_MESSAGE_V1]]';
function encodeReplyPrompt(question, replies) {
  if (!replies?.length) return question;
  const context = replies.map((message) => ({ role: message.role, label: message.role === 'user' ? 'User' : 'Jarvis', text: String(message.text || '').slice(0, 1200) }));
  return `${REPLY_START}\n${JSON.stringify(context)}\n${REPLY_END}\n${MESSAGE_START}\n${question}`;
}
function decodeReplyPrompt(value) {
  const raw = String(value || '');
  const start = raw.indexOf(`${REPLY_START}\n`);
  const end = raw.indexOf(`\n${REPLY_END}`);
  const messageStart = raw.indexOf(`${MESSAGE_START}\n`);
  if (start < 0 || end < 0 || messageStart < 0 || end < start) return { text: raw, replies: [] };
  try {
    const replies = JSON.parse(raw.slice(start + REPLY_START.length + 1, end));
    return { text: raw.slice(messageStart + MESSAGE_START.length + 1), replies: Array.isArray(replies) ? replies : [] };
  } catch { return { text: raw, replies: [] }; }
}

function readChatPreferences() {
  try {
    if (typeof window === 'undefined') return {};
    const value = JSON.parse(window.localStorage.getItem(CHAT_PREFS_STORAGE_KEY) || '{}');
    return value && typeof value === 'object' && !Array.isArray(value) ? value : {};
  } catch { return {}; }
}
function applyChatPreferences(conversation, preferences) {
  if (!conversation) return null;
  const preference = preferences?.[conversation.id] || {};
  return { ...conversation, title: preference.title || conversation.title, pinned: Boolean(preference.pinned) };
}
function fileSlug(value) {
  return String(value || 'conversation').toLowerCase().replace(/[^a-z0-9\u0600-\u06ff]+/g, '-').replace(/^-|-$/g, '').slice(0, 60) || 'conversation';
}

function newDraft() {
  return {
    id: `draft-${uuid()}`,
    title: 'New conversation',
    project: 'Accessible workspace',
    group: 'Today',
    updated: 'Just now',
    pinned: false,
    messages: [],
    isDraft: true,
  };
}
function mapServerMessages(items) {
  const sourceMap = {};
  const messages = [];
  unwrapItems(items, ['messages', 'conversationMessages']).forEach((raw) => {
    const id = read(raw, 'id', 'Id');
    const decodedQuestion = decodeReplyPrompt(read(raw, 'question', 'Question') || '');
    const question = decodedQuestion.text;
    const answer = read(raw, 'answer', 'Answer') || '';
    const status = String(read(raw, 'status', 'Status') || 'pending').toLowerCase();
    const createdAt = read(raw, 'createdAt', 'CreatedAt');
    const links = mapLinks(read(raw, 'links', 'Links'), id);
    links.forEach((source) => { sourceMap[source.id] = source; });
    messages.push({ id: `${id}-question`, persistedMessageId: id, role: 'user', text: question, time: formatTime(createdAt), replyTo: decodedQuestion.replies });
    const meeting = read(raw, 'meeting', 'Meeting') || null;
    const choices = read(raw, 'choices', 'Choices') || read(meeting, 'choices', 'Choices') || [];
    messages.push({
      id,
      role: 'assistant',
      kind: status === 'answered' ? 'backend' : status === 'failed' ? 'error' : 'pending',
      text: answer || (status === 'failed' ? 'This answer could not be generated. You can send the question again.' : 'The request is still being processed.'),
      status,
      sourceIds: links.map((source) => source.id),
      choices: Array.isArray(choices) ? choices : [],
      meeting,
      time: formatTime(createdAt),
    });
  });
  return { messages, sourceMap };
}

export default function ChatPage({ currentUser }) {
  const [conversations, setConversations] = useState([]);
  const [conversationPrefs, setConversationPrefs] = useState(readChatPreferences);
  const [replyTargets, setReplyTargets] = useState([]);
  const [activeId, setActiveId] = useState(null);
  const [historySearch, setHistorySearch] = useState('');
  const [historyActionNotice, setHistoryActionNotice] = useState('');
  const [contextOpen, setContextOpen] = useState(false);
  const [contextMounted, setContextMounted] = useState(false);
  const [contextClosing, setContextClosing] = useState(false);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [sidebarHidden, setSidebarHidden] = useState(false);
  const [isCompactChatLayout, setIsCompactChatLayout] = useState(() => typeof window !== 'undefined' && Boolean(window.matchMedia?.('(max-width: 850px)').matches));
  const [selectedSourceId, setSelectedSourceId] = useState('');
  const [sourceMap, setSourceMap] = useState({});
  const [loadingHistory, setLoadingHistory] = useState(true);
  const [loadingMessages, setLoadingMessages] = useState(false);
  const [sending, setSending] = useState(false);
  const [meetingMode, setMeetingMode] = useState(false);
  const [meetingTranscript, setMeetingTranscript] = useState('');
  const [meetingDate, setMeetingDate] = useState(localDateValue);
  const [meetingPermissions, setMeetingPermissions] = useState([]);
  const [meetingPermissionLoading, setMeetingPermissionLoading] = useState(true);
  const [meetingPermissionError, setMeetingPermissionError] = useState('');
  const [loadError, setLoadError] = useState('');
  const [deleteTarget, setDeleteTarget] = useState(null);
  const [deleteBusy, setDeleteBusy] = useState(false);
  const [deleteError, setDeleteError] = useState('');
  const permissions = usePermissions();
  const { can } = permissions;
  // Bumped whenever the effective permissions change so messages are re-read instead of served from local state.
  const [permissionsVersion, setPermissionsVersion] = useState(0);
  const [showLatestButton, setShowLatestButton] = useState(false);
  const [composerFocusKey, setComposerFocusKey] = useState(0);
  const shouldStickToBottomRef = useRef(true);
  const threadRef = useRef(null);
  const pendingRequestRef = useRef({ firstClientMessageId: null, controller: null, version: 0 });

  useEffect(() => () => pendingRequestRef.current.controller?.abort(), []);

  // Keep the sources drawer mounted briefly after closing so it can animate out.
  useEffect(() => {
    if (contextOpen) {
      setContextMounted(true);
      setContextClosing(false);
      return undefined;
    }
    if (!contextMounted) return undefined;
    setContextClosing(true);
    const timer = window.setTimeout(() => {
      setContextMounted(false);
      setContextClosing(false);
    }, 260);
    return () => window.clearTimeout(timer);
  }, [contextOpen, contextMounted]);

  useEffect(() => {
    try { window.localStorage.setItem(CHAT_PREFS_STORAGE_KEY, JSON.stringify(conversationPrefs)); } catch { /* Local conversation organization is an optional convenience. */ }
    setConversations((current) => current.map((item) => applyChatPreferences(item, conversationPrefs)));
  }, [conversationPrefs]);

  useEffect(() => {
    if (typeof window === 'undefined' || !window.matchMedia) return undefined;
    const media = window.matchMedia('(max-width: 850px)');
    const updateLayout = (event) => setIsCompactChatLayout(event.matches);
    setIsCompactChatLayout(media.matches);
    media.addEventListener?.('change', updateLayout);
    return () => media.removeEventListener?.('change', updateLayout);
  }, []);
  const activeConversation = applyChatPreferences(conversations.find((item) => item.id === activeId) || null, conversationPrefs);
  const sourceIds = useMemo(() => {
    const ids = (activeConversation?.messages || [])
      .filter((message) => message.role === 'assistant')
      .flatMap((message) => message.sourceIds || []);
    return [...new Set(ids)];
  }, [activeConversation]);
  const visibleSources = useMemo(() => sourceIds.map((id) => sourceMap[id]).filter(Boolean), [sourceIds, sourceMap]);
  const userInitials = initialsFor(currentUser);
  const projectName = 'Accessible workspace';
  // The chat meeting agent can save the meeting and send it for review, so it needs the live-agent permissions plus Create and ReadPending.
  const canUseMeetingAgent = meetingPermissions.includes('Meetings.UseAgent')
    && [PK.Meetings.UseAgent, PK.Meetings.ManageLiveSessions, PK.Meetings.ReadApproved, PK.Meetings.Create, PK.Meetings.ReadPending].every(can);
  const historySidebarExpanded = isCompactChatLayout ? historyOpen : !sidebarHidden;

  // Do not send transcript data to older assistant APIs that silently ignore the meeting contract.
  // Normal chat remains available even when the optional Meeting AI contract is not deployed.
  useEffect(() => {
    let alive = true;
    getMeetingPermissions()
      .then((result) => {
        if (!alive) return;
        setMeetingPermissions(Array.isArray(result?.permissions) ? result.permissions : []);
        setMeetingPermissionError('');
      })
      .catch((error) => {
        if (!alive) return;
        setMeetingPermissions([]);
        setMeetingPermissionError(error?.status === 403
          ? 'Your role does not have Meetings.UseAgent.'
          : 'The Meeting AI API is not available. Transcript context is disabled until the backend contract is enabled.');
      })
      .finally(() => { if (alive) setMeetingPermissionLoading(false); });
    return () => { alive = false; };
  }, [permissionsVersion]);

  const refreshHistory = async () => {
    if (!can(PK.Assistant.ReadHistory)) return [];
    const raw = await listConversations();
    const mapped = unwrapItems(raw, ['conversations']).map(mapConversation).filter((item) => item.id).map((item) => applyChatPreferences(item, conversationPrefs));
    setConversations((current) => {
      const drafts = current.filter((item) => item.isDraft);
      const byId = new Map(current.filter((item) => !item.isDraft).map((item) => [item.id, item]));
      return [...mapped.map((item) => ({ ...item, messages: byId.get(item.id)?.messages || [] })), ...drafts];
    });
    return mapped;
  };

  // Effective permissions changed: drop every cached answer and source, then reload what the account may still read.
  useEffect(() => {
    const onChanged = () => {
      pendingRequestRef.current.controller?.abort();
      setConversations((items) => items.filter((item) => !item.isDraft || (item.messages || []).length === 0).map((item) => (item.isDraft ? item : { ...item, messages: [] })));
      setSourceMap({});
      setSelectedSourceId('');
      setPermissionsVersion((value) => value + 1);
      refreshHistory().catch(() => {});
    };
    window.addEventListener('st:permissions-changed', onChanged);
    return () => window.removeEventListener('st:permissions-changed', onChanged);
  }); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (permissions.loading) return undefined;
    if (!can(PK.Assistant.ReadHistory)) { setLoadingHistory(false); setConversations((items) => items.filter((item) => item.isDraft)); return undefined; }
    let alive = true;
    setLoadingHistory(true);
    listConversations()
      .then((raw) => {
        if (!alive) return;
        const mapped = unwrapItems(raw, ['conversations']).map(mapConversation).filter((item) => item.id).map((item) => applyChatPreferences(item, conversationPrefs));
        setConversations(mapped);
        if (mapped.length) setActiveId(mapped[0].id);
      })
      .catch((error) => { if (alive) setLoadError(errorText(error)); })
      .finally(() => { if (alive) setLoadingHistory(false); });
    return () => { alive = false; };
  }, [permissions.loading, permissions.revision]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!activeId || activeConversation?.isDraft) {
      setLoadingMessages(false);
      return undefined;
    }
    let alive = true;
    let pollTimer = null;
    setLoadingMessages(true);
    setContextOpen(false);

    const loadMessages = async (attempt = 0) => {
      try {
        const raw = await getConversationMessages(activeId);
        if (!alive) return;
        const mapped = mapServerMessages(raw);
        setSourceMap((current) => ({ ...current, ...mapped.sourceMap }));
        setConversations((current) => current.map((item) => item.id === activeId ? { ...item, messages: mapped.messages } : item));
        if (attempt === 0) setLoadError('');
        const stillProcessing = mapped.messages.some((message) => message.role === 'assistant' && message.status === 'pending');
        if (stillProcessing && attempt < 36) pollTimer = window.setTimeout(() => loadMessages(attempt + 1), 2500);
      } catch (error) {
        if (alive && attempt === 0) setLoadError(errorText(error));
        if (alive && attempt < 36) pollTimer = window.setTimeout(() => loadMessages(attempt + 1), 3500);
      } finally {
        if (alive && attempt === 0) setLoadingMessages(false);
      }
    };

    loadMessages();
    return () => { alive = false; if (pollTimer) window.clearTimeout(pollTimer); };
  }, [activeId, permissionsVersion]);

  const lastMessageText = activeConversation?.messages?.[activeConversation.messages.length - 1]?.text;
  useEffect(() => {
    const root = threadRef.current;
    if (!root || !shouldStickToBottomRef.current) return;
    root.scrollTo({ top: root.scrollHeight, behavior: 'smooth' });
    setShowLatestButton(false);
  }, [activeId, activeConversation?.messages?.length, lastMessageText, sending]);

  const handleThreadScroll = (event) => {
    const root = event.currentTarget;
    const atBottom = root.scrollHeight - root.scrollTop - root.clientHeight < 140;
    shouldStickToBottomRef.current = atBottom;
    setShowLatestButton(!atBottom);
  };
  const scrollToLatest = () => {
    shouldStickToBottomRef.current = true;
    threadRef.current?.scrollTo({ top: threadRef.current.scrollHeight, behavior: 'smooth' });
    setShowLatestButton(false);
  };

  useEffect(() => {
    const handleKeyDown = (event) => {
      if (event.key === 'Escape') {
        setContextOpen(false);
        setHistoryOpen(false);
        if (!deleteBusy) setDeleteTarget(null);
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [deleteBusy]);

  useEffect(() => {
    if (!visibleSources.some((source) => source.id === selectedSourceId)) setSelectedSourceId(visibleSources[0]?.id || '');
  }, [visibleSources, selectedSourceId]);

  const selectConversation = (id) => {
    pendingRequestRef.current.controller?.abort();
    pendingRequestRef.current = { firstClientMessageId: null, controller: null, version: pendingRequestRef.current.version + 1 };
    setSending(false);
    shouldStickToBottomRef.current = true;
    setShowLatestButton(false);
    setMeetingTranscript(''); setMeetingMode(false);
    setReplyTargets([]);
    setActiveId(id);
    setHistoryOpen(false);
    setContextOpen(false);
    setLoadError('');
  };

  const createConversation = () => {
    pendingRequestRef.current.controller?.abort();
    pendingRequestRef.current = { firstClientMessageId: null, controller: null, version: pendingRequestRef.current.version + 1 };
    setSending(false);
    setComposerFocusKey((key) => key + 1);
    shouldStickToBottomRef.current = true;
    setShowLatestButton(false);
    setMeetingTranscript(''); setMeetingMode(false);
    setReplyTargets([]);
    const draft = newDraft();
    setConversations((items) => [draft, ...items]);
    setActiveId(draft.id);
    setContextOpen(false);
    setHistoryOpen(false);
    setLoadError('');
  };

  const sendMessage = async (text, replyOverride = null, requestOptions = {}) => {
    const question = text.trim();
    const selectedReplies = Array.isArray(replyOverride) ? replyOverride : replyTargets;
    const apiQuestion = encodeReplyPrompt(question, selectedReplies);
    if (!question) return;
    const transcriptPart = meetingMode ? meetingTranscript.trim() : '';
    if (transcriptPart && !canUseMeetingAgent) {
      setLoadError(meetingPermissionError || 'Your role does not have Meetings.UseAgent. The transcript was not sent.');
      return;
    }

    let conversation = activeConversation;
    if (!conversation || !conversation.isDraft) {
      if (!conversation) {
        conversation = newDraft();
        setConversations((items) => [conversation, ...items]);
        setActiveId(conversation.id);
      }
    }

    const tempId = `pending-${uuid()}`;
    const clientMessageId = uuid();
    const pendingState = pendingRequestRef.current;
    const appendToMessageId = requestOptions.editedMessageId ? undefined : (requestOptions.appendToMessageId || (pendingState.controller ? pendingState.firstClientMessageId : undefined));
    if (pendingState.controller) pendingState.controller.abort();
    const controller = new AbortController();
    const requestVersion = pendingState.version + 1;
    pendingRequestRef.current = { firstClientMessageId: appendToMessageId || clientMessageId, controller, version: requestVersion };
    const userMessage = { id: `question-${tempId}`, role: 'user', text: question, time: 'Just now', replyTo: selectedReplies.map((item) => ({ role: item.role, label: item.role === 'user' ? 'your message' : 'Jarvis', text: String(item.text || '').slice(0, 220) })) };
    const pendingMessage = { id: tempId, role: 'assistant', kind: 'pending', text: 'Investigating the records available to your account…', sourceIds: [] };
    const draftId = conversation.id;
    setConversations((items) => items.map((item) => item.id === draftId ? {
      ...item,
      title: item.isDraft ? (question.length > 48 ? `${question.slice(0, 45)}…` : question) : item.title,
      updated: 'Just now',
      messages: [...(item.messages || []), userMessage, pendingMessage],
    } : item));
    setSending(true);
    setReplyTargets([]);
    setLoadError('');
    setContextOpen(false);

    try {
      const rawResult = await chatService.ask({
        question: apiQuestion,
        conversationId: conversation.isDraft ? undefined : conversation.id,
        clientMessageId,
        ...(appendToMessageId ? { appendToMessageId } : {}),
        ...(requestOptions.editedMessageId ? { editedMessageId: requestOptions.editedMessageId } : {}),
        quotedExcerpts: selectedReplies.map((item) => String(item.text || '').slice(0, 1000)).filter(Boolean).slice(0, 5),
        transcript: transcriptPart || null,
        meetingDate: transcriptPart ? meetingDate : null,
      }, { signal: controller.signal });
      if (pendingRequestRef.current.version !== requestVersion) return;
      const result = unwrapPayload(rawResult);
      const nestedConversation = read(result, 'conversation', 'Conversation');
      const serverId = read(result, 'conversationId', 'ConversationId') || read(nestedConversation, 'conversationId', 'ConversationId') || read(nestedConversation, 'id', 'Id');
      if (!serverId) throw new Error('The assistant response did not include a saved conversation ID. The answer could not be attached to chat history.');
      if (conversation.id !== serverId) {
        setConversationPrefs((current) => {
          const draftPreference = current[conversation.id];
          if (!draftPreference) return current;
          const next = { ...current, [serverId]: { ...(current[serverId] || {}), ...draftPreference } };
          delete next[conversation.id];
          return next;
        });
      }
      const messageId = read(result, 'messageId', 'MessageId') || read(result, 'id', 'Id') || tempId;
      const links = mapLinks(read(result, 'links', 'Links') || read(result, 'sources', 'Sources'), messageId);
      const answer = read(result, 'answer', 'Answer') || read(result, 'response', 'Response') || read(result, 'content', 'Content') || 'The assistant returned an empty answer.';
      const status = String(read(result, 'status', 'Status') || 'answered').toLowerCase();
      const meeting = read(result, 'meeting', 'Meeting') || null;
      const choices = read(result, 'choices', 'Choices') || read(meeting, 'choices', 'Choices') || [];
      const assistantMessage = {
        id: messageId,
        role: 'assistant',
        kind: status === 'pending' ? 'pending' : status === 'failed' ? 'error' : 'backend',
        text: status === 'pending' ? (answer === 'The assistant returned an empty answer.' ? 'The assistant is still processing this request…' : answer) : answer,
        status,
        sourceIds: links.map((source) => source.id),
        choices: Array.isArray(choices) ? choices : [],
        meeting,
      };
      setSourceMap((current) => ({ ...current, ...Object.fromEntries(links.map((source) => [source.id, source])) }));
      setConversations((items) => {
        const existing = items.find((item) => item.id === serverId);
        const target = existing || items.find((item) => item.id === draftId);
        const updated = {
          ...(target || conversation),
          id: serverId || draftId,
          isDraft: false,
          title: target?.title || question.slice(0, 48),
          group: 'Today',
          updated: 'Just now',
          messages: (target?.messages || []).filter((message) => message.id !== tempId).map((message) => message),
        };
        const withoutOld = items.filter((item) => item.id !== draftId && item.id !== serverId);
        const baseMessages = (target?.messages || []).filter((message) => message.id !== tempId && message.kind !== 'pending');
        // Keep the optimistic user question and replace only the temporary assistant bubble.
        updated.messages = [...baseMessages.map((message) => message.id === `question-${tempId}` ? { ...message, persistedMessageId: messageId } : message), assistantMessage];
        return [updated, ...withoutOld];
      });
      if (serverId) setActiveId(serverId);
      setSelectedSourceId(links[0]?.id || '');
      if (transcriptPart) setMeetingTranscript('');
      try {
        await refreshHistory();
        const persisted = await getConversationMessages(serverId);
        const mappedHistory = mapServerMessages(persisted);
        if (pendingRequestRef.current.version === requestVersion) {
          setSourceMap((current) => ({ ...current, ...mappedHistory.sourceMap }));
          setConversations((items) => items.map((item) => item.id === serverId ? { ...item, messages: mappedHistory.messages } : item));
        }
      } catch { /* The completed turn remains visible if history refresh fails. */ }
    } catch (error) {
      if (pendingRequestRef.current.version !== requestVersion || error?.name === 'AbortError') return;
      const message = errorText(error);
      setLoadError(message);
      // A 403 means the permissions moved under an in-flight request: stop loading, never resend, and re-read history.
      if (error?.status === 403) refreshHistory().catch(() => {});
      setConversations((items) => items.map((item) => item.id === draftId ? {
        ...item,
        messages: [...(item.messages || []).filter((entry) => entry.id !== tempId), { ...pendingMessage, kind: 'error', text: message }],
      } : item));
    } finally { if (pendingRequestRef.current.version === requestVersion) { pendingRequestRef.current = { firstClientMessageId: null, controller: null, version: requestVersion }; setSending(false); } }
  };

  const replyToMessage = (message) => {
    if (!message?.text) return;
    setReplyTargets((current) => current.some((item) => item.id === message.id) ? current : [...current, message]);
    setComposerFocusKey((key) => key + 1);
  };
  const removeReplyTarget = (id) => setReplyTargets((current) => current.filter((item) => item.id !== id));

  // The current assistant API has no message-update endpoint. Editing resends the revised
  // prompt as a new turn in the same conversation, preserving server history.
  const editAndResendMessage = (message, revisedText) => {
    if (message?.role !== 'user' || !revisedText?.trim() || !message.persistedMessageId) return;
    sendMessage(revisedText.trim(), message.replyTo || [], { editedMessageId: message.persistedMessageId });
  };

  const toggleConversationPin = (id) => {
    setConversationPrefs((current) => ({
      ...current,
      [id]: { ...(current[id] || {}), pinned: !current[id]?.pinned },
    }));
  };

  const renameConversation = (id, title) => {
    setConversationPrefs((current) => ({ ...current, [id]: { ...(current[id] || {}), title } }));
  };

  const exportConversation = async (conversation) => {
    setHistoryActionNotice('');
    try {
      let messages = conversation.messages || [];
      if (!messages.length && !conversation.isDraft) {
        const raw = await getConversationMessages(conversation.id);
        messages = mapServerMessages(raw).messages;
      }
      const markdown = [
        `# ${conversation.title || 'Jarvis conversation'}`,
        '',
        `Exported from SynTrace · ${new Date().toLocaleString()}`,
        '',
        ...messages.flatMap((message) => [
          `## ${message.role === 'user' ? 'You' : 'Jarvis'}`,
          '',
          ...(Array.isArray(message.replyTo) && message.replyTo.length ? ['Reply context:', ...message.replyTo.map((reply) => `> ${reply.label || (reply.role === 'user' ? 'You' : 'Jarvis')}: ${reply.text}`), ''] : []),
          message.text || '',
          '',
        ]),
      ].join('\n');
      const blob = new Blob([markdown], { type: 'text/markdown;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = `${fileSlug(conversation.title)}.md`;
      document.body.appendChild(anchor);
      anchor.click();
      anchor.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 1200);
      setHistoryActionNotice(`Exported “${conversation.title}” as Markdown.`);
    } catch (error) { setHistoryActionNotice(`Could not export this conversation: ${errorText(error)}`); }
  };

  const retryCurrentLoad = async () => {
    setLoadError('');
    if (!activeId || activeConversation?.isDraft) {
      try { await refreshHistory(); } catch (error) { setLoadError(errorText(error)); }
      return;
    }
    setLoadingMessages(true);
    try {
      const raw = await getConversationMessages(activeId);
      const mapped = mapServerMessages(raw);
      setSourceMap((current) => ({ ...current, ...mapped.sourceMap }));
      setConversations((current) => current.map((item) => item.id === activeId ? { ...item, messages: mapped.messages } : item));
    } catch (error) { setLoadError(errorText(error)); }
    finally { setLoadingMessages(false); }
  };

  const requestDeleteConversation = (conversation) => {
    setDeleteTarget(conversation);
    setDeleteError('');
  };

  const confirmDeleteConversation = async () => {
    if (!deleteTarget || deleteBusy) return;
    const id = deleteTarget.id;
    setDeleteBusy(true);
    setDeleteError('');
    try {
      if (!deleteTarget.isDraft) await deleteConversation(id);
      const remaining = conversations.filter((item) => item.id !== id);
      setConversations(remaining);
      setConversationPrefs((current) => { const next = { ...current }; delete next[id]; return next; });
      if (activeId === id) {
        shouldStickToBottomRef.current = true;
        setShowLatestButton(false);
        setActiveId(remaining[0]?.id || null);
        setContextOpen(false);
        setReplyTargets([]);
        setSelectedSourceId('');
        setMeetingMode(false);
        setMeetingTranscript('');
      }
      setDeleteTarget(null);
    } catch (error) {
      setDeleteError(errorText(error));
    } finally {
      setDeleteBusy(false);
    }
  };

  const toggleHistorySidebar = () => {
    if (isCompactChatLayout) {
      setHistoryOpen((open) => !open);
      return;
    }
    setSidebarHidden((hidden) => !hidden);
  };

  const openSource = (id) => {
    setSelectedSourceId(id);
    setContextOpen(true);
  };

  return (
    <section className={`st-chat-page ${contextOpen ? 'st-chat-page--context-open' : ''} ${historyOpen ? 'st-chat-page--history-open' : ''} ${sidebarHidden ? 'st-chat-page--sidebar-hidden' : ''}`} aria-label="Jarvis 5.1">
      <ChatSidebar
        conversations={conversations.map((item) => applyChatPreferences(item, conversationPrefs))}
        activeId={activeId}
        search={historySearch}
        setSearch={setHistorySearch}
        onSelect={selectConversation}
        onNew={createConversation}
        onClose={() => setHistoryOpen(false)}
        onDelete={can(PK.Assistant.DeleteHistory) ? requestDeleteConversation : undefined}
        onTogglePin={toggleConversationPin}
        onRename={renameConversation}
        onExport={exportConversation}
        actionNotice={historyActionNotice}
        deletingId={deleteBusy ? deleteTarget?.id : sending ? activeId : null}
        isVisible={isCompactChatLayout ? historyOpen : !sidebarHidden}
      />

      <main className="st-chat-main">
        <ChatHeader
          title={activeConversation?.title || 'New conversation'}
          project={projectName}
          sourceCount={visibleSources.length}
          onToggleSources={() => setContextOpen((open) => !open)}
          sourcesOpen={contextOpen}
          onToggleHistory={toggleHistorySidebar}
          sidebarExpanded={historySidebarExpanded}
          onNew={createConversation}
        />

        <div className="st-chat-main__body" ref={threadRef} onScroll={handleThreadScroll}>
          {loadError && !activeConversation?.messages?.length && (
            <div className="st-chat-load-error" role="alert"><ChatIcon name="info" size={16}/><span>{loadError}</span><button type="button" onClick={retryCurrentLoad}>Retry</button></div>
          )}
          {loadingHistory || loadingMessages ? (
            <div className="st-chat-loading"><span className="st-chat-loading__spinner"/><span>{loadingMessages ? 'Loading conversation…' : 'Loading your conversations…'}</span></div>
          ) : activeConversation?.messages?.length ? (
            <MessageThread messages={activeConversation.messages} sourceMap={sourceMap} onSourceSelect={openSource} onChoice={sendMessage} onRetry={(text, replies) => sendMessage(text, replies)} onReply={replyToMessage} onEdit={editAndResendMessage} selectedReplyIds={replyTargets.map((item) => item.id)} retrying={sending} userInitials={userInitials}/>
          ) : (
            <div className="st-chat-welcome">
              <div className="st-chat-welcome__orb"><span><SynTraceMark size={38}/></span></div>
              <span className="st-chat-welcome__eyebrow">JARVIS 5.1</span>
              <h2>See the context<br/><em>behind the work.</em></h2>
              <p>Ask about the projects and knowledge records you are authorized to access. Answers are generated from your company-scoped workspace.</p>
              <div className="st-chat-suggestions" aria-label="Suggested questions">
                {suggestedPrompts.map((item) => (
                  <button type="button" className="st-chat-suggestion" key={item.title} onClick={() => sendMessage(item.prompt)} disabled={sending}>
                    <span className="st-chat-suggestion__icon"><ChatIcon name={item.icon} size={16}/></span>
                    <span><strong>{item.title}</strong><small>{item.prompt}</small></span>
                    <ChatIcon name="arrow" size={15}/>
                  </button>
                ))}
              </div>
              <div className="st-chat-welcome__note"><span className="st-chat-status-dot"/> Connected to your authenticated workspace</div>
            </div>
          )}
        </div>
        {showLatestButton && <button type="button" className="st-chat-scroll-latest" onClick={scrollToLatest}><ChatIcon name="chevronDown" size={15}/>Jump to latest</button>}

        <div className="st-chat-main__composer">
          {canUseMeetingAgent && <div className={`st-chat-meeting-context ${meetingMode ? 'is-open' : ''}`}>
            <button type="button" className="st-chat-meeting-toggle" onClick={() => setMeetingMode((value) => !value)} aria-expanded={meetingMode} disabled={meetingPermissionLoading || !canUseMeetingAgent} title={!canUseMeetingAgent ? (meetingPermissionError || 'Meeting AI is unavailable for this account.') : 'Attach incremental meeting transcript context'}>
              <ChatIcon name="calendar" size={14}/><span>{meetingPermissionLoading ? 'Checking meeting access…' : meetingMode ? 'Meeting context attached' : 'Add live meeting context'}</span><b>{meetingMode ? '−' : '+'}</b>
            </button>
            {!meetingPermissionLoading && !canUseMeetingAgent && <small className="st-chat-meeting-unavailable" role="status">{meetingPermissionError || 'Your role needs Meetings.UseAgent. No transcript will be sent from this chat.'}</small>}
            {meetingMode && canUseMeetingAgent && <div className="st-chat-meeting-fields">
              <label>Meeting date<input type="date" value={meetingDate} onChange={(event) => setMeetingDate(event.target.value)}/></label>
              <label className="st-chat-meeting-transcript">New transcript segment only<textarea rows={3} maxLength={400000} value={meetingTranscript} onChange={(event) => setMeetingTranscript(event.target.value)} placeholder="Paste only the new transcript lines since your last message. The same chat keeps the selected project and meeting context."/></label>
              <small>Start by saying “This is a meeting” and name the project. If more than one project is available, the assistant will ask you to choose. Send each new transcript segment once; the backend retains context for this chat.</small>
              <div className="st-chat-meeting-actions">
                <button type="button" onClick={() => sendMessage('Review this new meeting transcript segment. Identify missing details, contradictions, risks and questions to ask the client.')} disabled={sending || !meetingTranscript.trim()}>Send transcript segment</button>
                <button type="button" onClick={() => sendMessage('The meeting is finished. Please wrap it up, submit the transcript for review, and list any questions to carry into the next meeting.')} disabled={sending || !meetingTranscript.trim()} title={!meetingTranscript.trim() ? 'Add the meeting transcript before finishing.' : 'Finish the meeting and submit the current transcript.'}>Finish meeting</button>
              </div>
            </div>}
          </div>}
          <ChatComposer onSend={sendMessage} disabled={false} sending={false} scope={projectName} focusKey={composerFocusKey} replyTargets={replyTargets} onRemoveReply={removeReplyTarget} onClearReplies={() => setReplyTargets([])}/>
          <div className="st-chat-service-note"><span className="st-chat-status-dot"/> Company-scoped context <i/> Answers use the access granted by your backend role</div>
        </div>
      </main>

      {contextMounted && <button type="button" className={`st-chat-context-scrim ${contextClosing ? 'is-closing' : ''}`} aria-label="Close source details" onClick={() => setContextOpen(false)}/>}
      {contextMounted && <ContextPanel className={contextClosing ? 'is-closing' : ''} sources={visibleSources} activeSourceId={selectedSourceId} onSelectSource={setSelectedSourceId} onClose={() => setContextOpen(false)} project={projectName}/>}
      {historyOpen && <button type="button" className="st-chat-mobile-scrim" aria-label="Close conversation history" onClick={() => setHistoryOpen(false)}/>}
      {deleteTarget && <div className="st-chat-confirm-scrim" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget && !deleteBusy) setDeleteTarget(null); }}>
        <section className="st-chat-confirm-dialog" role="alertdialog" aria-modal="true" aria-labelledby="st-chat-delete-title" aria-describedby="st-chat-delete-description">
          <span className="st-chat-confirm-dialog__icon"><ChatIcon name="trash" size={19}/></span>
          <h2 id="st-chat-delete-title">Delete conversation?</h2>
          <p id="st-chat-delete-description">“{deleteTarget.title}” will be removed from your conversation history. This can’t be undone.</p>
          {deleteError && <div className="st-chat-confirm-dialog__error" role="alert">{deleteError}</div>}
          <div className="st-chat-confirm-dialog__actions"><button type="button" onClick={() => setDeleteTarget(null)} disabled={deleteBusy}>Cancel</button><button type="button" className="is-danger" onClick={confirmDeleteConversation} disabled={deleteBusy}>{deleteBusy ? 'Deleting…' : 'Delete conversation'}</button></div>
        </section>
      </div>}
    </section>
  );
}
