import { useEffect } from 'react';
import { navigate, useLocation } from '../../router/router.jsx';
import StatusPage from '../common/StatusPage.jsx';
export default function GitHubCallbackRedirect() {
  const { search } = useLocation();
  useEffect(() => { const params = new URLSearchParams(search); const next = new URLSearchParams(); for (const key of ['status', 'completionId', 'error', 'error_description']) { const value = params.get(key); if (value) next.set(key, value); } navigate(next.size ? `/app?${next.toString()}` : '/app', { replace: true }); }, [search]);
  return <StatusPage title="Returning from GitHub…" message="Completing your GitHub authorization." />;
}
