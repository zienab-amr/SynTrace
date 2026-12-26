import { useEffect, useRef, useState } from 'react';

const COMPACT_SOURCE_COUNT = 3;
import ChatIcon from './ChatIcons.jsx';
import { JarvisAvatar, JarvisPortrait } from '../../Jarvis/JarvisCompanion.jsx';
import MessageContent from './MessageContent.jsx';
import { JarvisWave } from '../../Jarvis/JarvisHero.jsx';

function copyFallback(text) {
  const textarea = document.createElement('textarea');
  textarea.value = text;
  textarea.setAttribute('readonly', '');
  textarea.style.position = 'fixed';
  textarea.style.opacity = '0';
  textarea.style.pointerEvents = 'none';
  document.body.appendChild(textarea);
  textarea.select();
  textarea.setSelectionRange(0, textarea.value.length);
  const copied = document.execCommand('copy');
  textarea.remove();
  if (!copied) throw new Error('Clipboard access was denied.');
}

function useCopyStatus() {
  const [status, setStatus] = useState('idle');
  const timer = useRef(null);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  const copy = async (text) => {
    try {
      if (navigator.clipboard?.writeText) {
        try { await navigator.clipboard.writeText(text); }
        catch { copyFallback(text); }
      } else copyFallback(text);
      setStatus('copied');
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setStatus('idle'), 1800);
    } catch {
      setStatus('failed');
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setStatus('idle'), 2500);
    }
  };
  return [status, copy];
}

function ReplyAction({ onReply, selected = false }) {
  if (!onReply) return null;
  return <button type="button" className={`st-chat-message-action ${selected ? 'is-selected' : ''}`} onClick={onReply} aria-pressed={selected} title={selected ? 'Message added to multi-reply' : 'Add this message to multi-reply'}><ChatIcon name={selected ? 'check' : 'reply'} size={14}/><span>{selected ? 'Added' : 'Reply'}</span></button>;
}

function AssistantMessage({ message, sourceMap, onSourceSelect, onChoice, onRetry, onReply, retrying = false, style, animateIn = false, replySelected = false }) {
  const [copyStatus, copyAnswer] = useCopyStatus();
  const [showAllSources, setShowAllSources] = useState(false);
  const citedSources = (message.sourceIds || []).map((id) => sourceMap[id]).filter(Boolean);
  const plainText = message.text || [message.intro, message.summary, ...(message.findings || []).map((item) => `${item.title}. ${item.body}`), ...(message.nextSteps || [])].filter(Boolean).join('\n\n');

  if (message.kind === 'pending') {
    return (
      <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} aria-live="polite" style={style}>
        <div className="st-chat-message__avatar jarvis-message-avatar jarvis-message-avatar--thinking"><JarvisPortrait state="thinking"/></div>
        <div className="st-chat-message__body">
          <div className="st-chat-message__byline"><strong>Jarvis</strong><span className="st-chat-message__mode">Working</span></div>
          <div className="st-chat-thinking"><JarvisWave active/><span>{message.text || 'Searching your workspace…'}</span></div>
        </div>
      </article>
    );
  }

  if (message.kind === 'restricted') {
    return (
      <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
        <div className="st-chat-message__avatar jarvis-message-avatar"><JarvisAvatar/></div>
        <div className="st-chat-message__body">
          <div className="st-chat-message__byline"><strong>Jarvis</strong><span className="st-chat-message__mode">Restricted</span></div>
          <div className="st-chat-local-notice" role="note"><ChatIcon name="shield" size={16}/><p>This answer is no longer available to your account because the records it used are outside your current permissions.</p></div>
        </div>
      </article>
    );
  }

  if (message.kind === 'error') {
    return (
      <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
        <div className="st-chat-message__avatar jarvis-message-avatar"><JarvisAvatar/></div>
        <div className="st-chat-message__body">
          <div className="st-chat-message__byline"><strong>Jarvis</strong><span className="st-chat-message__mode st-chat-message__mode--error">Couldn’t complete</span></div>
          <div className="st-chat-local-notice st-chat-error-notice"><ChatIcon name="info" size={16}/><p>{plainText}</p></div>
          <div className="st-chat-message-actions">
            {onRetry && <button type="button" className="st-chat-message-action is-primary" onClick={onRetry} disabled={retrying}><ChatIcon name="retry" size={14}/><span>{retrying ? 'Retrying…' : 'Try again'}</span></button>}
            <ReplyAction selected={replySelected} onReply={onReply ? () => onReply(message) : undefined}/>
          </div>
        </div>
      </article>
    );
  }

  return (
    <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
      <div className="st-chat-message__avatar jarvis-message-avatar"><JarvisAvatar state={message.kind === 'streaming' ? 'responding' : 'idle'}/></div>
      <div className="st-chat-message__body">
        <div className="st-chat-message__byline">
          <strong>Jarvis</strong>
          <span className="st-chat-message__mode">{message.kind === 'streaming' ? 'Generating…' : 'Workspace answer'}</span>
        </div>
        <div className="st-chat-answer">
          <MessageContent content={plainText}/>{message.kind === 'streaming' && <div className="jarvis-answer-wave"><JarvisWave active/><span>Receiving response…</span></div>}
          {citedSources.length > 0 && message.kind !== 'streaming' && (
            <div className="st-chat-citations">
              <span className="st-chat-citations__label">Sources</span>
              {(showAllSources ? citedSources : citedSources.slice(0, COMPACT_SOURCE_COUNT)).map((source) => (
                <button type="button" key={source.id} onClick={() => onSourceSelect?.(source.id)} title={`Open ${source.label}${source.lines ? ` · ${source.lines}` : ''}`}>
                  <ChatIcon name="file" size={13}/><span dir="ltr">{source.record}{source.lines ? `:${source.lines}` : ''}</span>
                </button>
              ))}
              {citedSources.length > COMPACT_SOURCE_COUNT && (
                <button type="button" className="st-chat-citations__toggle" aria-expanded={showAllSources} onClick={() => setShowAllSources((value) => !value)}>
                  {showAllSources ? 'View less' : `View more (+${citedSources.length - COMPACT_SOURCE_COUNT})`}
                </button>
              )}
            </div>
          )}
          {message.meeting && <div className="st-chat-meeting-meta"><ChatIcon name="calendar" size={13}/><span>{message.meeting.ended ? 'Meeting wrapped up' : 'Live meeting context'}{message.meeting.project ? ` · ${message.meeting.project}` : ''}{message.meeting.sourceId ? ` · Sent to review (${message.meeting.sourceId})` : ''}</span></div>}
          {message.choices?.length > 0 && onChoice && <div className="st-chat-choices"><strong>Choose a project or answer</strong>{message.choices.map((choice) => <button type="button" key={choice} onClick={() => onChoice(String(choice))}>{choice}</button>)}</div>}
          <div className="st-chat-answer__footnote"><ChatIcon name="shield" size={13}/> Retrieved using your authenticated workspace access</div>
        </div>
        {message.kind !== 'streaming' && <div className="st-chat-message-actions" aria-label="Assistant message actions">
          <button type="button" className="st-chat-message-action" onClick={() => copyAnswer(plainText)} title={copyStatus === 'failed' ? 'Clipboard access was denied' : 'Copy answer'}>
            <ChatIcon name={copyStatus === 'copied' ? 'check' : copyStatus === 'failed' ? 'info' : 'copy'} size={14}/><span>{copyStatus === 'copied' ? 'Copied' : copyStatus === 'failed' ? 'Unavailable' : 'Copy'}</span>
          </button>
          <ReplyAction selected={replySelected} onReply={onReply ? () => onReply(message) : undefined}/>
        </div>}
      </div>
    </article>
  );
}

