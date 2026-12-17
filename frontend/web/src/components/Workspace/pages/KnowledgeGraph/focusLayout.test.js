import { describe, it, expect } from 'vitest';
import { focusLayout } from './focusLayout.js';
const nodes=Array.from({length:13},(_,i)=>({id:String(i)}));
const edges=nodes.slice(1,12).map(n=>({from:'0',to:n.id,label:'linked'}));
const all=new Set(nodes.map(n=>n.id));
describe('focused graph layout',()=>{
  it('paginates only returned neighbors',()=>{const first=focusLayout(nodes,edges,'0',all);expect(first.count).toBe(11);expect(first.nodes).toHaveLength(9);expect(first.edges).toHaveLength(8);expect(first.pages).toBe(2);const last=focusLayout(nodes,edges,'0',all,1);expect(last.nodes).toHaveLength(4);expect(last.edges).toHaveLength(3);});
  it('never invents links for isolated records',()=>{expect(focusLayout(nodes,edges,'12',all).edges).toHaveLength(0);});
  it('respects filters and absent selection',()=>{expect(focusLayout(nodes,edges,'0',new Set(['0','1'])).edges).toHaveLength(1);expect(focusLayout(nodes,edges,'missing',all).nodes).toHaveLength(0);});
  it('clamps a page after a filter or data change',()=>{expect(focusLayout(nodes,edges,'0',all,99).page).toBe(1);});
});
