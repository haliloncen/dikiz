import AppKit
import Foundation
import RenderKit

/// A complete HTML page for the Markdown appex's WKWebView, plus what it needs at runtime.
public struct RenderedPage {
    public var html: String
    public var title: String?
    /// KaTeX must be injected (the page has `.math` spans).
    public var needsMath: Bool
    /// Mermaid must be injected (the page has `.mermaid-block`s).
    public var needsMermaid: Bool
    /// Short kind label for logs and thumbnails ("markdown", "notebook", ...).
    public var kind: String
    /// The content holds a secret (private key, credentials): show the secret card, not `html`
    /// (which then is only a notice).
    public var isSecret = false

    public init(html: String, title: String?, needsMath: Bool = false, needsMermaid: Bool = false, kind: String) {
        self.html = html; self.title = title; self.needsMath = needsMath; self.needsMermaid = needsMermaid; self.kind = kind
    }
}

/// Mermaid block markup shared by Markdown fences and `.mmd` files. Without JavaScript (or if
/// Mermaid fails) the source stays visible; the page script closes the source on success.
public enum MermaidHTML {
    public static func block(source: String, language: String?) -> String {
        let summary = "Mermaid · " + MDStrings.text(.mermaidSource, language: language)
        return "<div class=\"mermaid-block\"><details class=\"mermaid-source\" open><summary>\(HTMLText.escape(summary))</summary>"
            + "<pre class=\"code mermaid-src\"><code>\(HTMLText.escape(source))</code></pre></details>"
            + "<p class=\"mermaid-error\">\(HTMLText.escape(MDStrings.text(.diagramFailed, language: language)))</p></div>\n"
    }
}

/// Page wrapper: strict CSP, light/dark CSS, no document scripts (our KaTeX/Mermaid code is
/// injected as WKUserScripts by `MarkdownPreview`, see `MarkdownScripts`).
public enum MarkdownPage {
    /// Stricter than `WebPage.csp`: no script may come from the document at all.
    public static let csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:; script-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"

    /// Wraps a body fragment. `bodyClass` selects per-kind styling ("markdown", "notebook", ...).
    public static func wrap(body: String, title: String, lang: String = "en", bodyClass: String = "markdown",
                            notice: String? = nil) -> String {
        var banner = ""
        if let notice { banner = "<div class=\"dikiz-notice\">\(HTMLText.escape(notice))</div>\n" }
        return """
        <!DOCTYPE html>
        <html lang="\(HTMLText.escape(lang))"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="color-scheme" content="light dark">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(HTMLText.escape(title))</title>
        <style>\(css)</style>
        </head><body class="\(HTMLText.escape(bodyClass))"><main class="page">
        \(banner)\(body)</main></body></html>
        """
    }

    /// Tokens shared with the native chrome: the `Theme` accent, the chip fill, the edge and the info hue of
    /// the banners. `--dk-floating` is for any future floating in-page control.
    static let tokens: String = {
        func hex(_ colour: NSColor) -> String {
            let c = colour.usingColorSpace(.genericRGB) ?? colour
            func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
        }
        return ":root{--dk-accent:\(hex(Theme.light.accent));--dk-chip-bg:color-mix(in srgb,var(--dk-accent) 14%,transparent);"
            + "--dk-edge:rgba(0,0,0,.10);--dk-info:#007aff}\n"
            + "@media (prefers-color-scheme:dark){:root{--dk-accent:\(hex(Theme.dark.accent));--dk-edge:rgba(255,255,255,.16);--dk-info:#0a84ff}}\n"
            + "@media (prefers-contrast:more){:root{--dk-edge:color-mix(in srgb,CanvasText 55%,transparent)}}\n"
    }()

