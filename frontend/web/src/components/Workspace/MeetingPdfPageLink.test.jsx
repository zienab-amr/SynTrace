import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import PageLink from './MeetingPdfPageLink.jsx';
import { getOriginalPage } from '../../services/meetingAIService.js';

vi.mock('../../services/meetingAIService.js', () => ({ getOriginalPage: vi.fn() }));

it('opens the evidence page directly and releases previews', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  const revoke = vi.fn();
  vi.stubGlobal('URL', { createObjectURL: blob => blob.url, revokeObjectURL: revoke });
  getOriginalPage.mockImplementation(async (_, n) => ({ url: 'blob:page' + n }));
  try {
    await act(async () => root.render(<PageLink meeting={{ sourceId: 'sample', pageCount: 2 }} initial={2}>View page 2</PageLink>));
    const dialog = host.querySelector('dialog');
    dialog.showModal = vi.fn();
    await act(async () => host.querySelector('button').click());
    expect(dialog.showModal).toHaveBeenCalled();
    expect(getOriginalPage).toHaveBeenCalledWith('sample', 2, expect.anything());
    expect(dialog.querySelector('img').alt).toBe('Original PDF page 2');
    await act(async () => dialog.querySelector('button').click());
    expect(revoke).toHaveBeenCalledWith('blob:page2');
    expect(dialog.querySelector('img').alt).toBe('Original PDF page 1');
  } finally {
    await act(async () => root.unmount());
    vi.unstubAllGlobals();
  }
  expect(revoke).toHaveBeenCalledWith('blob:page1');
});
