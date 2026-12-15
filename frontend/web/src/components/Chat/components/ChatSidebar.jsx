import { useMemo, useState } from 'react';
import { assetUrl } from '../../../lib/assetUrl.js';
import ChatIcon from './ChatIcons.jsx';

const groups = ['Today', 'Yesterday', 'Earlier'];

function ConversationRow({ item, active, onSelect, onTogglePin, onRename, onExport, onDelete, deleting }) {
  const [menuOpen, setMenuOpen] = useState(false);
  const [editing, setEditing] = useState(false);
  const [draftTitle, setDraftTitle] = useState(item.title);

  const saveRename = () => {
    const nextTitle = draftTitle.trim();
    if (nextTitle) onRename?.(item.id, nextTitle);
    setEditing(false);
    setMenuOpen(false);
  };

  return (
    <div className={`st-chat-history-row ${active ? 'is-active' : ''}`}>
      {editing ? (
        <form className="st-chat-history-rename" onSubmit={(event) => { event.preventDefault(); saveRename(); }}>
          <input autoFocus maxLength={80} value={draftTitle} onChange={(event) => setDraftTitle(event.target.value)} aria-label="Conversation name" onKeyDown={(event) => { if (event.key === 'Escape') setEditing(false); }}/>
          <button type="submit" title="Save name" aria-label="Save name" disabled={!draftTitle.trim()}><ChatIcon name="check" size={14}/></button>
          <button type="button" title="Cancel rename" aria-label="Cancel rename" onClick={() => { setDraftTitle(item.title); setEditing(false); }}><ChatIcon name="close" size={13}/></button>
        </form>
      ) : (
        <>
          <button type="button" className={`st-chat-history-item ${active ? 'is-active' : ''}`} title={item.title} onClick={() => onSelect(item.id)}>
            <ChatIcon name="message" size={15}/>
            <span className="st-chat-history-item__copy"><strong dir="auto">{item.title}</strong><small>{item.project}</small></span>
            {item.pinned && <ChatIcon name="pin" size={13} className="st-chat-history-pin"/>}
            {active && <span className="st-chat-history-item__active"/>}
          </button>
          <button type="button" className="st-chat-history-more" aria-label={`Actions for ${item.title}`} aria-expanded={menuOpen} title="Conversation actions" onClick={() => setMenuOpen((open) => !open)}>
            <ChatIcon name="moreVertical" size={16}/>
          </button>
          {menuOpen && <>
            <button type="button" className="st-chat-history-menu-scrim" aria-label="Close conversation actions" onClick={() => setMenuOpen(false)}/>
            <div className="st-chat-history-menu" role="menu">
              <button type="button" role="menuitem" onClick={() => { onTogglePin?.(item.id); setMenuOpen(false); }}><ChatIcon name="pin" size={14}/>{item.pinned ? 'Unpin conversation' : 'Pin conversation'}</button>
              <button type="button" role="menuitem" onClick={() => { setDraftTitle(item.title); setEditing(true); setMenuOpen(false); }}><ChatIcon name="pencil" size={14}/>Rename conversation</button>
              <button type="button" role="menuitem" onClick={() => { onExport?.(item); setMenuOpen(false); }}><ChatIcon name="download" size={14}/>Export as Markdown</button>
              <div className="st-chat-history-menu__divider"/>
              {onDelete && <button type="button" role="menuitem" className="is-danger" disabled={deleting} onClick={() => { onDelete(item); setMenuOpen(false); }}><ChatIcon name="trash" size={14}/>{deleting ? 'Deleting…' : 'Delete conversation'}</button>}
            </div>
          </>}
        </>
      )}
    </div>
  );
}