    /// Page CSS (own work; GitHub-like proportions). Light by default, dark via media query.
    public static let css = tokens + """
    :root{--fg:#1f2328;--muted:#59636e;--bg:#ffffff;--bg2:#f6f8fa;--bg3:#eff2f5;--border:#d1d9e0;--accent:var(--dk-accent);
    --chip:var(--dk-chip-bg);--chip-fg:color-mix(in srgb,var(--dk-accent) 75%,#000);--tag:#eef1f4;--note:#0969da;--tip:#1a7f37;--warning:#9a6700;--danger:#d1242f;
    --abstract:#0f7b8a;--question:#8250df;--example:#6e7781;--quote:#57606a;--success:#1a7f37;--info:#0969da;color-scheme:light dark}
    @media (prefers-color-scheme:dark){:root{--fg:#e6edf3;--muted:#9198a1;--bg:#1e1f22;--bg2:#2a2c30;--bg3:#33363b;--border:#3d444d;
    --accent:var(--dk-accent);--chip:var(--dk-chip-bg);--chip-fg:var(--dk-accent);--tag:#30343a;--note:#4493f8;--tip:#3fb950;--warning:#d29922;--danger:#f85149;
    --abstract:#39c5cf;--question:#ab7df8;--example:#9198a1;--quote:#9198a1;--success:#3fb950;--info:#4493f8}}
    html{background:var(--bg)}
    body{margin:0;color:var(--fg);background:var(--bg);font:15px/1.55 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif;
    -webkit-text-size-adjust:100%;word-wrap:break-word}
    main.page{max-width:900px;margin:0 auto;padding:24px 32px 48px}
    h1,h2,h3,h4,h5,h6{margin:1.4em 0 .6em;font-weight:600;line-height:1.25}
    h1{font-size:2em;padding-bottom:.3em;border-bottom:1px solid var(--border)}
    h2{font-size:1.5em;padding-bottom:.3em;border-bottom:1px solid var(--border)}
    h3{font-size:1.25em}h4{font-size:1em}h5{font-size:.875em}h6{font-size:.85em;color:var(--muted)}
    main>*:first-child,main>.dikiz-notice+*{margin-top:0}
    p,ul,ol,dl,blockquote,pre,table,.table-wrap,details{margin:0 0 1em}
    a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
    hr{height:2px;border:0;background:var(--border);margin:1.5em 0}
    ul,ol{padding-left:2em}li+li{margin-top:.25em}li>p{margin:.5em 0}
    blockquote{margin-left:0;padding:0 1em;color:var(--muted);border-left:.25em solid var(--border)}
    code,pre,kbd,samp{font-family:ui-monospace,"SF Mono",Menlo,monospace;font-size:85%}
    code{background:var(--bg3);padding:.15em .35em;border-radius:5px}
    pre{background:var(--bg2);padding:12px 16px;border-radius:10px;overflow:auto;line-height:1.45}
    pre code{background:none;padding:0;font-size:100%;white-space:pre}
    pre.code span{color:var(--l)}
    @media (prefers-color-scheme:dark){pre.code span{color:var(--d,var(--l))}}
    kbd{border:1px solid var(--border);border-bottom-width:2px;border-radius:4px;padding:0 .3em;background:var(--bg2)}
    mark{background:#fff8c5;color:inherit}@media (prefers-color-scheme:dark){mark{background:#bb800926}}
    img{max-width:100%;height:auto}
    .table-wrap{overflow:auto}
    /* Not border-collapse: with the zebra rows below WebKit needs 24 s for 10,000 rows, this takes under 1 s. */
    table{border-collapse:separate;border-spacing:0;border:solid var(--border);border-width:1px 0 0 1px}
    th,td{border:solid var(--border);border-width:0 1px 1px 0;padding:6px 12px;vertical-align:top}
    th{font-weight:600;background:var(--bg2)}
    td>:last-child,th>:last-child{margin-bottom:0}
    tbody tr:nth-child(2n) td{background:color-mix(in srgb,var(--bg2) 55%,transparent)}
    table.frontmatter{font-size:13px;margin-bottom:1.5em;width:100%}
    table.frontmatter th{width:1%;white-space:nowrap;text-align:left;color:var(--muted);font-weight:500}
    table.frontmatter td{background:none !important}
    table.fm-map{font-size:12px;margin:0}table.fm-map th,table.fm-map td{padding:2px 8px}
    .fm-null{color:var(--muted)}
    details.frontmatter>summary{color:var(--muted);font-size:13px;cursor:default}
    .chip,.wikilink{display:inline-block;padding:0 .45em;border-radius:999px;background:var(--chip);color:var(--chip-fg);
    font-size:.9em;line-height:1.5;white-space:nowrap;max-width:100%;overflow:hidden;text-overflow:ellipsis;vertical-align:baseline}
    .chip.tag{background:var(--tag);color:var(--muted)}
    .wikilink.embed{border:1px dashed var(--chip-fg);background:none}
    .img-ph{display:inline-block;padding:.1em .5em;border:1px dashed var(--border);border-radius:6px;color:var(--muted);font-size:.9em;background:var(--bg2)}
    ul.tasks{list-style:none;padding-left:1.2em}
    li.task{position:relative}li.task.done{color:var(--muted)}
    .task-box{display:inline-block;width:.85em;height:.85em;border:1.5px solid var(--muted);border-radius:3px;margin:0 .45em -.08em -1.25em;box-sizing:border-box}
    .task-box.checked{background:var(--accent);border-color:var(--accent);position:relative}
    .task-box.checked:after{content:"";position:absolute;left:.22em;top:.02em;width:.2em;height:.45em;border:solid #fff;border-width:0 .12em .12em 0;transform:rotate(45deg)}
    .callout{border-left:4px solid var(--c);border-radius:10px;background:color-mix(in srgb,var(--c) 9%,transparent);padding:8px 14px;margin:0 0 1em}
    .callout>.callout-title,.callout>summary.callout-title{font-weight:600;color:var(--c);display:flex;gap:.45em;align-items:baseline}
    details.callout>summary.callout-title{cursor:default;display:list-item}
    .callout-body>*:last-child{margin-bottom:.3em}.callout-body>*:first-child{margin-top:.4em}
    .callout-icon{font-weight:700;margin-right:.35em}
    .callout-note{--c:var(--note)}.callout-info{--c:var(--info)}.callout-tip{--c:var(--tip)}.callout-warning{--c:var(--warning)}
    .callout-danger{--c:var(--danger)}.callout-abstract{--c:var(--abstract)}.callout-question{--c:var(--question)}
    .callout-example{--c:var(--example)}.callout-quote{--c:var(--quote)}.callout-success{--c:var(--success)}
    .math{font-family:ui-monospace,Menlo,monospace;font-size:.9em;color:var(--muted)}
    .math.typeset{font-family:inherit;font-size:1em;color:inherit}
    .math.display{display:block;text-align:center;margin:.6em 0;overflow-x:auto}
    .math-block{margin:0 0 1em}
    math{font-size:1.1em}
    .mermaid-block{margin:0 0 1em}
    .mermaid-svg{text-align:center;overflow:auto;margin-bottom:.4em}.mermaid-svg svg{max-width:100%;height:auto}
    .mermaid-source>summary{color:var(--muted);font-size:12px;cursor:default}
    .mermaid-error{display:none;color:var(--warning);font-size:12px;margin:.3em 0}
    .mermaid-block.failed .mermaid-error{display:block}
    .footnotes{font-size:.88em;color:var(--muted)}.footnotes hr{height:1px}
    .fn-ref a{font-size:.8em}.fn-back{margin-left:.3em}
    .dikiz-notice{font-size:12px;color:var(--fg);background:color-mix(in srgb,var(--dk-info) 12%,transparent);border:.5px solid color-mix(in srgb,var(--dk-info) 30%,transparent);border-radius:10px;padding:6px 10px;margin-bottom:16px}
    .ansi-bold{font-weight:700}.ansi-fg0{color:#3e4451}.ansi-fg1{color:#d1242f}.ansi-fg2{color:#1a7f37}.ansi-fg3{color:#9a6700}
    .ansi-fg4{color:#0969da}.ansi-fg5{color:#8250df}.ansi-fg6{color:#0f7b8a}.ansi-fg7{color:#6e7781}
    .ansi-bg1{background:#ffebe9}.ansi-bg2{background:#dafbe1}.ansi-bg3{background:#fff8c5}
    @media (prefers-color-scheme:dark){.ansi-fg1{color:#ff7b72}.ansi-fg2{color:#3fb950}.ansi-fg3{color:#d29922}.ansi-fg4{color:#79c0ff}
    .ansi-fg5{color:#d2a8ff}.ansi-fg6{color:#56d4dd}.ansi-fg0{color:#9198a1}.ansi-bg1{background:#5a1e1e}.ansi-bg2{background:#1b3d26}.ansi-bg3{background:#4a3b0c}}
    /* Notebook */
    body.notebook main.page{max-width:980px}
    .nb-header{color:var(--muted);font-size:12px;margin-bottom:16px}
    .cell{display:grid;grid-template-columns:64px minmax(0,1fr);gap:0 8px;margin:0 0 12px}
    .cell .prompt{font:12px/1.9 ui-monospace,Menlo,monospace;color:var(--muted);text-align:right;padding-top:6px}
    .cell .prompt.out{color:#c4501b}
    .cell .content{min-width:0}
    .cell.markdown .content{padding:2px 0}
    .cell pre{margin:0 0 6px}
    .output{margin:0 0 6px;overflow:auto}
    .output pre{background:none;padding:4px 0}
    .output.stderr pre{background:color-mix(in srgb,var(--danger) 8%,transparent);padding:6px 8px}
    .output.error pre{background:color-mix(in srgb,var(--danger) 10%,transparent);padding:6px 8px}
    .output img{max-width:100%;background:#fff}
    .output .html-output{overflow:auto;font-size:13px}
    .output-note{font-size:12px;color:var(--muted);font-style:italic}
    /* man pages */
    body.man main.page{max-width:860px}
    .man-head{display:flex;justify-content:space-between;color:var(--muted);font-size:12px;border-bottom:1px solid var(--border);padding-bottom:6px;margin-bottom:12px}
    .man h2{font-size:1.05em;text-transform:uppercase;letter-spacing:.04em;border:0;margin-top:1.6em}
    .man h3{font-size:1em}
    .man .indent{margin-left:2em}
    .man dl dt{font-weight:600;margin-top:.6em}.man dl dd{margin-left:2em}
    .man pre{background:var(--bg2)}
    /* feeds */
    .feed-meta{color:var(--muted);font-size:13px;margin:-.5em 0 1.2em}
    .feed-item{border-bottom:1px solid var(--border);padding:10px 0}
    .feed-item h3{margin:0 0 .2em;font-size:1.05em;border:0}
    .feed-item .date{color:var(--muted);font-size:12px}
    .feed-item p{margin:.3em 0 0;color:var(--fg)}
    ul.outline{list-style:none;padding-left:1.2em}ul.outline li{margin:.2em 0}
    ul.outline .url{color:var(--muted);font-size:12px;margin-left:.5em}
    /* MHTML banner */
    .dikiz-mhtml-banner{font:12px -apple-system,sans-serif;color:var(--fg);background:color-mix(in srgb,var(--dk-info) 12%,transparent);border:.5px solid color-mix(in srgb,var(--dk-info) 30%,transparent);border-radius:8px;padding:4px 10px;margin:8px}
    @media (prefers-contrast:more){.dikiz-notice,.dikiz-mhtml-banner{background:color-mix(in srgb,var(--dk-info) 20%,transparent);border:1px solid var(--dk-info)}}
    /* Floating in-page control (unused today) */
    .dk-floating{border-radius:999px;background:color-mix(in srgb,Canvas 64%,transparent);
    -webkit-backdrop-filter:blur(18px) saturate(160%);backdrop-filter:blur(18px) saturate(160%);
    box-shadow:inset 0 1px 0 rgba(255,255,255,.28),inset 0 0 0 .5px var(--dk-edge),0 4px 16px rgba(0,0,0,.18)}
    @media (prefers-contrast:more){.dk-floating{background:Canvas;box-shadow:inset 0 0 0 1px CanvasText;-webkit-backdrop-filter:none;backdrop-filter:none}}
    """
}