export default function MessageBubble({ message, sourceMap, onSourceSelect, onChoice, onRetry, onReply, onEdit, retrying = false, userInitials = 'ST', userAvatar, style, animateIn = false, replySelected = false }) {
  const [copyStatus, copyText] = useCopyStatus();
  const [editing, setEditing] = useState(false);
  const [editDraft, setEditDraft] = useState(message.text || '');
  useEffect(() => {
    if (!editing) setEditDraft(message.text || '');
  }, [message.id, message.text, editing]);
  if (message.role === 'assistant') return <AssistantMessage message={message} sourceMap={sourceMap} onSourceSelect={onSourceSelect} onChoice={onChoice} onRetry={onRetry} onReply={onReply} retrying={retrying} style={style} animateIn={animateIn} replySelected={replySelected}/>;
  const submitEdit = (event) => {
    event.preventDefault();
    const nextText = editDraft.trim();
    if (!nextText || nextText === message.text || retrying || !onEdit) return;
    onEdit(message, nextText);
    setEditing(false);
  };
  return (
    <article className={`st-chat-message st-chat-message--user ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
      <div className="st-chat-message__body">
        <div className="st-chat-message__byline"><span>You</span><time>{message.time || 'Just now'}</time></div>
        {Array.isArray(message.replyTo) && message.replyTo.length > 0 && <div className="st-chat-reply-quote-list">{message.replyTo.map((reply, index) => <div className="st-chat-reply-quote" key={`${message.id}-reply-${index}`}><span>Replying to {reply.label || (reply.role === 'user' ? 'your message' : 'Jarvis')}</span><p>{reply.text}</p></div>)}</div>}
        {editing ? (
          <form className="st-chat-message-edit" onSubmit={submitEdit}>
            <textarea autoFocus dir="auto" rows={Math.min(7, Math.max(2, editDraft.split('\n').length))} maxLength={2000} value={editDraft} onChange={(event) => setEditDraft(event.target.value)} aria-label="Edit your message" disabled={retrying}/>
            <p>Sending this revision adds a new turn. The original saved message stays in conversation history.</p>
            <div className="st-chat-message-edit__actions">
              <button type="button" onClick={() => { setEditDraft(message.text || ''); setEditing(false); }} disabled={retrying}>Cancel</button>
              <button type="submit" className="is-primary" disabled={retrying || !editDraft.trim() || editDraft.trim() === message.text}>{retrying ? 'Sending…' : 'Send revision'}</button>
            </div>
          </form>
        ) : <div className="st-chat-user-bubble" dir="auto">{message.text}</div>}
        {!editing && <div className="st-chat-message-actions st-chat-message-actions--user">
          <button type="button" className="st-chat-message-action" onClick={() => copyText(message.text || '')} title={copyStatus === 'failed' ? 'Clipboard access was denied' : 'Copy message'}>
            <ChatIcon name={copyStatus === 'copied' ? 'check' : copyStatus === 'failed' ? 'info' : 'copy'} size={13}/><span>{copyStatus === 'copied' ? 'Copied' : copyStatus === 'failed' ? 'Unavailable' : 'Copy'}</span>
          </button>
          {onEdit && <button type="button" className="st-chat-message-action" onClick={() => { setEditDraft(message.text || ''); setEditing(true); }} disabled={retrying} title="Edit and resend this message"><ChatIcon name="pencil" size={13}/><span>Edit</span></button>}
          <ReplyAction selected={replySelected} onReply={onReply ? () => onReply(message) : undefined}/>
        </div>}
      </div>
      <div className="st-chat-user-avatar">{userAvatar ? <img src={userAvatar} alt=""/> : userInitials}</div>
    </article>
  );
}
