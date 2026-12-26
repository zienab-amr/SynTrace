import { defineConfig } from 'vitest/config';

// Vitest may resolve its own Vite; configure the automatic JSX runtime for both transformers.
export default defineConfig({
  esbuild: { jsx: 'automatic' },
  oxc: { jsx: { runtime: 'automatic' } },
  test: { environment: 'jsdom', include: ['src/**/*.test.{js,jsx}'], restoreMocks: true },
});
