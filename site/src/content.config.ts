// Front-matter schema for docs pages (documented in README, "Documentation"). A missing or misspelled field fails the
// build with the offending file named.
import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { z } from 'astro/zod';
import { homeSection, sections } from './data/docs-sections.mjs';

const docs = defineCollection({
  loader: glob({ base: './src/content/docs', pattern: '*/*.md' }),
  schema: z.object({
    // page title, used for the h1, the sidebar entry and the document title
    title: z.string().min(1),
    // one-sentence summary below the h1; also the meta description and the landing-page card text
    description: z.string().min(1),
    // sidebar section and position within that section
    section: z.enum([homeSection, ...sections]),
    order: z.number(),
    // marks a draft: the page shows a notice and is excluded from indexing
    draft: z.boolean().default(false),
  }),
});

export const collections = { docs };
