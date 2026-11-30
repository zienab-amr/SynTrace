import { useEffect } from 'react';
import { navigate, useLocation } from '../../router/router.jsx';
import StatusPage from '../common/StatusPage.jsx';

export default function GitHubCallbackRedirect() {
  const { search } = useLocation();
  useEffect(() => {
    const source = new URLSearchParams(search);
    const status = source.get('status');
    const completionId = source.get('completionId');
    const params = new URLSearchParams();
    if (['confirm', 'awaiting-approval', 'no-eligible-installations', 'cancelled'].includes(status)) params.set('status', status);
    if (status === 'confirm' && completionId) params.set('completionId', completionId);
    navigate(params.size ? `/app?${params.toString()}` : '/app', { replace: true });
  }, [search]);
  return <StatusPage title="Returning from GitHub…" message="Completing the GitHub connection." />;
}
