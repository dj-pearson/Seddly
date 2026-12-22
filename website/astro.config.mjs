import sitemap from '@astrojs/sitemap';
import { defineConfig } from 'astro/config';
import platformFiles from './integrations/platform-files.mjs';

export default defineConfig({
  site: 'https://seddly.com',
  output: 'static',
  // The default drops the space between a line of text and a link on the next line.
  compressHTML: true,
  trailingSlash: 'always',
  // The Content-Security-Policy in public/_headers allows no inline script or
  // style, so everything must be emitted as a file.
  build: { format: 'directory', inlineStylesheets: 'never' },
  vite: { build: { assetsInlineLimit: 0 } },
  integrations: [
    sitemap({ filter: (page) => !page.includes('/shared/') }),
    platformFiles(),
  ],
});
