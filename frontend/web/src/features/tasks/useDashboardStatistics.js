import useResource from '../traceability/useResource.js';
import { getDashboardStatistics } from './tasksService.js';

/** Server-authoritative metrics. When Dashboard.Read is absent, no request is made and prior data is cleared. */
export default function useDashboardStatistics(enabled = false) {
  return useResource(() => enabled ? getDashboardStatistics() : Promise.resolve(null), [enabled]);
}
