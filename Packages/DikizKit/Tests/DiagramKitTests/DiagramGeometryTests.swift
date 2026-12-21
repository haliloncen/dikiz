import AppKit
import Core
import RenderKit
import XCTest
@testable import DiagramKit

/// Where things end up: routes, rotated titles, folded containers, record fields, upright pictures.
final class DiagramGeometryTests: XCTestCase {
    override func setUp() { L10n.forcedLanguage = "en" }
    override func tearDown() { L10n.forcedLanguage = nil }

    static func lines(_ pts: [CGPoint]) -> [(CGPoint, CGPoint)] { Array(zip(pts, pts.dropFirst())) }

    /// Right angles only, and no segment runs through the inside of either box.
    func check(_ pts: [CGPoint], _ a: CGRect, _ b: CGRect, _ what: String, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(pts.count, 2, what, line: line)
        for (p, q) in Self.lines(pts) {
            XCTAssertTrue(abs(p.x - q.x) < 0.01 || abs(p.y - q.y) < 0.01, "\(what): slanted \(p) \(q)", line: line)
            let segment = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y)).insetBy(dx: -0.01, dy: -0.01)
            for box in [a, b] { XCTAssertFalse(segment.intersects(box.insetBy(dx: 1, dy: 1)), "\(what): \(p) \(q) crosses \(box)", line: line) }
        }
    }

    // MARK: draw.io routes

    func testOrthogonalRouteToAWideBar() {
        let bar = CGRect(x: 0, y: 200, width: 800, height: 20)
        // Centres are far apart sideways, but the boxes share a range: the line goes straight down.
        for x in stride(from: CGFloat(0), through: 720, by: 120) {
            let device = CGRect(x: x, y: 40, width: 80, height: 80)
            for style in [DrawIORouter.Style.orthogonal, .elbowHorizontal, .elbowVertical] {
                let down = DrawIORouter.route(from: device, to: bar, style: style)
                check(down, device, bar, "\(style) \(x)")
                XCTAssertEqual(down.first?.y, device.maxY, "\(style) \(x)")
                XCTAssertEqual(down.last?.y, bar.minY, "\(style) \(x)")
                let up = DrawIORouter.route(from: bar, to: device, style: style)
                XCTAssertEqual(up.first?.y, bar.minY)
                XCTAssertEqual(up.last?.y, device.maxY)
            }
            // An elbow that fits through the shared range is one straight line at the device.
            let elbow = DrawIORouter.route(from: device, to: bar, style: .elbowHorizontal)
            XCTAssertEqual(elbow, [CGPoint(x: x + 40, y: 120), CGPoint(x: x + 40, y: 200)])
        }
        let tall = CGRect(x: 300, y: 0, width: 20, height: 600), box = CGRect(x: 0, y: 500, width: 80, height: 40)
        let side = DrawIORouter.route(from: box, to: tall)
        check(side, box, tall, "tall")
        XCTAssertEqual(side.first, CGPoint(x: 80, y: 520))
        XCTAssertEqual(side.last?.x, 300)
    }

    /// A fixed exit or entry point leaves through the side it sits on, wherever the other box is.
    func testFixedPointsLeaveThroughTheirSide() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 60)
        for (dx, dy) in [(300, 0), (-300, 0), (0, 200), (0, -200), (300, 200), (-300, 200), (300, -200), (-300, -200), (60, 100), (120, 30)] {
            let b = a.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy))
            let sides: [(CGPoint, CGVector)] = [(CGPoint(x: 0, y: 0.5), CGVector(dx: -1, dy: 0)), (CGPoint(x: 1, y: 0.5), CGVector(dx: 1, dy: 0)),
                                                (CGPoint(x: 0.5, y: 0), CGVector(dx: 0, dy: -1)), (CGPoint(x: 0.5, y: 1), CGVector(dx: 0, dy: 1))]
            func point(_ f: CGPoint, _ r: CGRect) -> CGPoint { CGPoint(x: r.minX + f.x * r.width, y: r.minY + f.y * r.height) }
            for (exit, out) in sides {
                let pts = DrawIORouter.route(from: a, to: b, start: point(exit, a))
                XCTAssertEqual(pts.first, point(exit, a))
                let d = CGVector(dx: pts[1].x - pts[0].x, dy: pts[1].y - pts[0].y)
                XCTAssertGreaterThanOrEqual(d.dx * out.dx + d.dy * out.dy, 0, "exit \(exit) to \(dx),\(dy): \(pts)")
                XCTAssertEqual(d.dx * out.dy, 0, accuracy: 0.01); XCTAssertEqual(d.dy * out.dx, 0, accuracy: 0.01)
                for (entry, into) in sides {
                    let both = DrawIORouter.route(from: a, to: b, start: point(exit, a), end: point(entry, b))
                    let n = both.count
                    let e = CGVector(dx: both[n - 2].x - both[n - 1].x, dy: both[n - 2].y - both[n - 1].y)
                    XCTAssertEqual(both.last, point(entry, b))
                    XCTAssertGreaterThanOrEqual(e.dx * into.dx + e.dy * into.dy, 0, "entry \(entry) from \(dx),\(dy): \(both)")
                    for (p, q) in Self.lines(both) { XCTAssertTrue(abs(p.x - q.x) < 0.01 || abs(p.y - q.y) < 0.01, "\(both)") }
                }
            }
            check(DrawIORouter.route(from: a, to: b), a, b, "free \(dx),\(dy)")
        }
        // Boxes whose edges line up have no room between them sideways.
        let touching = DrawIORouter.route(from: a, to: CGRect(x: 100, y: 200, width: 300, height: 80), style: .elbowHorizontal)
        XCTAssertEqual(touching.first, CGPoint(x: 50, y: 60))
        XCTAssertEqual(touching.last, CGPoint(x: 250, y: 200))
    }

    // MARK: draw.io lanes fixture

    func testLanesCollapsedCellsAndColours() throws {
        let scene = try XCTUnwrap(DrawIO.pages(from: try Data(contentsOf: fixture("lanes.drawio"))).first).scene
        XCTAssertNil(Golden.checkText(SceneDump.text(scene), golden: golden("lanes.scene.txt")))
        var texts: [String: SceneText] = [:]
        for case .text(let t) in scene.items { texts[t.text] = t }
        // Titles of horizontal pools are wrapped along the lane's height, then turned.
        for (title, lane) in [("Order handling", CGRect(x: 0, y: 0, width: 24, height: 240)), ("Warehouse team", CGRect(x: 24, y: 120, width: 24, height: 120))] {
            let t = try XCTUnwrap(texts[title])
            XCTAssertEqual(t.rotation, -.pi / 2, accuracy: 0.001)
            XCTAssertGreaterThan(t.frame.width, lane.height * 0.8, title)
            XCTAssertEqual(t.frame.midX, lane.midX, accuracy: 3, title)
            XCTAssertEqual(t.frame.midY, lane.midY, accuracy: 3, title)
            XCTAssertEqual(SceneRenderer.measure(t, fontSize: t.fontSize, width: t.frame.width).height, SceneRenderer.measure(t, fontSize: t.fontSize, width: nil).height, title)
        }
        XCTAssertNotNil(texts["Archive (folded)"])
        XCTAssertNil(texts["must stay invisible"])
        let fills = Set(scene.items.compactMap { if case .shape(let s) = $0 { return s.fill?.description } else { return nil } })
        XCTAssertTrue(fills.isSuperset(of: ["#dae8fc", "#d5e8d4", "#ffe6cc"]), "\(fills)")
        XCTAssertEqual(RGBA.parse("light-dark(#a1b2c3,#000000)")?.description, "#a1b2c3")
        XCTAssertEqual(RGBA.parse("light-dark(rgb(1, 2, 3), var(--x, #fff))")?.description, "#010203")
    }

    // MARK: Graphviz records

    func testRecordFieldsKeepTheirSizes() throws {
        let g = try DOTParser.parse("digraph { node [shape=record]; c [label=\"{Class|+ one\\l+ two\\l+ three\\l+ four\\l|+ run()\\l}\"]; r [label=\"id|a much longer column title|ok\"] }")
        let scene = try DOTLayout.layout(g).scene
        var texts: [String: CGRect] = [:], align: [String: TextAlign] = [:]
        for case .text(let t) in scene.items { texts[t.text] = t.frame; align[t.text] = t.align }
        let title = try XCTUnwrap(texts["Class"]), body = try XCTUnwrap(texts["+ one\n+ two\n+ three\n+ four"]), last = try XCTUnwrap(texts["+ run()"])
        XCTAssertGreaterThan(body.height, title.height * 2.2)
        // One below the other; text boxes have 2 units of padding.
        XCTAssertEqual(title.maxY, body.minY, accuracy: 4.5)
        XCTAssertEqual(body.maxY, last.minY, accuracy: 4.5)
        XCTAssertEqual(align["Class"], .center)
        XCTAssertEqual(align["+ run()"], .left)
        let id = try XCTUnwrap(texts["id"]), long = try XCTUnwrap(texts["a much longer column title"])
        XCTAssertGreaterThan(long.width, id.width * 4)
        // Every text fits its own field.
        for case .text(let t) in scene.items {
            let size = SceneRenderer.measure(t, fontSize: t.fontSize, width: nil)
            XCTAssertLessThanOrEqual(size.width, t.frame.width + 1, t.text)
            XCTAssertLessThanOrEqual(size.height, t.frame.height + 1, t.text)
        }
        // A node larger than its text shares the rest out.
        let wide = try DOTLayout.layout(DOTParser.parse("digraph { r [shape=record, width=10, label=\"id|a much longer column title\"] }")).scene
        var frames: [CGRect] = []
        for case .text(let t) in wide.items { frames.append(t.frame) }
        XCTAssertEqual(frames.count, 2)
        XCTAssertGreaterThan(frames.map(\.width).reduce(0, +), 650)
        XCTAssertGreaterThan(frames[1].width, frames[0].width * 3)
    }

    @MainActor
    func testGraphvizHeaderMentionsHTMLTables() async throws {
        func outcome(_ s: String) throws -> Graphviz.Outcome { try Graphviz.render(s, deadline: nil) }
        XCTAssertTrue(try outcome("digraph { a [label=<<TABLE><TR><TD>x</TD><TD>y</TD></TR></TABLE>>] }").htmlTables)
        XCTAssertFalse(try outcome("digraph { a [label=<<b>x</b>>]; b [label=\"<table>\"] }").htmlTables)
    }

    // MARK: Lottie

    /// Text, pictures and shapes stand the same way up in the thumbnail and on screen.
    @MainActor
    func testLottieTextAndImagesAreUpright() throws {
        func pixels(_ png: Data) throws -> NSBitmapImageRep { try XCTUnwrap(NSBitmapImageRep(data: png)) }
        func rgb(_ rep: NSBitmapImageRep, _ x: Double, _ y: Double) -> [Int] {
            var p = [0, 0, 0, 0, 0]
            rep.getPixel(&p, atX: Int(x * Double(rep.pixelsWide)), y: Int(y * Double(rep.pixelsHigh)))
            return Array(p.prefix(3))
        }
        func dominant(_ p: [Int]) -> String {
            switch (p[0] > 150, p[1] > 150, p[2] > 130) {
            case (true, true, false): return "yellow"
            case (true, false, false): return "red"
            case (false, false, true): return "blue"
            default: return p[1] > p[0] && p[1] > p[2] ? "green" : "other"
            }
        }
        let thumbnail = try pixels(try XCTUnwrap(try thumbnailPNG("labels.json")))
        let view = try LottieSupport.makeView(url: fixture("labels.json"))
        let player = try XCTUnwrap((view as? DiagramDocumentView)?.contentView as? LottiePlayerView)
        player.removeFromSuperview()
        let screen = try pixels(try XCTUnwrap(Offscreen.png(of: player, size: CGSize(width: 232, height: 232)))) // 16 pt margin
        func onScreen(_ v: Double) -> Double { (16 + v * 200) / 232 }
        for (x, y, colour) in [(0.2, 0.6, "red"), (0.4, 0.6, "green"), (0.2, 0.8, "blue"), (0.4, 0.8, "yellow")] {
            XCTAssertEqual(dominant(rgb(thumbnail, x, y)), colour, "thumbnail \(x),\(y) \(rgb(thumbnail, x, y))")
            XCTAssertEqual(dominant(rgb(screen, onScreen(x), onScreen(y))), colour, "screen \(x),\(y) \(rgb(screen, onScreen(x), onScreen(y)))")
        }
        // "F" has its long bar at the top: more ink in the upper half of the letter.
        func ink(_ rep: NSBitmapImageRep, _ ys: ClosedRange<Double>, _ map: (Double) -> Double) -> Int {
            var n = 0
            for i in 0..<40 { for j in 0..<40 {
                var p = [0, 0, 0, 0, 0]
                let x = map(0.1 + 0.14 * Double(i) / 40), y = map(ys.lowerBound + (ys.upperBound - ys.lowerBound) * Double(j) / 40)
                rep.getPixel(&p, atX: Int(x * Double(rep.pixelsWide)), y: Int(y * Double(rep.pixelsHigh)))
                if p[0] < 110 && p[1] < 110 && p[2] < 110 && (rep.samplesPerPixel < 4 || p[3] > 128) { n += 1 }
            } }
            return n
        }
        for (name, rep, isScreen) in [("thumbnail", thumbnail, false), ("screen", screen, true)] {
            let top = ink(rep, 0.12...0.21) { isScreen ? onScreen($0) : $0 }, bottom = ink(rep, 0.21...0.30) { isScreen ? onScreen($0) : $0 }
            XCTAssertGreaterThan(top, bottom + bottom / 4, "\(name): \(top) over \(bottom)")
            XCTAssertGreaterThan(bottom, 50, name)
        }
    }
}
