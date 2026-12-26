import { useEffect, useRef, useState } from 'react';
import { getOriginalPage } from '../../services/meetingAIService.js';

export default function PageLink({ meeting, initial, children }) {
  const dialog = useRef(null);
  const [page, setPage] = useState(null);
  const [preview, setPreview] = useState(null);
  const { sourceId, pageCount } = meeting;
  useEffect(() => {
    if (!page) return;
    const controller = new AbortController();
    let url;
    getOriginalPage(sourceId, page, controller.signal).then(blob => {
      if (controller.signal.aborted) return;
      url = URL.createObjectURL(blob);
      setPreview({ sourceId, page, url });
    }).catch(() => {
      if (!controller.signal.aborted) setPreview({ sourceId, page, error: true });
    });
    return () => {
      controller.abort();
      if (url) URL.revokeObjectURL(url);
    };
  }, [sourceId, page]);
  function go(n) { setPreview(null); setPage(n); }
  return <>
    <button type="button" className="mai-secondary" onClick={() => { go(initial); dialog.current.showModal(); }}>{children}</button>
    <dialog ref={dialog} className="mai-original" aria-label="Original PDF" onClose={() => go(null)}>
      <div className="mai-original-actions">
        <button type="button" className="mai-secondary" disabled={page <= 1} onClick={() => go(page - 1)}>Previous</button>
        <strong>Page {page} of {pageCount}</strong>
        <button type="button" className="mai-secondary" disabled={page >= pageCount} onClick={() => go(page + 1)}>Next</button>
        <button type="button" className="mai-secondary" onClick={() => dialog.current.close()}>Close</button>
      </div>
      {preview?.sourceId !== sourceId || preview?.page !== page ? <p role="status">Loading page…</p>
        : preview.error ? <p role="alert">Page unavailable. Close and try again.</p>
        : <img src={preview.url} alt={`Original PDF page ${page}`}/>}
    </dialog>
  </>;
}
