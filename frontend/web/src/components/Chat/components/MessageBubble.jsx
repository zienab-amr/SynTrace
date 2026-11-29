import { useEffect, useRef, useState } from 'react';
import ChatIcon, { SynTraceMark } from './ChatIcons.jsx';
import MessageContent from './MessageContent.jsx';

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

function ReplyAction({ onReply }) {
  if (!onReply) return null;
  return <button type="button" className="st-chat-message-action" onClick={onReply} title="Reply to this message"><ChatIcon name="reply" size={14}/><span>Reply</span></button>;
}

function AssistantMessage({ message, sourceMap, onSourceSelect, onChoice, onRetry, onReply, retrying = false, style, animateIn = false }) {
  const [copyStatus, copyAnswer] = useCopyStatus();
  const citedSources = (message.sourceIds || []).map((id) => sourceMap[id]).filter(Boolean);
  const plainText = message.text || [message.intro, message.summary, ...(message.findings || []).map((item) => `${item.title}. ${item.body}`), ...(message.nextSteps || [])].filter(Boolean).join('\n\n');

  if (message.kind === 'pending') {
    return (
      <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} aria-live="polite" style={style}>
        <div className="st-chat-message__avatar"><SynTraceMark size={23}/></div>
        <div className="st-chat-message__body">
          <div className="st-chat-message__byline"><strong>SynTrace Intelligence</strong><span className="st-chat-message__mode">Working</span></div>
          <div className="st-chat-thinking"><span className="st-chat-thinking__dots" aria-hidden="true"><i/><i/><i/></span><span>{message.text || 'Searching your workspace…'}</span></div>
        </div>
      </article>
    );
  }

  if (message.kind === 'error') {
    return (
      <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
        <div className="st-chat-message__avatar"><SynTraceMark size={23}/></div>
        <div className="st-chat-message__body">
          <div className="st-chat-message__byline"><strong>SynTrace Intelligence</strong><span className="st-chat-message__mode st-chat-message__mode--error">Couldn’t complete</span></div>
          <div className="st-chat-local-notice st-chat-error-notice"><ChatIcon name="info" size={16}/><p>{plainText}</p></div>
          <div className="st-chat-message-actions">
            {onRetry && <button type="button" className="st-chat-message-action is-primary" onClick={onRetry} disabled={retrying}><ChatIcon name="retry" size={14}/><span>{retrying ? 'Retrying…' : 'Try again'}</span></button>}
            <ReplyAction onReply={onReply ? () => onReply(message) : undefined}/>
          </div>
        </div>
      </article>
    );
  }

  return (
    <article className={`st-chat-message st-chat-message--assistant ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
      <div className="st-chat-message__avatar"><SynTraceMark size={23}/></div>
      <div className="st-chat-message__body">
        <div className="st-chat-message__byline">
          <strong>SynTrace Intelligence</strong>
          <span className="st-chat-message__mode">Workspace answer</span>
        </div>
        <div className="st-chat-answer">
          <MessageContent content={plainText}/>
          {citedSources.length > 0 && (
            <div className="st-chat-citations">
              <span className="st-chat-citations__label">Sources</span>
              {citedSources.map((source) => (
                <button type="button" key={source.id} onClick={() => onSourceSelect?.(source.id)} title={`Open ${source.label}`}>
                  <ChatIcon name="file" size={13}/>{source.record}
                </button>
              ))}
            </div>
          )}
          {message.meeting && <div className="st-chat-meeting-meta"><ChatIcon name="calendar" size={13}/><span>{message.meeting.ended ? 'Meeting wrapped up' : 'Live meeting context'}{message.meeting.project ? ` · ${message.meeting.project}` : ''}{message.meeting.sourceId ? ` · Sent to review (${message.meeting.sourceId})` : ''}</span></div>}
          {message.choices?.length > 0 && onChoice && <div className="st-chat-choices"><strong>Choose a project or answer</strong>{message.choices.map((choice) => <button type="button" key={choice} onClick={() => onChoice(String(choice))}>{choice}</button>)}</div>}
          <div className="st-chat-answer__footnote"><ChatIcon name="shield" size={13}/> Retrieved using your authenticated workspace access</div>
        </div>
        <div className="st-chat-message-actions" aria-label="Assistant message actions">
          <button type="button" className="st-chat-message-action" onClick={() => copyAnswer(plainText)} title={copyStatus === 'failed' ? 'Clipboard access was denied' : 'Copy answer'}>
            <ChatIcon name={copyStatus === 'copied' ? 'check' : copyStatus === 'failed' ? 'info' : 'copy'} size={14}/><span>{copyStatus === 'copied' ? 'Copied' : copyStatus === 'failed' ? 'Unavailable' : 'Copy'}</span>
          </button>
          <ReplyAction onReply={onReply ? () => onReply(message) : undefined}/>
        </div>
      </div>
    </article>
  );
}

export default function MessageBubble({ message, sourceMap, onSourceSelect, onChoice, onRetry, onReply, retrying = false, userInitials = 'ST', style, animateIn = false }) {
  const [copyStatus, copyText] = useCopyStatus();
  if (message.role === 'assistant') return <AssistantMessage message={message} sourceMap={sourceMap} onSourceSelect={onSourceSelect} onChoice={onChoice} onRetry={onRetry} onReply={onReply} retrying={retrying} style={style} animateIn={animateIn}/>;
  return (
    <article className={`st-chat-message st-chat-message--user ${animateIn ? 'st-chat-message--arrive' : ''}`} style={style}>
      <div className="st-chat-message__body">
        <div className="st-chat-message__byline"><span>You</span><time>{message.time || 'Just now'}</time></div>
        {message.replyTo && <div className="st-chat-reply-quote"><span>Replying to {message.replyTo.label}</span><p>{message.replyTo.text}</p></div>}
        <div className="st-chat-user-bubble">{message.text}</div>
        <div className="st-chat-message-actions st-chat-message-actions--user">
          <button type="button" className="st-chat-message-action" onClick={() => copyText(message.text || '')} title={copyStatus === 'failed' ? 'Clipboard access was denied' : 'Copy message'}>
            <ChatIcon name={copyStatus === 'copied' ? 'check' : copyStatus === 'failed' ? 'info' : 'copy'} size={13}/><span>{copyStatus === 'copied' ? 'Copied' : 'Copy'}</span>
          </button>
          <ReplyAction onReply={onReply ? () => onReply(message) : undefined}/>
        </div>
      </div>
      <div className="st-chat-user-avatar">{userInitials}</div>
    </article>
  );
}
