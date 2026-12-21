// /docs/search.json, the index the search box loads on English docs pages.
import type { APIRoute } from 'astro';
import { searchFileResponse } from '../../data/docs-search';
import { defaultLocale } from '../../i18n/locales.mjs';

export const GET: APIRoute = () => searchFileResponse(defaultLocale);
