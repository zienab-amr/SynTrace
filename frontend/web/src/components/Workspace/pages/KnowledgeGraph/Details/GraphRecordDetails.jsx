import WorkspaceIcon from '../../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;

export default function GraphRecordDetails({ selectedNode, connectedNodes, onSelect, onExpand, expanding = false, expandError = '', tab = 'Overview' }) {
  if (!selectedNode) {
    return <aside className="st-graph-inspector"><div className="st-inspector-heading">RECORD DETAILS</div><p className="st-graph-inspector-empty">Select a connected record to inspect it.</p></aside>;
  }

  return (
    <aside className="st-graph-inspector" aria-live="polite" key={selectedNode.id}>
      <div className="st-inspector-heading"><span>RECORD DETAILS</span><span className="st-inspector-count">{connectedNodes.length} links</span></div>
      <div className={`st-inspector-type st-inspector-type--${selectedNode.tone}`}><i/>{selectedNode.type}</div>
      <h2 dir="auto">{selectedNode.title}</h2>
      <p className="st-inspector-subtitle">{selectedNode.subtitle}</p>
      <p className="st-inspector-description">{selectedNode.description}</p>
      {tab === 'Overview' && <div className="kg-insight-grid"><div><Icon name="link"/><strong>{connectedNodes.length}</strong><small>Connected records</small></div><div><Icon name="book"/><strong>{selectedNode.citations?.length || 0}</strong><small>Citations</small></div></div>}
      {tab !== 'Connected' && selectedNode.citations?.length > 0 && <div className="st-inspector-relations"><div className="st-inspector-relations__title">Citations <span>{selectedNode.citations.length}</span></div>
        {selectedNode.citations.slice(0, 8).map((citation, index) => <div key={`${citation.label}-${index}`} className="st-inspector-citation">
          {citation.url ? <a href={citation.url} target="_blank" rel="noopener noreferrer"><strong dir="auto">{citation.label || citation.path || citation.url}</strong></a> : <strong dir="auto">{citation.label || citation.path}</strong>}
          {citation.startLine > 0 && <small dir="ltr">{citation.path ? `${citation.path}:` : 'lines '}{citation.startLine}{citation.endLine > citation.startLine ? `-${citation.endLine}` : ''}</small>}
        </div>)}</div>}
      {tab !== 'Connected' && selectedNode.url && !selectedNode.citations?.some((citation) => citation.url === selectedNode.url) && <a className="st-inspector-open" href={selectedNode.url} target="_blank" rel="noopener noreferrer">Open source record</a>}
      {onExpand && selectedNode.expandable !== false && !selectedNode.restricted && <button type="button" className="st-inspector-expand" onClick={() => onExpand(selectedNode.id)} disabled={expanding}>{expanding ? 'Loading neighbors…' : 'Explore neighbors'}</button>}
      {expandError && <p className="st-graph-inspector-empty" role="alert">{expandError}</p>}
      {tab !== 'Connected' && <div className="st-inspector-source"><Icon name="book" size={15}/><span><small>SOURCE / PROVENANCE</small><strong>{selectedNode.source}</strong></span></div>}
      {tab !== 'Provenance' && <div className="st-inspector-relations kg-connected-list">
        <div className="st-inspector-relations__title">Connected records <span>{connectedNodes.length}</span></div>
        {connectedNodes.map((node) => <button type="button" key={node.id} onClick={() => onSelect(node.id)}><span className={`st-relation-mark st-relation-mark--${node.tone}`}/><span><small>{node.type}</small><strong>{node.title}</strong></span><Icon name="arrow" size={14}/></button>)}
        {!connectedNodes.length && <p className="st-graph-inspector-empty">No relationships were returned for this record.</p>}
      </div>}
      <div className="st-inspector-note"><Icon name="info" size={14}/> Relationships and citations are filtered by the server to what your account may access.</div>
    </aside>
  );
}
