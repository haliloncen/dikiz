import AppKit
import Core
import RenderKit
import XCTest
@testable import DiagramKit

/// Small, fast generator with a seed, so a failing run can be repeated (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// Damaged and hostile files through both ways a file is shown: thumbnail (drawn) and preview
/// factory. Repeat a run with DIKIZ_FUZZ_SEED=<seed>. The file being tried is written first and
/// removed when it passes, so after a crash the folder named in the log holds the culprit.
final class DiagramFuzzTests: XCTestCase {
    static let defaultSeed: UInt64 = 20_261_219
    static let casesPerFile = 220

    static let extremes = ["1e30", "-1e30", "1e308", "-1e308", "1e-320", "3e38", "-1", "0", "NaN", "nan", "inf", "-Infinity", "1e999",
                           "99999999999999999999", "-99999999999999999999", "9000000000000000000", "9223372036854775807", "2147483648", "65536", "0.0000001"]

    /// Files whose numbers reach every place that turns a number into a size, a count or an index.
    static let numeric: [(String, String)] = [
        ("numbers.gv", """
        digraph { graph [nodesep=0.3, ranksep=0.6, fontsize=14, label="title"]; node [fontsize=12, penwidth=2, width=1.5, height=0.5];
        a [peripheries=2, sides=5, shape=box]; b [shape=record, label="{x|yy\\l|{z|w}}"]; c [shape=point, width=0.1];
        subgraph cluster_a { label=inner; fontsize=11; penwidth=3; d; e }
        a -> b [minlen=2, label="two", fontsize=10, penwidth=1.5, arrowsize=1.2, weight=3]; b -> c [minlen=3, labelfontsize=9, headlabel=h, taillabel=t];
        c -> d; d -> e [label=x]; a -> e [minlen=1]; e -> e }
        """),
        ("numbers.drawio", """
        <mxfile><diagram name="n"><mxGraphModel dx="10" dy="10" pageWidth="800" pageHeight="600"><root><mxCell id="0"/><mxCell id="1" parent="0"/>
        <mxCell id="a" value="A&lt;br&gt;b" style="rounded=1;arcSize=20;fontStyle=3;fontSize=12;strokeWidth=2;opacity=80;spacing=4;spacingLeft=2;rotation=30;dashed=1;dashPattern=3 2;fillColor=#ffffff;" vertex="1" parent="1"><mxGeometry x="10" y="20" width="120" height="60" as="geometry"/></mxCell>
        <mxCell id="l" value="Lane" style="swimlane;startSize=24;horizontal=0;fontStyle=1;" vertex="1" parent="1"><mxGeometry x="200" y="20" width="300" height="160" as="geometry"/></mxCell>
        <mxCell id="b" value="B" style="shape=cylinder3;size=12;shadow=1;rotation=90;" vertex="1" parent="l"><mxGeometry x="60" y="30" width="90" height="70" as="geometry"/></mxCell>
        <mxCell id="p" value="port" style="ellipse;" vertex="1" parent="b"><mxGeometry x="0.5" y="1" width="10" height="10" relative="1" as="geometry"><mxPoint x="-5" y="-5" as="offset"/></mxGeometry></mxCell>
        <mxCell id="e" value="edge" style="edgeStyle=orthogonalEdgeStyle;exitX=1;exitY=0.5;exitDx=3;exitDy=2;entryX=0;entryY=0.25;strokeWidth=3;endSize=6;startSize=4;startArrow=oval;jettySize=10;" edge="1" parent="1" source="a" target="b"><mxGeometry x="0.2" y="5" relative="1" as="geometry"><Array as="points"><mxPoint x="180" y="90"/></Array></mxGeometry></mxCell>
        <mxCell id="f" style="edgeStyle=elbowEdgeStyle;curved=1;" edge="1" parent="1" source="p"><mxGeometry relative="1" as="geometry"><mxPoint x="400" y="300" as="targetPoint"/></mxGeometry></mxCell>
        </root></mxGraphModel></diagram></mxfile>
        """),
        ("numbers.excalidraw", """
        {"type":"excalidraw","version":2,"elements":[
        {"id":"r","type":"rectangle","x":0,"y":0,"width":120,"height":60,"angle":0.2,"strokeWidth":2,"opacity":90,"fillStyle":"hachure","backgroundColor":"#a5d8ff","strokeColor":"#1e1e1e","strokeStyle":"dashed","roundness":{"type":3,"value":12}},
        {"id":"o","type":"ellipse","x":200,"y":0,"width":90,"height":70,"angle":0,"strokeWidth":1,"opacity":100,"fillStyle":"cross-hatch","backgroundColor":"#b2f2bb","strokeColor":"#1e1e1e"},
        {"id":"t","type":"text","x":10,"y":100,"width":100,"height":25,"angle":0.1,"fontSize":20,"fontFamily":1,"lineHeight":1.25,"opacity":100,"strokeColor":"#1e1e1e","text":"hi\\nthere"},
        {"id":"a","type":"arrow","x":10,"y":60,"width":90,"height":90,"strokeWidth":4,"opacity":100,"strokeColor":"#e03131","strokeStyle":"dotted","points":[[0,0],[40,30],[90,90]],"roundness":{"type":2},"endArrowhead":"triangle","startArrowhead":"dot"},
        {"id":"f","type":"freedraw","x":10,"y":200,"width":90,"height":20,"strokeWidth":1,"opacity":100,"strokeColor":"#2f9e44","points":[[0,0],[40,10],[90,20]]}],
        "appState":{"viewBackgroundColor":"#ffffff"},"files":{}}
        """),
        ("numbers.svg", """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="120" height="80" viewBox="0 0 120 80">
        <defs><linearGradient id="g" x1="0" x2="1"><stop offset="0" stop-color="#4f8ef7"/><stop offset="1" stop-color="#8f5cf6"/></linearGradient>
        <pattern id="p" width="10" height="10" patternUnits="userSpaceOnUse"><circle cx="5" cy="5" r="3"/></pattern></defs>
        <rect x="4" y="4" width="112" height="72" rx="10" fill="url(#g)"/><circle cx="34" cy="40" r="18" fill="url(#p)" opacity="0.8"/>
        <path d="M62 24 L104 40 C 10 20 30 40 62 56 Z" stroke="#333" stroke-width="2" stroke-dasharray="3 2" transform="rotate(10 20 30) scale(1.5)"/>
        <text x="5" y="70" font-size="12">text</text></svg>
        """),
        ("numbers.json", numericLottie),
    ]

