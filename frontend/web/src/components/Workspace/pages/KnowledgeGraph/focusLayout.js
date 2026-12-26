// A bounded neighborhood view. Unrelated records never receive synthetic edges.
export function focusLayout(nodes, edges, selectedId, visibleIds, page = 0, pageSize = 8) {
  const byId = new Map(nodes.filter(n => visibleIds.has(n.id)).map(n => [n.id, n]));
  const center = byId.get(selectedId);
  if (!center) return { nodes: [], edges: [], count: 0, page: 0, pages: 1, height: 480 };
  const incident = edges.filter(e => byId.has(e.from) && byId.has(e.to) && (e.from === center.id || e.to === center.id));
  const ids = [...new Set(incident.map(e => e.from === center.id ? e.to : e.from))].filter(id => id !== center.id);
  const pages = Math.max(1, Math.ceil(ids.length / pageSize));
  const safePage = Math.max(0, Math.min(page, pages - 1));
  const shown = ids.slice(safePage * pageSize, (safePage + 1) * pageSize);
  const left = shown.filter((_, i) => i % 2 === 0), right = shown.filter((_, i) => i % 2 === 1);
  const height = Math.max(480, Math.max(left.length, right.length) * 105 + 90);
  const positioned = [{ ...center, x: 400, y: height / 2 }];
  for (const [side, list] of [[0, left], [1, right]]) list.forEach((id, i) => positioned.push({ ...byId.get(id), x: side ? 665 : 135, y: height / 2 + (i - (list.length - 1) / 2) * 105 }));
  const pos = new Map(positioned.map(n => [n.id,n]));
  const lines = incident.filter(e => pos.has(e.from) && pos.has(e.to)).map((e, i) => {
    const a=pos.get(e.from), b=pos.get(e.to);
    const direction = b.x >= a.x ? 1 : -1;
    const x1=a.x+direction*94, x2=b.x-direction*94;
    const mid=(x1+x2)/2;
    return {...e, key: `${e.from}-${e.to}-${e.label}-${i}`, d: a.id===b.id ? `M ${a.x+94} ${a.y-12} C ${a.x+155} ${a.y-85}, ${a.x+155} ${a.y+85}, ${a.x+94} ${a.y+12}` : `M ${x1} ${a.y} C ${mid} ${a.y}, ${mid} ${b.y}, ${x2} ${b.y}`, lx:mid,ly:(a.y+b.y)/2};
  });
  return { nodes:positioned,edges:lines,count:ids.length,page:safePage,pages,height };
}
