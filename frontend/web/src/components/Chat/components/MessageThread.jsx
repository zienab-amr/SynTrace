import { useEffect, useRef, useState } from 'react';
import MessageBubble from './MessageBubble.jsx';

export default function MessageThread({ messages, sourceMap, onSourceSelect, onChoice, onRetry, onReply, onEdit, selectedReplyIds = [], retrying = false, userInitials, userAvatar }) {
  const lastMessage = messages[messages.length - 1];
  const previousLastMessageId = useRef(null);
  const [animatedMessageId, setAnimatedMessageId] = useState(null);
  useEffect(() => {
    if (lastMessage?.id && lastMessage.id !== previousLastMessageId.current) {
      previousLastMessageId.current = lastMessage.id;
      setAnimatedMessageId(lastMessage.id);
    }
  }, [lastMessage?.id]);
  const canChoose = lastMessage?.role === 'assistant' && lastMessage?.kind === 'backend';
  let previousUser = null;
  return (
    <div className="st-chat-thread" aria-live="polite" aria-relevant="additions text">
      <div className="st-chat-thread__date"><span/>CONVERSATION<span/></div>
      {messages.map((message, index) => {
        if(message.role==='user') previousUser=message;
        const retryTarget=previousUser;
        return (
          <MessageBubble
            key={message.id}
            message={message}
            sourceMap={sourceMap}
            onSourceSelect={onSourceSelect}
            onChoice={canChoose && message.id === lastMessage.id ? onChoice : undefined}
            onRetry={message.kind === 'error' && retryTarget?.text && !retryTarget.restricted ? () => onRetry?.(retryTarget.text, retryTarget.replyTo || []) : undefined}
            onReply={onReply}
            onEdit={onEdit}
            retrying={retrying}
            userInitials={userInitials}
            userAvatar={userAvatar}
            animateIn={message.id === animatedMessageId}
            replySelected={selectedReplyIds.includes(message.id)}
          />
        );
      })}
    </div>
  );
}
