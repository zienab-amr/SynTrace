import { useEffect, useRef, useState } from 'react';
import MessageBubble from './MessageBubble.jsx';

export default function MessageThread({ messages, sourceMap, onSourceSelect, onChoice, onRetry, onReply, onEdit, selectedReplyIds = [], retrying = false, userInitials }) {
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
  return (
    <div className="st-chat-thread" aria-live="polite" aria-relevant="additions text">
      <div className="st-chat-thread__date"><span/>CONVERSATION<span/></div>
      {messages.map((message, index) => {
        const previousUser = message.role === 'assistant'
          ? [...messages.slice(0, index)].reverse().find((item) => item.role === 'user')
          : null;
        return (
          <MessageBubble
            key={message.id}
            message={message}
            sourceMap={sourceMap}
            onSourceSelect={onSourceSelect}
            onChoice={canChoose && message.id === lastMessage.id ? onChoice : undefined}
            onRetry={message.kind === 'error' && previousUser?.text ? () => onRetry?.(previousUser.text, previousUser.replyTo || []) : undefined}
            onReply={onReply}
            onEdit={onEdit}
            retrying={retrying}
            userInitials={userInitials}
            animateIn={message.id === animatedMessageId}
            replySelected={selectedReplyIds.includes(message.id)}
          />
        );
      })}
    </div>
  );
}
