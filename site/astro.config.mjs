import { defineConfig } from 'astro/config';
import { defaultLocale, localeCodes } from './src/i18n/locales.mjs';
import { product } from './src/config.mjs';

export default defineConfig({
  site: product.site,
  trailingSlash: 'always',
  compressHTML: true,
  devToolbar: { enabled: false },
  server: { port: 4331 },
  build: { format: 'directory', inlineStylesheets: 'never', assets: 'assets' },
  // Shiki stays off. It would paint each <pre> through style attributes; here src/styles/docs.css alone decides how a
  // block of code looks, in both shades.
  markdown: { syntaxHighlight: false },
  i18n: {
    defaultLocale,
    locales: localeCodes,
    routing: { prefixDefaultLocale: false },
  },
});
