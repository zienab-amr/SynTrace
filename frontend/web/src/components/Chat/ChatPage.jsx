import { useEffect, useMemo, useRef, useState } from 'react';
import ChatIcon from './components/ChatIcons.jsx';
import JarvisHero from '../Jarvis/JarvisHero.jsx';
import { JarvisWave } from '../Jarvis/JarvisHero.jsx';
import { useJarvisVoice } from '../Jarvis/useJarvisVoice.js';
import './jarvis-active-chat.css';
import ChatSidebar from './components/ChatSidebar.jsx';
import ChatHeader from './components/ChatHeader.jsx';
import MessageThread from './components/MessageThread.jsx';
import ChatComposer from './components/ChatComposer.jsx';
import ContextPanel from './components/ContextPanel.jsx';
import { chatService, interpretStreamEvent } from '../../services/chatService.js';
import { useProjectStatusEvent } from '../../realtime/RealtimeProvider.jsx';
import { PROJECT_HUB_EVENTS } from '../../realtime/hubContract.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { classifyError, isSilentError } from '../../lib/errors.js';
import { consumePendingDeepLink } from '../../lib/deepLink.js';
import { secureUuid } from '../../lib/secureUuid.js';
import { usePermissions } from '../../context/PermissionsContext.jsx';
import { PK } from '../../config/permissionKeys.js';
import { getMeetingPermissions } from '../../services/meetingAIService.js';
import { suggestedPrompts } from './data/chatDemoData.js';
import './chat.css';

// Server-side conversation API (rename, pin, history and delete all live on the backend).
const listConversations = () => chatService.listConversations();
const getConversationMessages = (id) => chatService.getMessages(id);
const deleteConversation = (id) => chatService.deleteConversation(id);

function localDateValue() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
}

function initialsFor(user) {
  const value = user?.name || user?.email?.split('@')[0] || 'ST';
  return value.split(/[\s._-]+/).filter(Boolean).slice(0, 2).map((part) => part[0]).join('').toUpperCase();
}

const uuid = () => secureUuid();

