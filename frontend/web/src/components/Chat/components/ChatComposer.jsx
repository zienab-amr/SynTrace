import { useEffect, useRef } from 'react';
import ChatIcon from './ChatIcons.jsx';

const MAX_LENGTH = 2000;

export default function ChatComposer({ onSend, disabled = false, scope = 'your workspace', sending = false, generating = false, onStop, stopping = false, focusKey = 0, value = '', onValueChange, replyTargets = [], onRemoveReply, onClearReplies }) {
  const textareaRef = useRef(null);

  useEffect(() => {
    if (focusKey > 0) textareaRef.current?.focus({ preventScroll: true });
  }, [focusKey]);

  useEffect(() => { const node=textareaRef.current; if(node){node.style.height='auto';node.style.height=`${Math.min(node.scrollHeight,132)}px`;} }, [value]);

  const submit = () => {
    const text = value.trim();
    if (!text || disabled) return;
    if (onSend(text) === false) return;
    onValueChange?.('');
    if (textareaRef.current) textareaRef.current.style.height = 'auto';
  };

  const handleKeyDown = (event) => {
    if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) {
      event.preventDefault();
      submit();
    }
  };

  const resize = (event) => {
    onValueChange?.(event.target.value);
    event.target.style.height = 'auto';
    event.target.style.height = `${Math.min(event.target.scrollHeight, 180)}px`;
  };

  return (
    <div className="st-chat-composer-wrap">
      <div className={`st-chat-composer ${replyTargets.length ? 'has-reply' : ''}`}>
        {replyTargets.length > 0 && <div className="st-chat-composer-replies" aria-label={`${replyTargets.length} selected messages to reply to`}>
          <div className="st-chat-composer-replies__head"><strong><ChatIcon name="reply" size={13}/> Replying to {replyTargets.length} {replyTargets.length === 1 ? 'message' : 'messages'}</strong><button type="button" onClick={onClearReplies} aria-label="Clear all replies">Clear all</button></div>
          {replyTargets.map((target, index) => <div className="st-chat-composer-reply" key={target.id}>
            <span className="st-chat-composer-reply__icon"><ChatIcon name="reply" size={14}/></span>
            <span className="st-chat-composer-reply__copy"><strong>{target.role === 'user' ? 'Your message' : 'Jarvis'} · {index + 1}</strong><small>{String(target.text || '').slice(0, 220)}</small></span>
            <button type="button" onClick={() => onRemoveReply?.(target.id)} aria-label={`Remove reply ${index + 1}`} title="Remove reply"><ChatIcon name="close" size={15}/></button>
          </div>)}
        </div>}
        <textarea
          ref={textareaRef}
          rows={1}
          value={value}
          onChange={resize}
          onKeyDown={handleKeyDown}
          placeholder="Ask Jarvis about your workspace…"
          aria-label="Message Jarvis"
          maxLength={MAX_LENGTH}
          readOnly={disabled}
          dir="auto"
        />
        <div className="st-chat-composer__toolbar">
          <span className="st-chat-context-badge" title="Project access is determined by backend authorization">
            <ChatIcon name="shield" size={14}/><span>Workspace access</span><i/>
          </span>
          <span className="st-chat-composer__hint">Enter to send · Shift + Enter for a new line</span>
          {value.length >= 1200 && <span className={`st-chat-composer__count ${value.length >= MAX_LENGTH ? 'is-limit' : ''}`}>{value.length.toLocaleString()} / {MAX_LENGTH.toLocaleString()}</span>}
          {generating && onStop && <button type="button" className="st-chat-stop" onClick={onStop} disabled={stopping} aria-label={stopping ? 'Stopping generation' : 'Stop generation'} title="Stop generation (cancels the request on the server)">
            <svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2" fill="currentColor"/></svg>
          </button>}
          <button type="button" className={`st-chat-send ${sending ? 'is-sending' : ''}`} onClick={submit} disabled={!value.trim() || disabled} aria-label={sending ? 'Sending message' : 'Send message'} title={sending ? 'Sending message…' : 'Send message'}>
            {sending ? <span className="st-chat-send-spinner"/> : <ChatIcon name="arrowUp" size={18} strokeWidth={2.1}/>}
          </button>
        </div>
      </div>
      <p className="st-chat-composer-caption">Jarvis can make mistakes. Verify important information against your source records.</p>
    </div>
  );
}
