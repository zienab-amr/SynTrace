import WorkspaceIcon from '../../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;

export default function GraphRecordDetails({ selectedNode, connectedNodes, onSelect }) {
  if (!selectedNode) {
    return <aside className="st-graph-inspector"><div className="st-inspector-heading">RECORD DETAILS</div><p className="st-graph-inspector-empty">Select a connected record to inspect it.</p></aside>;
  }

  return (
    <aside className="st-graph-inspector" aria-live="polite" key={selectedNode.id}>
      <div className="st-inspector-heading"><span>RECORD DETAILS</span><span className="st-inspector-count">{connectedNodes.length} links</span></div>
      <div className={`st-inspector-type st-inspector-type--${selectedNode.tone}`}><i/>{selectedNode.type}</div>
      <h2>{selectedNode.title}</h2>
      <p className="st-inspector-subtitle">{selectedNode.subtitle}</p>
      <p className="st-inspector-description">{selectedNode.description}</p>
      <div className="st-inspector-source"><Icon name="book" size={15}/><span><small>SOURCE / PROVENANCE</small><strong>{selectedNode.source}</strong></span></div>
      <div className="st-inspector-relations">
        <div className="st-inspector-relations__title">Connected records <span>{connectedNodes.length}</span></div>
        {connectedNodes.map((node) => <button type="button" key={node.id} onClick={() => onSelect(node.id)}><span className={`st-relation-mark st-relation-mark--${node.tone}`}/><span><small>{node.type}</small><strong>{node.title}</strong></span><Icon name="arrow" size={14}/></button>)}
        {!connectedNodes.length && <p className="st-graph-inspector-empty">No relationships were returned for this record.</p>}
      </div>
      <div className="st-inspector-note"><Icon name="info" size={14}/> Only explicit project/client/source IDs are connected here. Jira issue, sprint and employee relationships are not exposed by this API.</div>
    </aside>
  );
}
