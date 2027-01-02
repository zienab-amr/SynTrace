# Meeting glass delivery
Scoped visual update to Meeting AI and Live Meeting. Existing API calls, permission checks, review handlers and media controls are unchanged. Existing SynTrace mark used for the decorative hero. Three-person grid and compact control bar updated. Analysis results retain the existing evidence-card layout; the exact reference split-pane and recent-analysis panel are not implemented.

Validation: both CSS files parsed successfully with PostCSS. Vitest and Vite build attempted but blocked by missing Linux Rolldown native binding; offline npm install also blocked by missing cached packages. No live backend or AI end-to-end test was performed.

Excluded node_modules, stale dist and non-example .env files. Preserve your own local environment files. Run npm ci, npm run check and test a two-user LiveKit call and actual AI analysis before deployment.
