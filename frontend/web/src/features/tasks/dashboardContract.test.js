import { describe, expect, it } from 'vitest';
import { normalizeDashboardStatistics as normalize } from './dashboardContract.js';

describe('dashboard statistics contract', () => {
  it('preserves a real zero', () => expect(normalize({projects:{state:'available',data:{total:0}}}).metrics[0].value).toBe(0));
  it('excludes forbidden groups even if a payload contains counts', () => {
    const result=normalize({projects:{state:'forbidden',data:{total:9}}});
    expect(result.metrics).toEqual([]); expect(result.groups).toEqual({});
  });
  it('accepts wrapped PascalCase partial data', () => {
    const result=normalize({Data:{Tasks:{State:'partial',Data:{Total:5}}}});
    expect(result.metrics[0].value).toBe(5); expect(result.partial).toBe(true);
  });
  it('does not present unavailable counts as real', () => expect(normalize({tasks:{state:'unavailable',data:{total:50}}}).metrics[0].value).toBe('—'));
  it('reads GitHub repository, commit and pull request counts', () => expect(normalize({github:{state:'available',data:{repositories:3,commits:12,pullRequests:5}}}).metrics).toHaveLength(3));
  it('returns no synthetic metrics for an empty response', () => expect(normalize({}).metrics).toHaveLength(0));
  it('excludes forbidden legacy metrics', () => expect(normalize({metrics:[{id:'x',value:9,state:'forbidden'}]}).metrics).toHaveLength(0));
  it('rejects invalid numeric counts', () => expect(normalize({projects:{state:'available',data:{total:-1}}}).metrics[0].value).toBe('—'));
});
