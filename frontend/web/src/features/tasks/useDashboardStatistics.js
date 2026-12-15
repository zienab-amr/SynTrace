import useResource from '../traceability/useResource.js';
import { getDashboardStatistics } from './tasksService.js';

/** Server-authoritative dashboard metrics (permission-scoped). Reloads automatically when permissions change. */
export default function useDashboardStatistics() { return useResource(() => getDashboardStatistics(), []); }
