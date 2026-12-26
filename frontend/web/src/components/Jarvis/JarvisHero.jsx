import { JarvisPortrait } from './JarvisCompanion.jsx';
import './JarvisExperience.css';

const labels = { greeting: 'Welcome to your workspace', idle: 'Your AI companion', listening: 'Listening', thinking: 'Working on your request', responding: 'Receiving your answer', success: 'Response complete', error: 'Please check the chat' };

export function JarvisWave({ active = false }) {
  return <span className={`jarvis-wave ${active ? 'is-active' : ''}`} aria-hidden="true">{[8,15,23,11,28,18,9,24,14,6,16,10].map((h,i)=><i key={i} style={{'--wave-h': `${h}px`, '--wave-delay': `${i * -0.09}s`}}/>)}</span>;
}
export default function JarvisHero({ name, state = 'greeting', compact = false, dashboard = false, children }) {
  const firstName = typeof name === 'string' && name.trim() ? name.trim().split(/\s+/)[0] : '';
  const busy = ['listening','thinking','responding'].includes(state);
  const fullName = typeof name === 'string' ? name.trim() : '';
  const greeting = dashboard ? `Welcome back${fullName ? ', ' + fullName : ''}` : `Good to see you${firstName ? ', ' + firstName : ''}. Ready to make something brilliant today?`;
  return <section className={`jarvis-experience-hero ${compact ? 'is-compact' : ''} ${dashboard ? 'is-dashboard' : ''} is-${state}`} aria-label="Jarvis introduction"><div className="jarvis-neon-waves" aria-hidden="true"/>
    <div className="jarvis-hero-art" aria-hidden="true"><div className="jarvis-hero-halo"/><div className="jarvis-hero-orbit orbit-back"/><JarvisPortrait state={state}/><div className="jarvis-hero-orbit orbit-front"/><span className="jarvis-hero-star star-one"/><span className="jarvis-hero-star star-two"/></div>
    <div className="jarvis-hero-copy"><div className="jarvis-hero-kicker"><JarvisWave active={busy}/><span>{dashboard ? 'JARVIS — YOUR AI WORKSPACE ASSISTANT' : 'JARVIS / WORKSPACE AI'}</span></div>
      <h2>{dashboard ? <>Welcome back{fullName ? ', ' : ''}<em>{fullName}</em></> : <>Meet <em>Jarvis</em></>}</h2>
      <p>{dashboard ? 'Monitor delivery, capture knowledge, and run team operations with Jarvis.' : greeting}</p>
      
      {!dashboard && state !== 'idle' && state !== 'greeting' && <span className="jarvis-hero-phase"><JarvisWave active={busy}/>{labels[state] || labels.idle}</span>}
      {children && <div className="jarvis-hero-actions">{children}</div>}
    </div>
  </section>;
}
