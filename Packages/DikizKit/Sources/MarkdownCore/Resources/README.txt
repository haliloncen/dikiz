Resources of the MarkdownCore module (copied as-is into its bundle).
Read with: Bundle.module.url(forResource: "Resources/<file>", withExtension: nil)
Only permissive licences (MIT/BSD/Apache-2.0/ISC/zlib/0BSD); add the licence text next to the file.

Bundled third-party files (unmodified, from the npm registry via `npm pack`, 2026-12-19):

| File | Package | Version | Licence | SHA-256 |
|---|---|---|---|---|
| katex.min.js | katex (dist/katex.min.js) | 0.19.1 | MIT (katex.LICENSE.txt) | fa140498b8cfc8302cbe5e7cb1bdbc1f952bc38b3fa258ede09e73edbf9a74bc |
| mermaid.min.js | mermaid (dist/mermaid.min.js, IIFE build) | 13.0.0 | MIT (mermaid.LICENSE.txt); bundled code under BSD-3-Clause/ISC/MIT, see mermaid.THIRD_PARTY_NOTICES.txt | bf855332d909c8a5ec994c173e012110dea009ff1fc5d562cd736a76d4971bc5 |

How they run: only inside the MarkdownPreview WKWebView, injected as WKUserScripts (never as
document scripts), and only when the page has math / Mermaid blocks. KaTeX renders with
output "mathml" (no fonts or CSS needed). Pages carry CSP `script-src 'none'`, document
JavaScript is disabled (`allowsContentJavaScript = false`) and RenderKit.WebPage blocks all
loads. Thumbnails never use them.

Update: `npm pack katex@<v> mermaid@<v>`, copy dist/katex.min.js and dist/mermaid.min.js plus
LICENSE / THIRD_PARTY_NOTICES, update this table and MarkdownScripts.versions.
