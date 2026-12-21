// /<code>/docs/search.json for each translated language; the English index is src/pages/docs/search.json.ts.
import type { APIRoute, GetStaticPaths } from 'astro';
import { searchFileResponse } from '../../../data/docs-search';
import { translations } from '../../../i18n/locales.mjs';

export const getStaticPaths: GetStaticPaths = () => translations.map((code) => ({ params: { lang: code } }));

export const GET: APIRoute = ({ params }) => searchFileResponse(String(params.lang));