export default function ChatSidebar({ conversations, activeId, search, setSearch, onSelect, onNew, onClose, onDelete, onTogglePin, onRename, onExport, actionNotice = '', deletingId, isVisible = true }) {
  const [filter, setFilter] = useState('all');
  const term = search.trim().toLowerCase();
  const matches = useMemo(() => conversations.filter((item) => {
    const textMatch = !term || `${item.title} ${item.project}`.toLowerCase().includes(term);
    return textMatch && (filter === 'all' || item.pinned);
  }), [conversations, filter, term]);
  const pinned = matches.filter((item) => item.pinned);
  const unpinned = matches.filter((item) => !item.pinned);
  const renderRows = (items) => items.map((item) => (
    <ConversationRow
      key={item.id}
      item={item}
      active={activeId === item.id}
      onSelect={onSelect}
      onTogglePin={onTogglePin}
      onRename={onRename}
      onExport={onExport}
      onDelete={onDelete}
      deleting={deletingId === item.id}
    />
  ));

  return (
    <aside id="st-chat-conversation-history" className="st-chat-sidebar" aria-label="Conversation history" aria-hidden={!isVisible} inert={!isVisible}>
      <div className="st-chat-sidebar__top">
        <div className="st-chat-sidebar__brand">
          <span className="st-chat-sidebar__brand-mark"><img src={assetUrl('assets/syntrace-mark.webp')} alt="" aria-hidden="true" draggable="false"/></span>
          <span><strong>Jarvis</strong><small>Jarvis 5.1 · AI Assistant</small></span>
          <button type="button" className="st-chat-icon-btn st-chat-sidebar__close" aria-label="Close conversation list" onClick={onClose}><ChatIcon name="close" size={16}/></button>
        </div>
        <button type="button" className="st-chat-new-btn" onClick={onNew}><ChatIcon name="plus" size={16}/><span>New conversation</span></button>
        <label className="st-chat-list-search">
          <ChatIcon name="search" size={15}/>
          <input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search conversations" aria-label="Search conversations"/>
          {search && <button type="button" aria-label="Clear search" onClick={() => setSearch('')}><ChatIcon name="close" size={13}/></button>}
        </label>
        <div className="st-chat-history-filters" role="group" aria-label="Filter conversations">
          <button type="button" className={filter === 'all' ? 'is-active' : ''} onClick={() => setFilter('all')}><ChatIcon name="message" size={14}/>All chats<span>{conversations.length}</span></button>
          <button type="button" className={filter === 'pinned' ? 'is-active' : ''} onClick={() => setFilter('pinned')}><ChatIcon name="pin" size={14}/>Pinned<span>{conversations.filter((item) => item.pinned).length}</span></button>
        </div>
        {actionNotice && <div className="st-chat-history-notice" role="status">{actionNotice}</div>}
      </div>

      <div className="st-chat-history">
        {filter === 'all' && pinned.length > 0 && <section className="st-chat-history-group st-chat-history-group--pinned"><div className="st-chat-history-group__label"><ChatIcon name="pin" size={12}/>Pinned</div>{renderRows(pinned)}</section>}
        {groups.map((group) => {
          const items = unpinned.filter((item) => item.group === group);
          if (!items.length || filter === 'pinned') return null;
          return <section className="st-chat-history-group" key={group}><div className="st-chat-history-group__label">{group}</div>{renderRows(items)}</section>;
        })}
        {filter === 'pinned' && pinned.length > 0 && renderRows(pinned)}
        {!matches.length && <div className="st-chat-history-empty"><ChatIcon name={conversations.length ? 'search' : 'message'} size={18}/><strong>{filter === 'pinned' ? 'No pinned conversations' : conversations.length ? 'No conversations found' : 'No conversations yet'}</strong><span>{filter === 'pinned' ? 'Pin important chats from the conversation menu.' : conversations.length ? 'Try another keyword.' : 'Start a new conversation to save your first question.'}</span></div>}
      </div>

      <div className="st-chat-sidebar__foot"><span className="st-chat-status-dot"/><span>Jarvis uses your company-scoped workspace context.</span><small>Names & pins sync to your account.</small></div>
    </aside>
  );
}