function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function unwrapPayload(value) {
  let current = value;
  for (let depth = 0; depth < 3; depth += 1) {
    if (!current || typeof current !== 'object' || Array.isArray(current)) break;
    const nested = current.data ?? current.Data ?? current.result ?? current.Result ?? current.payload ?? current.Payload;
    if (!nested || nested === current) break;
    current = nested;
  }
  return current;
}
function unwrapItems(value, keys = []) {
  const current = unwrapPayload(value);
  if (Array.isArray(current)) return current;
  for (const key of [...keys, 'items', 'results']) {
    const items = current?.[key] ?? current?.[key[0].toUpperCase()+key.slice(1)];
    if (Array.isArray(items)) return items;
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
    pinned: Boolean(read(raw, 'isPinned', 'IsPinned') ?? read(raw, 'pinned', 'Pinned')),
    messages: [],
    isDraft: false,
  };
}
function mapLinks(links, messageId) {
  return (Array.isArray(links) ? links : []).map((link, index) => {
    const key = read(link, 'key', 'Key') || read(link, 'path', 'Path') || read(link, 'title', 'Title') || `Source ${index + 1}`;
    const rawUrl = read(link, 'url', 'Url') || '';
    let url = '';
    // Only https links the backend returned for an authorized source are ever opened.
    try { const parsed = new URL(rawUrl); if (parsed.protocol === 'https:' && !parsed.username && !parsed.password) url = parsed.href; }
    catch { /* A source key can be useful even when no safe browser URL is returned. */ }
    const startLine = Number(read(link, 'startLine', 'StartLine') ?? read(link, 'line', 'Line'));
    const endLine = Number(read(link, 'endLine', 'EndLine'));
    const lines = Number.isInteger(startLine) && startLine > 0 ? (Number.isInteger(endLine) && endLine > startLine ? `${startLine}-${endLine}` : String(startLine)) : '';
    const kind = String(read(link, 'kind', 'Kind') || read(link, 'type', 'Type') || '').toLowerCase();
    const isJira = /^[A-Z][A-Z0-9]+-\d+$/.test(key) || kind.includes('jira');
    const isCode = Boolean(lines) || kind.includes('code') || kind.includes('commit') || kind.includes('github') || kind.includes('pull');
    const snippet = read(link, 'snippet', 'Snippet') || read(link, 'excerpt', 'Excerpt');
    return {
      id: `${messageId}-source-${index}`,
      type: isJira ? 'Jira reference' : isCode ? 'Code reference' : kind.includes('meeting') ? 'Meeting note' : 'Source reference',
      label: read(link, 'title', 'Title') || key,
      record: key,
      lines,
      project: read(link, 'repository', 'Repository') || read(link, 'project', 'Project') || 'Accessible workspace',
      date: 'Referenced in this answer',
      snippet: typeof snippet === 'string' && snippet ? snippet.slice(0, 600) : (url ? 'This source link was returned by the Jarvis service.' : 'The assistant returned this source key without a browser URL.'),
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
    if (!id) return;
    const question = String(read(raw, 'question', 'Question') || '');
    const rawExcerpts = read(raw, 'quotedExcerpts', 'QuotedExcerpts');
    const replies = Array.isArray(rawExcerpts) ? rawExcerpts.filter(value => typeof value === 'string').slice(0,5).map(text=>({role:'assistant',label:'Quoted context',text:text.slice(0,220)})) : [];
    const answer = read(raw, 'answer', 'Answer') || '';
    const status = String(read(raw, 'status', 'Status') || 'pending').toLowerCase();
    const createdAt = read(raw, 'createdAt', 'CreatedAt');
    const restricted = Boolean(read(raw, 'restricted', 'Restricted') ?? read(raw, 'isRestricted', 'IsRestricted')) || ['restricted', 'redacted', 'forbidden'].includes(status);
    if (restricted) {
      // The server withheld this turn (its sources are outside the caller's current permissions). Nothing is guessed or cached.
      messages.push({ id: `${id}-question`, persistedMessageId: id, role: 'user', text: 'Restricted message', restricted: true, time: formatTime(createdAt), replyTo: [] });
      messages.push({ id, role: 'assistant', kind: 'restricted', text: '', status: 'restricted', sourceIds: [], choices: [], meeting: null, time: formatTime(createdAt) });
      return;
    }
    const links = mapLinks(read(raw, 'links', 'Links'), id);
    links.forEach((source) => { sourceMap[source.id] = source; });
    messages.push({ id: `${id}-question`, persistedMessageId: id, role: 'user', text: question, status, time: formatTime(createdAt), replyTo: replies });
    const meeting = read(raw, 'meeting', 'Meeting') || null;
    const choices = read(raw, 'choices', 'Choices') || read(meeting, 'choices', 'Choices') || [];
    messages.push({
      id,
      role: 'assistant',
      kind: status === 'answered' ? 'backend' : (status === 'failed' || status === 'cancelled' || status === 'canceled') ? 'error' : 'pending',
      text: answer || (status === 'failed' ? 'This answer could not be generated. You can send the question again.' : (status === 'cancelled' || status === 'canceled') ? 'Generation was stopped. You can send the question again.' : 'The request is still being processed.'),
      status,
      sourceIds: links.map((source) => source.id),
      choices: Array.isArray(choices) ? choices : [],
      meeting,
      time: formatTime(createdAt),
    });
  });
  return { messages, sourceMap };
}

export default function ChatPage({ currentUser, userAvatar, companionState = 'idle', onCompanionState, companion }) {
  const [conversations, setConversations] = useState([]);
  const [replyTargets, setReplyTargets] = useState([]);
  const [activeId, updateActiveId] = useState(null);
  const selectionRef = useRef(null);
  const setActiveId = (id) => { selectionRef.current = id; updateActiveId(id); };
  const [historySearch, setHistorySearch] = useState('');
  const [historyActionNotice, setHistoryActionNotice] = useState('');
  const [contextOpen, setContextOpen] = useState(false);
  const [contextMounted, setContextMounted] = useState(false);
  const [contextClosing, setContextClosing] = useState(false);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [sidebarHidden, setSidebarHidden] = useState(true);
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
  const pendingRequestRef = useRef({ firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: 0 });
  const inFlightKeysRef = useRef(new Set());
  const [stopping, setStopping] = useState(false);
  const scopeEpoch = useRef(0);
  const [drafts, setDrafts] = useState({});
  const [draftEpoch, setDraftEpoch] = useState(0);

  useEffect(() => () => { scopeEpoch.current += 1; pendingRequestRef.current.controller?.abort(); pendingRequestRef.current.version += 1; }, []);

  // Logout, account/organization switch or permission change: nothing from the previous scope may stay on screen.
  useEffect(() => sessionScope.registerCache(() => {
    scopeEpoch.current += 1;
    pendingRequestRef.current.controller?.abort();
    pendingRequestRef.current = { firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: pendingRequestRef.current.version + 1 };
    inFlightKeysRef.current.clear();
    setDrafts({}); setDraftEpoch(n=>n+1); setConversations([]); setSourceMap({}); setSelectedSourceId(''); updateActiveId(null); setReplyTargets([]); setSending(false); setStopping(false);
  }), []);

  useEffect(() => sessionScope.subscribe(({ kind }) => {
    if (kind === 'reset') selectionRef.current = null;
  }), []);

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
    if (typeof window === 'undefined' || !window.matchMedia) return undefined;
    const media = window.matchMedia('(max-width: 850px)');
    const updateLayout = (event) => setIsCompactChatLayout(event.matches);
    setIsCompactChatLayout(media.matches);
    media.addEventListener?.('change', updateLayout);
    return () => media.removeEventListener?.('change', updateLayout);
  }, []);
  const activeConversation = (conversations.find((item) => item.id === activeId) || null);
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
    const epoch=scopeEpoch.current;
    const raw = await listConversations();
    if(epoch!==scopeEpoch.current) return [];
    const mapped = unwrapItems(raw, ['conversations']).map(mapConversation).filter((item) => item.id);
    setConversations((current) => {
      const drafts = current.filter((item) => item.isDraft);
      const byId = new Map(current.filter((item) => !item.isDraft).map((item) => [item.id, item]));
      return [...mapped.map((item) => ({ ...item, messages: byId.get(item.id)?.messages || [] })), ...drafts];
    });
    return mapped;
  };

  const reloadActiveMessages = async () => {
    if (!can(PK.Assistant.ReadHistory) || !activeId || activeConversation?.isDraft) return;
    const id = activeId;
    const epoch=scopeEpoch.current;
    if(pendingRequestRef.current.controller) return;
    try {
      const mapped = mapServerMessages(await getConversationMessages(id));
      if(epoch!==scopeEpoch.current || pendingRequestRef.current.controller) return;
      setSourceMap((current) => ({ ...current, ...mapped.sourceMap }));
      setConversations((current) => current.map((item) => (item.id === id ? { ...item, messages: mapped.messages } : item)));
    } catch (error) { if (!isSilentError(error)) setLoadError(errorText(error)); }
  };
  // NotificationHub only reports notification changes. Assistant completion is a separate,
  // ID-only hint on ProjectStatusHub; always reload protected conversation data over REST.
  useProjectStatusEvent(PROJECT_HUB_EVENTS.assistantAnswerReady, (notice) => {
    refreshHistory().catch(() => {});
    if (!notice?.conversationId || notice.conversationId === activeId) reloadActiveMessages();
  });
  useEffect(() => {
    const onReconnected = () => { refreshHistory().catch(() => {}); reloadActiveMessages(); };
    window.addEventListener('st:realtime-reconnected', onReconnected);
    window.addEventListener('st:project-status-reconnected', onReconnected);
    return () => {
      window.removeEventListener('st:realtime-reconnected', onReconnected);
      window.removeEventListener('st:project-status-reconnected', onReconnected);
    };
  }); // eslint-disable-line react-hooks/exhaustive-deps

  // Effective permissions changed: drop every cached answer and source, then reload what the account may still read.
  useEffect(() => {
    const onChanged = () => {
      scopeEpoch.current += 1;
      pendingRequestRef.current.controller?.abort();
      pendingRequestRef.current = {controller:null,version:pendingRequestRef.current.version+1};
      inFlightKeysRef.current.clear(); setSending(false); setStopping(false); setReplyTargets([]); setDrafts({}); setDraftEpoch(n=>n+1);
      setConversations((items) => items.filter((item) => !item.isDraft || (item.messages || []).length === 0).map((item) => (item.isDraft ? item : { ...item, messages: [] })));
      setSourceMap({});
      setSelectedSourceId('');
      setPermissionsVersion((value) => value + 1);
    };
    window.addEventListener('st:permissions-changed', onChanged);
    return () => window.removeEventListener('st:permissions-changed', onChanged);
  }); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (permissions.loading) return undefined;
    if (!can(PK.Assistant.ReadHistory)) { setActiveId(null); setLoadingHistory(false); setConversations((items) => items.filter((item) => item.isDraft)); return undefined; }
    let alive = true;
    const epoch = scopeEpoch.current;
    setLoadingHistory(true);
    listConversations()
      .then((raw) => {
        if (!alive || epoch !== scopeEpoch.current) return;
        const mapped = unwrapItems(raw, ['conversations']).map(mapConversation).filter((item) => item.id);
        setConversations(mapped);
        const deepLink = consumePendingDeepLink('assistant');
        const wanted = deepLink?.params?.conversationId || selectionRef.current;
        setActiveId(wanted && mapped.some((item) => item.id === wanted) ? wanted : mapped[0]?.id || null);
      })
      .catch((error) => { if (alive) setLoadError(errorText(error)); })
      .finally(() => { if (alive) setLoadingHistory(false); });
    return () => { alive = false; };
  }, [permissions.loading, permissions.revision, permissionsVersion]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!can(PK.Assistant.ReadHistory) || !activeId || activeConversation?.isDraft) {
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
        if (pendingRequestRef.current.controller) { pollTimer=window.setTimeout(()=>loadMessages(attempt),1000); return; }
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
  }, [activeId, permissionsVersion, permissions.revision]);

  const companionRequestRef = useRef(false);
  const lastAssistant = activeConversation?.messages?.findLast((entry) => entry.role === 'assistant');
  const voice = useJarvisVoice(lastAssistant, sending, activeId);
  const greetingName = (currentUser?.name || currentUser?.firstName || '').trim().split(/\s+/)[0];
  useEffect(() => {
    if (!onCompanionState) return;
    const wasSending = companionRequestRef.current;
    companionRequestRef.current = sending;
    if (sending && !wasSending && lastAssistant?.kind !== 'streaming') {
      onCompanionState('listening');
      const timer = window.setTimeout(() => onCompanionState('thinking'), 320);
      return () => window.clearTimeout(timer);
    }
    if (sending) onCompanionState(lastAssistant?.kind === 'streaming' ? 'responding' : 'thinking');
    else if (wasSending) onCompanionState(lastAssistant?.kind === 'error' ? 'error' : lastAssistant?.kind === 'backend' ? 'success' : 'idle');
    else onCompanionState('idle');
  }, [sending, lastAssistant?.kind, lastAssistant?.id, onCompanionState]);
  useEffect(() => () => onCompanionState?.('idle'), [onCompanionState]);
  const lastMessageText = activeConversation?.messages?.[activeConversation.messages.length - 1]?.text;
  useEffect(() => {
    const root = threadRef.current;
    if (!root || !shouldStickToBottomRef.current) return;
    root.scrollTop = root.scrollHeight;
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
    threadRef.current?.scrollTo({ top: threadRef.current.scrollHeight, behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches || document.documentElement.dataset.reducedMotion === 'true' ? 'auto' : 'smooth' });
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
    if (pendingRequestRef.current.controller) { setHistoryActionNotice('Wait for the current answer or stop generation before switching chats.'); return; }
    pendingRequestRef.current.controller?.abort();
    pendingRequestRef.current = { firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: pendingRequestRef.current.version + 1 };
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
    if (pendingRequestRef.current.controller) { setHistoryActionNotice('Wait for the current answer or stop generation before starting a new chat.'); return; }
    pendingRequestRef.current.controller?.abort();
    pendingRequestRef.current = { firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: pendingRequestRef.current.version + 1 };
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
    if (!question || question.length>2000 || !can(PK.Assistant.Use) || pendingRequestRef.current.controller || loadingHistory || loadingMessages || stopping) return false;
    const selectedReplies = Array.isArray(replyOverride) ? replyOverride : replyTargets;
    const transcriptPart = meetingMode ? meetingTranscript.trim() : '';
    if (transcriptPart && !canUseMeetingAgent) {
      setLoadError(meetingPermissionError || 'Your role does not have Meetings.UseAgent. The transcript was not sent.');
      return false;
    }

    let conversation = activeConversation;
    if (!conversation) {
      conversation = newDraft();
      setConversations((items) => [conversation, ...items]);
      setActiveId(conversation.id);
    }

    // Duplicate-submit guard: the same text for the same conversation/edit target cannot be in flight twice
    // (double click, Enter held down, retry while a request is still running).
    const dedupeKey = `${conversation.id}|${requestOptions.editedMessageId || ''}|${question}`;
    if (inFlightKeysRef.current.has(dedupeKey)) return false;
    inFlightKeysRef.current.add(dedupeKey);

    const tempId = `pending-${uuid()}`;
    const clientMessageId = uuid();
    const pendingState = pendingRequestRef.current;
    const appendToMessageId = requestOptions.editedMessageId ? undefined : (requestOptions.appendToMessageId || (pendingState.controller ? pendingState.firstClientMessageId : undefined));
    // Appending to a running turn: stop READING the previous stream (the server merges via appendToMessageId).
    if (pendingState.controller) pendingState.controller.abort();
    const controller = new AbortController();
    const requestVersion = pendingState.version + 1;
    const draftId = conversation.id;
    pendingRequestRef.current = { firstClientMessageId: appendToMessageId || clientMessageId, clientMessageId, conversationId: conversation.isDraft ? null : conversation.id, messageId: null, controller, version: requestVersion, tempId, draftId };
    const isCurrent = () => pendingRequestRef.current.version === requestVersion;

    const userMessage = { id: `question-${tempId}`, role: 'user', text: question, time: 'Just now', replyTo: selectedReplies.map((item) => ({ role: item.role, label: item.role === 'user' ? 'your message' : 'Jarvis', text: String(item.text || '').slice(0, 220) })) };
    const pendingMessage = { id: tempId, role: 'assistant', kind: 'pending', text: 'Investigating the records available to your account…', sourceIds: [] };
    setConversations((items) => items.map((item) => item.id === draftId ? {
      ...item,
      title: item.isDraft && !item.customTitle ? (question.length > 48 ? `${question.slice(0, 45)}…` : question) : item.title,
      updated: 'Just now',
      messages: [...(item.messages || []), userMessage, pendingMessage],
    } : item));
    setSending(true);
    setReplyTargets([]);
    setLoadError('');
    setContextOpen(false);

    const patchAssistant = (patch) => {
      if (!isCurrent()) return;
      setConversations((items) => items.map((item) => item.id === draftId ? { ...item, messages: (item.messages || []).map((message) => (message.id === tempId ? { ...message, ...patch } : message)) } : item));
    };

    const payload = {
      question,
      conversationId: conversation.isDraft ? undefined : conversation.id,
      clientMessageId,
      ...(appendToMessageId ? { appendToMessageId } : {}),
      ...(requestOptions.editedMessageId ? { editedMessageId: requestOptions.editedMessageId } : {}),
      // Reply / quoted context is structured data. It is never concatenated into the prompt text.
      quotedExcerpts: selectedReplies.map((item) => String(item.text || '').slice(0, 1000)).filter(Boolean).slice(0, 5),
      transcript: transcriptPart || null,
      meetingDate: transcriptPart ? meetingDate : null,
    };

    // Turns a final payload (stream `done` event or POST /ask response) into the persisted conversation state.
    const finalize = async (rawResult) => {
      if (!isCurrent()) return;
      const result = unwrapPayload(rawResult);
      const nestedConversation = read(result, 'conversation', 'Conversation');
      const serverId = read(result, 'conversationId', 'ConversationId') || read(nestedConversation, 'conversationId', 'ConversationId') || read(nestedConversation, 'id', 'Id') || pendingRequestRef.current.conversationId;
      if (!serverId) throw new Error('The assistant response did not include a saved conversation ID. The answer could not be attached to chat history.');
      const messageId = read(result, 'messageId', 'MessageId') || read(result, 'id', 'Id') || pendingRequestRef.current.messageId || tempId;
      const links = mapLinks(read(result, 'links', 'Links') || read(result, 'sources', 'Sources'), messageId);
      const answer = read(result, 'answer', 'Answer') || read(result, 'response', 'Response') || read(result, 'content', 'Content') || 'The assistant returned an empty answer.';
      const status = String(read(result, 'status', 'Status') || 'answered').toLowerCase();
      const meeting = read(result, 'meeting', 'Meeting') || null;
      const choices = read(result, 'choices', 'Choices') || read(meeting, 'choices', 'Choices') || [];
      const assistantMessage = {
        id: messageId, role: 'assistant',
        kind: status === 'pending' ? 'pending' : (status === 'failed' || status === 'cancelled') ? 'error' : 'backend',
        text: status === 'pending' ? (answer === 'The assistant returned an empty answer.' ? 'The assistant is still processing this request…' : answer) : answer,
        status, sourceIds: links.map((source) => source.id), choices: Array.isArray(choices) ? choices : [], meeting,
      };
      let carriedOver = null;
      setSourceMap((current) => ({ ...current, ...Object.fromEntries(links.map((source) => [source.id, source])) }));
      setConversations((items) => {
        const existing = items.find((item) => item.id === serverId);
        const target = existing || items.find((item) => item.id === draftId);
        carriedOver = target && target.isDraft ? { customTitle: target.customTitle ? target.title : '', pinned: Boolean(target.pinned) } : null;
        const baseMessages = (target?.messages || []).filter((message) => message.id !== tempId && message.kind !== 'pending' && message.kind !== 'streaming');
        const updated = {
          ...(target || conversation), id: serverId, isDraft: false, customTitle: false,
          title: target?.title || question.slice(0, 48), group: 'Today', updated: 'Just now',
          messages: [...baseMessages.map((message) => (message.id === `question-${tempId}` ? { ...message, persistedMessageId: messageId } : message)), assistantMessage],
        };
        return [updated, ...items.filter((item) => item.id !== draftId && item.id !== serverId)];
      });
      setActiveId(serverId);
      setSelectedSourceId(links[0]?.id || '');
      if (transcriptPart) setMeetingTranscript('');
      // A draft that was renamed or pinned before its first answer keeps those choices: persist them server-side now.
      if (carriedOver?.customTitle) chatService.renameConversation(serverId, carriedOver.customTitle).catch(() => {});
      if (carriedOver?.pinned) chatService.setPinned(serverId, true).catch(() => {});
      try {
        if (!can(PK.Assistant.ReadHistory)) return;
        await refreshHistory();
        if (!isCurrent()) return;
        const mappedHistory = mapServerMessages(await getConversationMessages(serverId));
        if (isCurrent()) {
          setSourceMap((current) => ({ ...current, ...mappedHistory.sourceMap }));
          setConversations((items) => items.map((item) => (item.id === serverId ? { ...item, messages: mappedHistory.messages } : item)));
        }
      } catch { /* The completed turn remains visible if the history refresh fails. */ }
    };

    // The connection dropped after the server may have accepted the question: read the persisted state instead of re-sending.
    const recoverFromServer = async () => {
      const serverId = pendingRequestRef.current.conversationId;
      if (!serverId) throw new Error('The connection was interrupted before the server confirmed the question. Nothing is retried automatically; check your history before sending it again.');
      patchAssistant({ text: 'Connection interrupted. Reconnecting to the saved answer…' });
      if (!can(PK.Assistant.ReadHistory)) throw new Error('History access is required to recover this response.');
      const mapped = mapServerMessages(await getConversationMessages(serverId));
      if (!isCurrent()) return;
      setSourceMap((current) => ({ ...current, ...mapped.sourceMap }));
      setConversations((items) => {
        const target = items.find((item) => item.id === serverId) || items.find((item) => item.id === draftId);
        const rest = items.filter((item) => item.id !== draftId && item.id !== serverId);
        return [{ ...(target || conversation), id: serverId, isDraft: false, messages: mapped.messages }, ...rest];
      });
      setActiveId(serverId); // the history effect keeps polling while the answer is still pending
      refreshHistory().catch(() => {});
    };

    let streamed = '';
    let streamLinks = null;
    let finalResult = null;
    let cancelled = false;
    let streamError = null;
    let sawEvent = false;
    try {
      try {
        await chatService.askStream(payload, {
          signal: controller.signal,
          onEvent: (event) => {
            if (!isCurrent()) return; // an old response can never write into another conversation
            const item = interpretStreamEvent(event);
            if (item.type !== 'ignored') sawEvent = true;
            if (item.type === 'accepted') {
              pendingRequestRef.current = { ...pendingRequestRef.current, conversationId: item.conversationId ?? pendingRequestRef.current.conversationId, messageId: item.messageId ?? pendingRequestRef.current.messageId };
            } else if (item.type === 'status') { if (!streamed && item.text) patchAssistant({ text: item.text }); }
            else if (item.type === 'delta') { streamed += item.text; patchAssistant({ kind: 'streaming', text: streamed }); }
            else if (item.type === 'sources') streamLinks = item.links;
            else if (item.type === 'done') finalResult = item.result || {};
            else if (item.type === 'cancelled') cancelled = true;
            else if (item.type === 'error') streamError = item;
          },
        });
      } catch (error) {
        // Older gateways without the stream endpoint: fall back to the plain ask. Same clientMessageId, so no duplicate.
        if (error?.name === 'HttpError' && [404, 405, 501].includes(error.status) && !sawEvent) finalResult = await chatService.ask(payload, { signal: controller.signal });
        else throw error;
      }
      if (!isCurrent()) return;
      if (cancelled) { patchAssistant({ kind: 'error', text: 'Generation was stopped. Your question is saved; you can send it again.' }); refreshHistory().catch(() => {}); return; }
      if (streamError) throw Object.assign(new Error(streamError.message), { status: streamError.status });
      if (finalResult) {
        const merged = unwrapPayload(finalResult) || {};
        await finalize({ ...merged, ...(streamed && !read(merged, 'answer', 'Answer') ? { answer: streamed } : {}), ...(streamLinks && !read(merged, 'links', 'Links') ? { links: streamLinks } : {}), conversationId: read(merged, 'conversationId', 'ConversationId') || pendingRequestRef.current.conversationId, messageId: read(merged, 'messageId', 'MessageId') || pendingRequestRef.current.messageId });
      } else await recoverFromServer();
    } catch (error) {
      if (!isCurrent() || isSilentError(error)) return;
      // A stream that broke mid-answer: show what arrived and recover from the persisted history, never auto-resend.
      if (['network', 'timeout', 'unknown'].includes(classifyError(error)) && (pendingRequestRef.current.conversationId || streamed)) {
        try { await recoverFromServer(); return; } catch { /* fall through to the error message */ }
      }
      const message = errorText(error);
      setLoadError(message);
      // A 403 means the permissions moved under an in-flight request: stop loading, never resend, and re-read history.
      if (error?.status === 403) refreshHistory().catch(() => {});
      setConversations((items) => items.map((item) => item.id === draftId ? {
        ...item, messages: [...(item.messages || []).filter((entry) => entry.id !== tempId), { ...pendingMessage, kind: 'error', text: message }],
      } : item));
    } finally {
      inFlightKeysRef.current.delete(dedupeKey);
      if (isCurrent()) {
        pendingRequestRef.current = { firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: requestVersion };
        setSending(false); setStopping(false);
      }
    }
  };

  // STOP: ask the backend to cancel (the real cancellation), then stop reading locally. AbortController alone would
  // leave the server generating and billing a response nobody will read.
  const stopGeneration = async () => {
    const state = pendingRequestRef.current;
    if (!state.controller || stopping) return;
    setStopping(true);
    let confirmed = true;
    try {
      if (state.conversationId && state.messageId) await chatService.cancelMessage(state.conversationId, state.messageId);
      else if (state.clientMessageId) await chatService.cancelRequest(state.clientMessageId);
    } catch (error) {
      // 404/409: already finished or already cancelled server-side. Anything else: we could not confirm the cancel.
      if (![404, 409].includes(error?.status)) confirmed = false;
    }
    if (pendingRequestRef.current.version !== state.version) return;
    state.controller.abort();
    const { tempId: stoppedTempId, draftId: stoppedDraftId } = state;
    setConversations((items) => items.map((item) => item.id === stoppedDraftId || item.id === state.conversationId ? { ...item, messages: (item.messages || []).map((message) => (message.id === stoppedTempId ? { ...message, kind: 'error', text: confirmed ? 'Generation was stopped. Your question is saved; you can send it again.' : 'Stop was requested but the server could not confirm it. Refresh the conversation to see whether an answer was saved.' } : message)) } : item));
    inFlightKeysRef.current.clear();
    pendingRequestRef.current = { firstClientMessageId: null, clientMessageId: null, conversationId: null, messageId: null, controller: null, version: state.version + 1 };
    setSending(false); setStopping(false);
    refreshHistory().catch(() => {});
  };

  const replyToMessage = (message) => {
    if (!message?.text || message.restricted) return;
    setReplyTargets((current) => current.some((item) => item.id === message.id) || current.length >= 5 ? current : [...current, message]);
    setComposerFocusKey((key) => key + 1);
  };
  const removeReplyTarget = (id) => setReplyTargets((current) => current.filter((item) => item.id !== id));

  // There is no standalone message PUT route. The Backend ask contract accepts editedMessageId
  // and rebuilds the assistant context from that point without trusting client-supplied history.
  const editAndResendMessage = (message, revisedText) => {
    if (message?.role !== 'user' || !revisedText?.trim() || !message.persistedMessageId) return;
    sendMessage(revisedText.trim(), message.replyTo || [], { editedMessageId: message.persistedMessageId });
  };

  const toggleConversationPin = async (id) => {
    const target = conversations.find((item) => item.id === id);
    if (!target) return;
    const next = !target.pinned;
    setConversations((items) => items.map((item) => (item.id === id ? { ...item, pinned: next } : item)));
    if (target.isDraft) return; // persisted when the first answer is saved
    try { await chatService.setPinned(id, next); }
    catch (error) {
      if (isSilentError(error)) return;
      setConversations((items) => items.map((item) => (item.id === id ? { ...item, pinned: !next } : item)));
      setHistoryActionNotice(`Could not ${next ? 'pin' : 'unpin'} this conversation: ${errorText(error)}`);
    }
  };

  const renameConversation = async (id, title) => {
    const clean = String(title || '').trim().slice(0, 80);
    const target = conversations.find((item) => item.id === id);
    if (!target || !clean || clean === target.title) return;
    const previous = target.title;
    setConversations((items) => items.map((item) => (item.id === id ? { ...item, title: clean, customTitle: item.isDraft } : item)));
    if (target.isDraft) return; // persisted when the first answer is saved
    try { await chatService.renameConversation(id, clean); }
    catch (error) {
      if (isSilentError(error)) return;
      setConversations((items) => items.map((item) => (item.id === id ? { ...item, title: previous } : item)));
      setHistoryActionNotice(`Could not rename this conversation: ${errorText(error)}`);
    }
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
    if(pendingRequestRef.current.controller) return;
    setLoadError('');
    if (!can(PK.Assistant.ReadHistory) || !activeId || activeConversation?.isDraft) {
      try { await refreshHistory(); } catch (error) { setLoadError(errorText(error)); }
      return;
    }
    const epoch=scopeEpoch.current;
    setLoadingMessages(true);
    try {
      const raw = await getConversationMessages(activeId);
      if(epoch!==scopeEpoch.current) return;
      const mapped = mapServerMessages(raw);
      setSourceMap((current) => ({ ...current, ...mapped.sourceMap }));
      setConversations((current) => current.map((item) => item.id === activeId ? { ...item, messages: mapped.messages } : item));
    } catch (error) { setLoadError(errorText(error)); }
    finally { setLoadingMessages(false); }
  };

  const requestDeleteConversation = (conversation) => {
    if(pendingRequestRef.current.controller) {setHistoryActionNotice('Stop generation before deleting a conversation.');return;}
    setDeleteTarget(conversation);
    setDeleteError('');
  };

  const confirmDeleteConversation = async () => {
    if (!deleteTarget || deleteBusy || pendingRequestRef.current.controller) return;
    const id = deleteTarget.id;
    setDeleteBusy(true);
    setDeleteError('');
    try {
      if (!deleteTarget.isDraft) await deleteConversation(id);
      const remaining = conversations.filter((item) => item.id !== id);
      setConversations(remaining);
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

  const composerKey=activeId || 'new';
  const composerBlocked = sending || stopping || loadingHistory || loadingMessages || !can(PK.Assistant.Use);
  const submitComposer = text => {
    if(composerBlocked || pendingRequestRef.current.controller || (meetingMode && meetingTranscript.trim() && !canUseMeetingAgent)) return false;
    sendMessage(text); return true;
  };
  return (
    <section className={`st-chat-page ${contextOpen ? 'st-chat-page--context-open' : ''} ${historyOpen ? 'st-chat-page--history-open' : ''} ${sidebarHidden && !isCompactChatLayout ? 'st-chat-page--sidebar-hidden' : ''}`} aria-label="Jarvis workspace AI">
      <ChatSidebar
        conversations={conversations}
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
          companion={<>{companion}<button type="button" className="jarvis-voice-control" aria-pressed={voice.enabled} onClick={()=>voice.toggle(greetingName)} title={voice.enabled?'Disable Jarvis voice':'Enable device-local Jarvis voice'}><span aria-hidden="true">{voice.enabled?'◖))':'◖'}</span> <span>{voice.enabled?'Voice on':'Voice off'}</span></button></>}
        />

        {!loadingHistory && !loadingMessages && !sending && !drafts[composerKey]?.trim() && !activeConversation?.messages?.length && <div className="jarvis-chat-hero-slot"><JarvisHero name={(currentUser?.name || [currentUser?.firstName,currentUser?.lastName].filter(Boolean).join(' '))} state="greeting"/></div>}
        {(voice.speaking || sending) && <div className="jarvis-live-status" role="status"><JarvisWave active/><span>{voice.speaking?'Jarvis is speaking':companionState==='responding'?'Jarvis is responding':'Jarvis is thinking…'}</span>{voice.speaking && <button type="button" onClick={voice.stop}>Stop audio</button>}</div>}
        {voice.notice && <div className="jarvis-voice-notice" role="status">{voice.notice}</div>}
        <div className="st-chat-main__body" ref={threadRef} onScroll={handleThreadScroll}>
          {loadError && (
            <div className="st-chat-load-error" role="alert"><ChatIcon name="info" size={16}/><span>{loadError}</span><button type="button" onClick={retryCurrentLoad}>Retry</button></div>
          )}
          {loadingHistory || loadingMessages ? (
            <div className="st-chat-loading"><span className="st-chat-loading__spinner"/><span>{loadingMessages ? 'Loading conversation…' : 'Loading your conversations…'}</span></div>
          ) : activeConversation?.messages?.length ? (
            <MessageThread messages={activeConversation.messages} sourceMap={sourceMap} onSourceSelect={openSource} onChoice={sendMessage} onRetry={(text, replies) => sendMessage(text, replies)} onReply={replyToMessage} onEdit={editAndResendMessage} selectedReplyIds={replyTargets.map((item) => item.id)} retrying={sending} userInitials={userInitials} userAvatar={userAvatar}/>
          ) : (
            <div className="st-chat-welcome">
              <div className="st-chat-suggestions" aria-label="Suggested questions">
                {suggestedPrompts.map((item) => (
                  <button type="button" className="st-chat-suggestion" key={item.title} onClick={() => sendMessage(item.prompt)} disabled={composerBlocked}>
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
          <ChatComposer key={draftEpoch} value={drafts[composerKey] || ''} onValueChange={value=>setDrafts(current=>({...current,[composerKey]:value}))} onSend={submitComposer} disabled={composerBlocked} sending={sending} generating={sending} onStop={stopGeneration} stopping={stopping} scope={projectName} focusKey={composerFocusKey} replyTargets={replyTargets} onRemoveReply={removeReplyTarget} onClearReplies={() => setReplyTargets([])}/>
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