    /// Shapes whose point, colour and copy counts lottie-ios converts to Int.
    static let numericLottie: String = {
        let tr = #"{"ty":"tr","p":{"a":0,"k":[0,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}}"#
        let ks = #""ks":{"o":{"a":0,"k":100},"r":{"a":0,"k":0},"p":{"a":1,"k":[{"t":0,"s":[50,50,0],"i":{"x":0.5,"y":1},"o":{"x":0.5,"y":0}},{"t":20,"s":[90,90,0]}]},"a":{"a":0,"k":[0,0,0]},"s":{"a":0,"k":[100,100,100]}}"#
        let point = #"{"a":0,"k":[0,0]}"#
        let shapes = [
            #"{"ty":"sr","sy":1,"d":1,"pt":{"a":1,"k":[{"t":0,"s":[5],"i":{"x":[0.5],"y":[1]},"o":{"x":[0.5],"y":[0]}},{"t":20,"s":[7]}]},"p":\#(point),"r":{"a":0,"k":0},"ir":{"a":0,"k":10},"is":{"a":0,"k":0},"or":{"a":0,"k":30},"os":{"a":0,"k":0}}"#,
            #"{"ty":"sr","sy":2,"d":1,"pt":{"a":0,"k":6},"p":\#(point),"r":{"a":0,"k":0},"or":{"a":0,"k":30},"os":{"a":0,"k":20}}"#,
            #"{"ty":"rc","d":1,"s":{"a":0,"k":[60,40]},"p":\#(point),"r":{"a":0,"k":8}}"#,
            #"{"ty":"rd","r":{"a":0,"k":5}}"#,
            #"{"ty":"tm","s":{"a":0,"k":10},"e":{"a":0,"k":80},"o":{"a":0,"k":30},"m":1}"#,
            #"{"ty":"gf","o":{"a":0,"k":100},"r":1,"t":1,"g":{"p":2,"k":{"a":0,"k":[0,1,0,0,1,0,0,1]}},"s":\#(point),"e":{"a":0,"k":[50,0]}}"#,
            #"{"ty":"gs","o":{"a":0,"k":100},"w":{"a":0,"k":3},"lc":2,"lj":2,"ml":4,"t":2,"g":{"p":2,"k":{"a":0,"k":[0,1,0,0,1,0,0,1]}},"s":\#(point),"e":{"a":0,"k":[50,0]},"h":{"a":0,"k":0},"a":{"a":0,"k":0}}"#,
            #"{"ty":"st","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100},"w":{"a":0,"k":4},"lc":2,"lj":1,"ml":4,"d":[{"n":"d","nm":"dash","v":{"a":0,"k":6}},{"n":"g","nm":"gap","v":{"a":0,"k":3}}]}"#,
            #"{"ty":"rp","c":{"a":0,"k":3},"o":{"a":0,"k":0},"m":1,"tr":{"ty":"tr","p":{"a":0,"k":[10,0]},"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[90,90]},"r":{"a":0,"k":5},"so":{"a":0,"k":100},"eo":{"a":0,"k":50}}}"#, tr,
        ].joined(separator: ",")
        return #"""
        {"v":"5.7.4","fr":30,"ip":0,"op":40,"w":100,"h":100,"nm":"n","ddd":0,
        "assets":[{"id":"c","layers":[{"ddd":0,"ind":1,"ty":4,"nm":"in","sr":1,\#(ks),"ao":0,"shapes":[{"ty":"gr","it":[{"ty":"el","d":1,"s":{"a":0,"k":[20,20]},"p":\#(point)},{"ty":"fl","c":{"a":0,"k":[0,0,1,1]},"o":{"a":0,"k":100},"r":1},\#(tr)]}],"ip":0,"op":40,"st":0,"bm":0}]}],
        "fonts":{"list":[{"fName":"Helvetica","fFamily":"Helvetica","fStyle":"Regular","ascent":72}]},
        "layers":[{"ddd":0,"ind":1,"ty":4,"nm":"s","sr":1,"parent":3,\#(ks),"ao":0,"shapes":[{"ty":"gr","it":[\#(shapes)]}],"ip":0,"op":40,"st":0,"bm":0,
        "masksProperties":[{"inv":false,"mode":"a","pt":{"a":0,"k":{"i":[[0,0],[0,0],[0,0]],"o":[[0,0],[0,0],[0,0]],"v":[[0,0],[90,0],[0,90]],"c":true}},"o":{"a":0,"k":100},"x":{"a":0,"k":0}}]},
        {"ddd":0,"ind":2,"ty":0,"nm":"c","refId":"c","sr":1,\#(ks),"ao":0,"w":100,"h":100,"ip":0,"op":40,"st":0,"bm":0},
        {"ddd":0,"ind":4,"ty":1,"nm":"solid","sr":1,\#(ks),"ao":0,"sw":40,"sh":40,"sc":"#00ff00","ip":0,"op":40,"st":0,"bm":0},
        {"ddd":0,"ind":5,"ty":5,"nm":"t","sr":1,\#(ks),"ao":0,"t":{"d":{"k":[{"s":{"s":20,"f":"Helvetica","t":"Ab","j":2,"tr":10,"lh":24,"ls":0,"fc":[0,0,0]},"t":0}]},"p":{},"m":{"g":1,"a":{"a":0,"k":[0,0]}},"a":[]},"ip":0,"op":40,"st":0,"bm":0},
        {"ddd":0,"ind":3,"ty":3,"nm":"null","sr":1,\#(ks),"ao":0,"ip":0,"op":40,"st":0,"bm":0}],"markers":[]}
        """#
    }()

    // MARK: Mutations

    /// Replaces one to three number tokens of a text file by extreme ones.
    static func mutateNumbers(_ d: Data, _ rng: inout SeededGenerator) -> Data {
        let bytes = [UInt8](d)
        var tokens: [Range<Int>] = []
        var i = 0
        while i < bytes.count {
            guard bytes[i] >= 0x30 && bytes[i] <= 0x39 else { i += 1; continue }
            var j = i
            while j < bytes.count && (bytes[j] >= 0x30 && bytes[j] <= 0x39 || bytes[j] == 0x2e) { j += 1 }
            tokens.append((i > 0 && bytes[i - 1] == 0x2d ? i - 1 : i)..<j)
            i = j
        }
        guard !tokens.isEmpty else { return d }
        var out = bytes
        let chosen = (0..<Int.random(in: 1...3, using: &rng)).map { _ in Int.random(in: 0..<tokens.count, using: &rng) }
        for t in Set(chosen).sorted(by: >) { out.replaceSubrange(tokens[t], with: Array(extremes.randomElement(using: &rng)!.utf8)) }
        return Data(out)
    }

    /// The same for binary files: four or eight bytes that are huge, negative or not a number.
    static func mutateBinaryNumbers(_ d: Data, _ rng: inout SeededGenerator) -> Data {
        guard d.count > 8 else { return d }
        var out = [UInt8](d)
        let patterns: [[UInt8]] = [[0xff, 0xff, 0x7f, 0x7f], [0xff, 0xff, 0x7f, 0xff], [0, 0, 0xc0, 0x7f], [0, 0, 0x80, 0x7f],
                                   [0xff, 0xff, 0xff, 0xff], [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff], [0, 0, 0, 0x80]]
        for _ in 0..<Int.random(in: 1...2, using: &rng) {
            let p = patterns.randomElement(using: &rng)!, at = Int.random(in: 0...(out.count - p.count), using: &rng)
            out.replaceSubrange(at..<(at + p.count), with: p)
        }
        return Data(out)
    }

    static func mutate(_ full: Data, kind: Int, binary: Bool, _ rng: inout SeededGenerator) -> Data {
        var d = full
        switch kind {
        case 0: d = d.prefix(Int.random(in: 0..<max(1, d.count), using: &rng))
        case 1: for _ in 0..<Int.random(in: 1...12, using: &rng) where !d.isEmpty { d[Int.random(in: 0..<d.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng) }
        case 2:
            let at = Int.random(in: 0...d.count, using: &rng)
            d.insert(contentsOf: (0..<Int.random(in: 1...64, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }, at: at)
        case 3: // duplicate a random slice (deep nesting, repeated objects)
            let a = Int.random(in: 0..<max(1, d.count), using: &rng), b = min(d.count, a + Int.random(in: 1...200, using: &rng))
            if a < b { d.insert(contentsOf: d[a..<b], at: b) }
        default: d = binary ? mutateBinaryNumbers(d, &rng) : mutateNumbers(d, &rng)
        }
        return d
    }

    // MARK: Test

    /// At least 200 variants per file: no crash, no trap, each way of showing it under 1 s.
    @MainActor
    func testDamagedFilesNeverCrashOrHang() async throws {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["DIKIZ_FUZZ_SEED"].flatMap(UInt64.init) ?? Self.defaultSeed
        let cases = environment["DIKIZ_FUZZ_CASES"].flatMap(Int.init) ?? Self.casesPerFile
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-diagram-fuzz-\(seed)-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        FileHandle.standardError.write(Data("DIAGRAM-FUZZ seed=\(seed) cases=\(cases) folder=\(dir.path)\n".utf8))

        var files: [(name: String, data: Data, numbersOnly: Bool)] = []
        for name in ["flow.drawio", "lanes.drawio", "compressed.drawio", "sketch.excalidraw", "pipeline.gv", "records.gv", "classes.gv",
                     "badge.svg", "badge.svgz", "pulse.json", "labels.json", "pulse.lottie", "hero.riv"] {
            files.append((name, try Data(contentsOf: fixture(name)), false))
        }
        for (name, text) in Self.numeric { files.append((name, Data(text.utf8), true)) }

        // The first view of a process loads fonts and controls; that is not the file's time.
        let warm = PreviewInput(url: fixture("records.gv"), contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
        _ = Offscreen.png(of: try await DiagramPreview.makeView(for: warm), size: CGSize(width: 300, height: 200))

        var worst = (seconds: 0.0, what: "")
        for (index, file) in files.enumerated() {
            // Each file has its own sequence, so one file can be repeated alone.
            var rng = SeededGenerator(seed: seed &+ UInt64(index) &* 1_000_003)
            let binary = ["svgz", "lottie", "riv"].contains((file.name as NSString).pathExtension)
            for i in 0..<cases {
                let data = Self.mutate(file.data, kind: file.numbersOnly ? 4 : i % 5, binary: binary, &rng)
                let url = dir.appendingPathComponent("\(i)-\(file.name)")
                try data.write(to: url)
                let what = "seed \(seed), case \(i), file \(url.path)"
                var start = Date()
                let input = ThumbnailInput(url: url, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil)
                if let drawing = try? DiagramThumbnails.drawing(for: input) { _ = ThumbnailCanvas.png(of: drawing) }
                let thumbnail = Date().timeIntervalSince(start)
                start = Date()
                let view = try await DiagramPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
                if i % 10 == 4 || file.numbersOnly && i % 4 == 0 { XCTAssertNotNil(Offscreen.png(of: view, size: CGSize(width: 300, height: 200)), what) }
                let preview = Date().timeIntervalSince(start)
                for (seconds, way) in [(thumbnail, "thumbnail"), (preview, "preview")] {
                    if seconds > worst.seconds { worst = (seconds, "\(way) \(i)-\(file.name)") }
                    XCTAssertLessThan(seconds, 1.0, "\(way): \(what)")
                }
                if max(thumbnail, preview) < 1 { try FileManager.default.removeItem(at: url) }
            }
            // Back to the run loop, so the views of this file are released now and not on the next one's clock.
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        print("DIAGRAM-FUZZ seed=\(seed) files=\(files.count) cases=\(files.count * cases) worst=\(worst.what) \(Int(worst.seconds * 1000))ms")
        if try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty { try FileManager.default.removeItem(at: dir) }
    }
}
