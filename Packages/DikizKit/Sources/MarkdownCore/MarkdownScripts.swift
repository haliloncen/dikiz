import Foundation

/// Our own page scripts: bundled KaTeX and Mermaid plus a small bootstrap. They are injected
/// as WKUserScripts (the page itself allows no scripts), only when the page needs them.
public enum MarkdownScripts {
    public static let versions = ["katex": "0.19.1", "mermaid": "13.0.0"]

    private static let lock = NSLock()
    private static var cache: [String: String] = [:]

    /// Contents of a bundled resource (cached; nil if missing).
    public static func resource(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let s = cache[name] { return s }
        guard let url = Bundle.module.url(forResource: "Resources/\(name)", withExtension: nil),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        cache[name] = s
        return s
    }

    /// Attribute set on `<body>` when the bootstrap has finished (tests and snapshots wait for it).
    public static let doneAttribute = "data-dikiz-done"

    /// Script sources to inject for a page, in order. Empty when the page needs none.
    public static func scripts(for page: RenderedPage) -> [String] {
        var list: [String] = []
        if page.needsMath, let katex = resource("katex.min.js") { list.append(katex) }
        if page.needsMermaid, let mermaid = resource("mermaid.min.js") { list.append(mermaid) }
        if page.needsMath || page.needsMermaid { list.append(bootstrap) }
        return list
    }

    /// Typesets `.math` spans with KaTeX (MathML output, no trust, size limits) and renders
    /// `.mermaid-block`s with Mermaid (strict security level). Errors leave the source visible.
    public static let bootstrap = """
    (function(){
      var body = document.body; if (!body) return;
      function done(){ body.setAttribute('\(doneAttribute)', '1'); }
      var jobs = [];
      try {
        if (window.katex) {
          var spans = document.querySelectorAll('span.math');
          for (var i = 0; i < spans.length && i < 5000; i++) {
            var el = spans[i]; var tex = el.textContent;
            try {
              katex.render(tex, el, {displayMode: el.classList.contains('display'), throwOnError: false,
                output: 'mathml', strict: 'ignore', trust: false, maxSize: 40, maxExpand: 300});
              el.classList.add('typeset');
            } catch (e) { el.textContent = tex; el.classList.add('math-error'); }
          }
        }
      } catch (e) {}
      try {
        if (window.mermaid) {
          var dark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
          mermaid.initialize({startOnLoad: false, securityLevel: 'strict', theme: dark ? 'dark' : 'default',
            maxTextSize: 200000, maxEdges: 2000, fontFamily: '-apple-system, Helvetica, sans-serif'});
          var blocks = document.querySelectorAll('.mermaid-block');
          for (var b = 0; b < blocks.length && b < 50; b++) {
            (function(block, n){
              var src = block.querySelector('.mermaid-src');
              if (!src) return;
              var p = Promise.resolve().then(function(){ return mermaid.render('dikiz-mermaid-' + n, src.textContent); })
                .then(function(r){
                  var holder = document.createElement('div');
                  holder.className = 'mermaid-svg';
                  holder.innerHTML = r && r.svg ? r.svg : '';
                  if (!holder.querySelector('svg')) throw new Error('no svg');
                  block.insertBefore(holder, block.firstChild);
                  block.classList.add('rendered');
                  var d = block.querySelector('details.mermaid-source'); if (d) d.removeAttribute('open');
                }).catch(function(e){
                  block.classList.add('failed');
                  var stray = document.getElementById('dikiz-mermaid-' + n); if (stray && !block.contains(stray)) stray.remove();
                  var stray2 = document.getElementById('ddikiz-mermaid-' + n); if (stray2) stray2.remove();
                });
              jobs.push(p);
            })(blocks[b], b);
          }
        }
      } catch (e) {}
      Promise.all(jobs).then(done, done);
    })();
    """
}
