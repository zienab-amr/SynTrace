import { useEffect, useId, useState } from 'react';
import './Jarvis.css';
import JarvisModel from './JarvisModel.jsx';
import approvedArt from './assets/jarvis-approved.webp';

const captions = { idle: 'Ready when you are.', listening: 'I’m listening.', thinking: 'Working on your request…', responding: 'Your answer is arriving.', success: 'All set!', error: 'Something went wrong. Check the chat.' };

// Original low-power vector fallback for browsers without a WebGL context.
function JarvisVector({ state = 'idle' }) {
  const id = useId();
  const paint = (name) => `url(#${id}-${name})`;
  return <svg className={`jarvis-avatar is-${state}`} viewBox="0 0 160 170" aria-hidden="true">
    <defs>
      <linearGradient id={`${id}-shell`} x1="0" y1="0" x2="1" y2="1"><stop stopColor="#f5faff"/><stop offset=".43" stopColor="#a5c1d9"/><stop offset="1" stopColor="#46617f"/></linearGradient>
      <radialGradient id={`${id}-glass`} cx="35%" cy="20%" r="90%"><stop stopColor="#315471"/><stop offset=".54" stopColor="#10263e"/><stop offset="1" stopColor="#060e1b"/></radialGradient>
      <linearGradient id={`${id}-body`} x1="0" y1="0" x2="1" y2="1"><stop stopColor="#d4e8f6"/><stop offset="1" stopColor="#344e6d"/></linearGradient>
      <linearGradient id={`${id}-cup`} x1="0" y1="0" x2="1" y2="1"><stop stopColor="#a8fce5"/><stop offset="1" stopColor="#168b91"/></linearGradient>
    </defs>
    <ellipse className="jarvis-shadow" cx="80" cy="154" rx="37" ry="7" fill="#06172e" opacity=".24"/>
    <g className="jarvis-float">
      <g className="jarvis-body"><path d="M56 96 Q80 87 104 96 L113 121 Q110 142 80 145 Q50 142 47 121Z" fill={paint('body')} stroke="#6686a6"/><path d="M66 110 Q80 104 94 110 L91 128 Q80 136 69 128Z" fill="#183850"/><path d="M74 118 L79 113 L86 118 L81 126Z" fill="#70f3d7"/></g>
      <g className="jarvis-arm-left"><rect x="39" y="100" width="15" height="33" rx="7.5" fill={paint('shell')} transform="rotate(17 46 106)"/><circle cx="43" cy="130" r="8" fill="#6485a3"/></g>
      <g className="jarvis-arm-right"><rect x="105" y="100" width="15" height="35" rx="7.5" fill={paint('shell')} transform="rotate(-20 112 106)"/><circle cx="119" cy="130" r="8" fill="#6485a3"/><g className="jarvis-mug"><path d="M122 112 Q141 108 140 120 Q139 128 127 126" fill="none" stroke="#67c8c5" strokeWidth="4"/><path d="M102 109 H128 L125 133 Q115 139 105 133Z" fill={paint('cup')}/><ellipse cx="115" cy="109" rx="13" ry="4.8" fill="#d9fff4"/><ellipse cx="115" cy="110" rx="10" ry="3" fill="#634533"/></g></g>
      <g className="jarvis-head"><rect x="22" y="26" width="116" height="79" rx="34" fill={paint('shell')} stroke="#7fa4c0"/><rect x="31" y="34" width="98" height="62" rx="27" fill={paint('glass')} stroke="#688caa"/><path d="M42 47 Q61 35 83 40" fill="none" stroke="#a9dbfa" opacity=".4" strokeWidth="3" strokeLinecap="round"/><rect x="14" y="49" width="13" height="30" rx="6" fill="#5b829e"/><rect x="133" y="49" width="13" height="30" rx="6" fill="#5b829e"/><path d="M21 56v16 M139 56v16" stroke="#69e7d8" strokeWidth="3" strokeLinecap="round"/>
        <g className="jarvis-eyes" fill="#a5ffef"><rect x="51" y="53" width="15" height="22" rx="7.5"/><rect x="94" y="53" width="15" height="22" rx="7.5"/></g><path className="jarvis-mouth" d={state === 'error' ? 'M74 84 Q80 79 86 84' : 'M73 81 Q80 87 87 81'} fill="none" stroke="#8ce9df" strokeWidth="2.3" strokeLinecap="round"/>
        <path d="M76 26 V16" stroke="#7694b1" strokeWidth="5" strokeLinecap="round"/><circle cx="76" cy="14" r="5" fill="#5cf5d0"/>
      </g>
    </g>
  </svg>;
}

// Artwork from the approved design; CSS moves the portrait and visual effects.
export function JarvisAvatar({ state = 'idle' }) {
  return <span className={`jarvis-avatar jarvis-approved-art is-${state}`} aria-hidden="true"><img src={approvedArt} alt="" draggable="false"/><span className="jarvis-art-shine"/></span>;
}
// The original articulated renderer remains available for the actual coffee gesture.
export function JarvisPortrait({ state = 'idle' }) {
  return <div className={`jarvis-portrait is-${state}`} aria-hidden="true">
    {state === 'thinking' ? <JarvisModel state={state} fallback={<JarvisVector state={state}/>}/> : <JarvisAvatar state={state}/>}
  </div>;
}

export default function JarvisCompanion({ state = 'idle', expanded, onToggle }) {
  const [greeting, setGreeting] = useState(() => { try { return sessionStorage.getItem('st-jarvis-greeted') !== 'yes'; } catch { return false; } });
  const [displayState, setDisplayState] = useState(state);
  useEffect(() => { if (!greeting) return; try { sessionStorage.setItem('st-jarvis-greeted', 'yes'); } catch { /* Optional greeting only. */ } const timer = setTimeout(() => setGreeting(false), 6500); return () => clearTimeout(timer); }, [greeting]);
  useEffect(() => { setDisplayState(state); if (!['success', 'error'].includes(state)) return; const timer = setTimeout(() => setDisplayState('idle'), 3200); return () => clearTimeout(timer); }, [state]);
  const current = greeting && !expanded ? 'greeting' : displayState;
  return <aside className={`jarvis-companion ${expanded ? 'is-expanded' : ''} is-${current}`} aria-label="Jarvis companion">
    {!expanded && greeting && <div className="jarvis-speech">Good to see you! I'm Jarvis. Ready to make something brilliant today?<button type="button" onClick={() => setGreeting(false)} aria-label="Dismiss greeting">×</button></div>}
    <button className="jarvis-launch" type="button" onClick={() => { setGreeting(false); onToggle(); }} aria-label={expanded ? 'Close Jarvis assistant' : 'Open Jarvis assistant'} aria-expanded={expanded}>
      {current === 'thinking' ? <JarvisModel state={current} fallback={<JarvisVector state={current}/>}/> : <JarvisAvatar state={current}/>}<span className="jarvis-name">JARVIS <small>{expanded ? 'Close chat' : 'AI companion'}</small></span>
    </button>
    {expanded && <span className="jarvis-status" role="status">{captions[current] || captions.idle}</span>}
  </aside>;
}
