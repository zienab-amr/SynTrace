import { useEffect, useRef, useState } from 'react';
import ChatIcon from './ChatIcons.jsx';

const MAX_LENGTH = 2000;

export default function ChatComposer({ onSend, disabled = false, scope = 'your workspace', sending = false, focusKey = 0, replyTo = null, onClearReply }) {
  const [value, setValue] = useState('');
  const textareaRef = useRef(null);

  useEffect(() => {
    if (focusKey > 0) textareaRef.current?.focus({ preventScroll: true });
  }, [focusKey]);

  const submit = () => {
    const text = value.trim();
    if (!text || disabled) return;
    onSend(text);
    setValue('');
    if (textareaRef.current) textareaRef.current.style.height = 'auto';
  };

  const handleKeyDown = (event) => {
    if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) {
      event.preventDefault();
      submit();
    }
  };

  const resize = (event) => {
    setValue(event.target.value);
    event.target.style.height = 'auto';
    event.target.style.height = `${Math.min(event.target.scrollHeight, 180)}px`;
  };

  return (
    <div className="st-chat-composer-wrap">
      <div className={`st-chat-composer ${replyTo ? 'has-reply' : ''}`}>
        {replyTo && <div className="st-chat-composer-reply">
          <span className="st-chat-composer-reply__icon"><ChatIcon name="reply" size={14}/></span>
          <span className="st-chat-composer-reply__copy"><strong>Replying to {replyTo.role === 'user' ? 'your message' : 'SynTrace Intelligence'}</strong><small>{replyTo.text}</small></span>
          <button type="button" onClick={onClearReply} aria-label="Cancel reply" title="Cancel reply"><ChatIcon name="close" size={15}/></button>
        </div>}
        <textarea
          ref={textareaRef}
          rows={1}
          value={value}
          onChange={resize}
          onKeyDown={handleKeyDown}
          placeholder={`Message SynTrace about ${scope.toLowerCase()}…`}
          aria-label="Message SynTrace Intelligence"
          maxLength={MAX_LENGTH}
          disabled={disabled}
        />
        <div className="st-chat-composer__toolbar">
          <span className="st-chat-context-badge" title="Project access is determined by backend authorization">
            <ChatIcon name="shield" size={14}/><span>Workspace access</span><i/>
          </span>
          <span className="st-chat-composer__hint">Enter to send · Shift + Enter for a new line</span>
          {value.length >= 1200 && <span className={`st-chat-composer__count ${value.length >= MAX_LENGTH ? 'is-limit' : ''}`}>{value.length.toLocaleString()} / {MAX_LENGTH.toLocaleString()}</span>}
          <button type="button" className={`st-chat-send ${sending ? 'is-sending' : ''}`} onClick={submit} disabled={!value.trim() || disabled} aria-label={sending ? 'Sending message' : 'Send message'} title={sending ? 'Sending message…' : 'Send message'}>
            {sending ? <span className="st-chat-send-spinner"/> : <ChatIcon name="arrowUp" size={18} strokeWidth={2.1}/>}
          </button>
        </div>
      </div>
      <p className="st-chat-composer-caption">SynTrace can make mistakes. Verify important information against your source records.</p>
    </div>
  );
}
