import { useEffect, useRef, useState } from 'react';
import { createJarvisRenderer } from './jarvis3d.js';

export default function JarvisModel({ state, fallback }) {
  const canvas = useRef(null);
  const phase = useRef(state);
  const [failed, setFailed] = useState(false);
  useEffect(() => { phase.current = state; }, [state]);
  useEffect(() => {
    const node = canvas.current;
    if (!node) return;
    let renderer;
    try { renderer = createJarvisRenderer(node); } catch { setFailed(true); return; }
    if (!renderer) { setFailed(true); return; }
    const media = window.matchMedia('(prefers-reduced-motion: reduce)');
    let frame = 0, visible = true, last = 0, previous = '';
    const draw = (now) => {
      const motion = !media.matches && document.documentElement.dataset.reducedMotion !== 'true';
      if (visible && !document.hidden && (motion ? now - last >= 33 : previous !== phase.current || !last)) {
        renderer.render(now / 1000, phase.current, motion); last = now; previous = phase.current;
      }
      frame = requestAnimationFrame(draw);
    };
    const observer = typeof IntersectionObserver !== 'undefined' ? new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; }) : null;
    observer?.observe(node);
    const lost = (event) => { event.preventDefault(); setFailed(true); };
    node.addEventListener('webglcontextlost', lost);
    frame = requestAnimationFrame(draw);
    return () => { cancelAnimationFrame(frame); observer?.disconnect(); node.removeEventListener('webglcontextlost', lost); renderer.dispose(); };
  }, [failed]);
  return failed ? fallback : <canvas ref={canvas} className="jarvis-avatar jarvis-model" aria-hidden="true"/>;
}
