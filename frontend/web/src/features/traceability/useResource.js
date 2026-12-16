import { useCallback, useEffect, useRef, useState } from 'react';
import { classifyError, isSilentError } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';

/** Loads `loader(signal)` and tracks idle|loading|ready|error|forbidden. Stale responses are dropped. */
export default function useResource(loader, deps) {
  const [state, setState] = useState({ status: 'loading', data: null, error: null });
  const seq = useRef(0);
  const run = useCallback(async () => {
    const id = ++seq.current;
    setState((current) => ({ ...current, status: 'loading', error: null }));
    try {
      const data = await loader();
      if (id === seq.current) setState({ status: 'ready', data, error: null });
    } catch (error) {
      if (isSilentError(error) || id !== seq.current) return;
      setState({ status: classifyError(error) === 'forbidden' ? 'forbidden' : classifyError(error) === 'notFound' ? 'notFound' : 'error', data: null, error });
    }
  }, deps); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { run(); return () => { seq.current += 1; }; }, [run]);
  useEffect(() => sessionScope.registerCache(() => { seq.current += 1; setState({ status: 'loading', data: null, error: null }); }), []);
  useEffect(() => { const again = () => run(); window.addEventListener('st:permissions-changed', again); return () => window.removeEventListener('st:permissions-changed', again); }, [run]);
  return { ...state, reload: run };
}
