import AppKit
import Core
import RenderKit
import SecretSniff
import XCTest
@testable import PlainKit

/// ≥ 200 mutated/truncated variants per fixture through every parser of PlainKit; each case
/// must finish in under 1 s without crashing.
final class PlainFuzzTests: PlainTestCase {
    func mutate(_ original: [UInt8], _ i: Int, _ rng: inout SplitMix) -> [UInt8] {
        var b = original
        guard !b.isEmpty else { return [UInt8(truncatingIfNeeded: i)] }
        switch i % 5 {
        case 0: b = Array(b.prefix(rng.next(b.count + 1)))                                   // truncate
        case 1: for _ in 0..<8 { b[rng.next(b.count)] = UInt8(truncatingIfNeeded: rng.nextUInt64()) } // bit soup
        case 2: for _ in 0..<4 { let at = rng.next(b.count); b[at] ^= UInt8(1 << rng.next(8)) }       // bit flips
        case 3: // huge length/offset fields
            for _ in 0..<3 where b.count >= 4 {
                let at = rng.next(b.count - 3)
                let v: [UInt8] = [[0xFF, 0xFF, 0xFF, 0xFF], [0xFF, 0xFF, 0xFF, 0x7F], [0, 0, 0, 0], [0, 0, 0, 0x80]][rng.next(4)]
                b.replaceSubrange(at..<(at + 4), with: v)
            }
        default: b.insert(contentsOf: [UInt8](repeating: UInt8(truncatingIfNeeded: rng.nextUInt64()), count: rng.next(4096)), at: rng.next(b.count))
        }
        return b
    }

    func timed(_ label: String, _ body: () throws -> Void) rethrows {
        let start = Date()
        try body()
        let s = Date().timeIntervalSince(start)
        XCTAssertLessThan(s, 1.0, label)
    }

    func testBinaryParsersSurviveMutations() {
        let seeds: [(String, Data)] = [
            ("thin", SyntheticBinaries.machO()), ("fat", SyntheticBinaries.universal()), ("be32", SyntheticBinaries.machO32BE()),
            ("java", SyntheticBinaries.javaClass()), ("elf", SyntheticBinaries.elf()), ("pie", SyntheticBinaries.elfDynamic(flags1: 0x0800_0000)),
            ("pie32be", SyntheticBinaries.elfDynamic(is64: false, bigEndian: true, interpreter: true, flags1: 0)), ("pe", SyntheticBinaries.pe()),
        ]
        var rng = SplitMix(seed: 0xB1A5)
        for (name, seed) in seeds {
            let original = [UInt8](seed)
            for i in 0..<240 {
                let d = Data(mutate(original, i, &rng))
                timed("\(name) #\(i)") {
                    let info = BinaryInspector.inspect(head: d, fileSize: Int64(d.count), url: nil)
                    _ = BinaryDocument.plainText(info: info, hex: HexDump.format(d))
                    _ = MachO.parseSignature(d)
                }
            }
        }
    }

    func testTextPipelineSurvivesMutations() throws {
        let names = ["tr-cp1254.txt", "utf16le-nobom.txt", "cp437.nfo", "env.fixture", "gitignore.fixture", "Dockerfile", "deploy"]
        var rng = SplitMix(seed: 0x7E47)
        for name in names {
            let original = [UInt8](try Data(contentsOf: fixture(name)))
            for i in 0..<220 {
                let d = Data(mutate(original, i, &rng))
                timed("\(name) #\(i)") {
                    if let t = TextSniffer.decode(d, fileName: name, truncated: i % 2 == 0, totalBytes: Int64(d.count) + 7) {
                        for dialect in [EnvMasking.Dialect.dotenv, .shell] {
                            _ = EnvMasking.mask(t.text, dialect: dialect)
                            _ = EnvMasking.keysOnly(t.text, dialect: dialect)
                        }
                        _ = TextSniffer.binaryStart(d)
                        _ = IgnoreColouring.attributed(t.text, fontSize: 12)
                        _ = TextSniffer.foldLongLines(t.text, width: 64)
                    }
                    _ = SecretSniff.checkContent(d, fileName: name)
                }
            }
        }
    }

    /// End to end on files: the preview model and the thumbnail hook on mutated files.
    func testPreviewAndThumbnailOnMutatedFiles() throws {
        let seeds: [(String, Data)] = [
            ("tool", SyntheticBinaries.machO()), ("fat-tool", SyntheticBinaries.universal()),
            (".env", try Data(contentsOf: fixture("env.fixture"))), ("notes", try Data(contentsOf: fixture("tr-cp1254.txt"))),
            ("Dockerfile", try Data(contentsOf: fixture("Dockerfile"))),
        ]
        var rng = SplitMix(seed: 0xF11E)
        for (name, seed) in seeds {
            let original = [UInt8](seed)
            for i in 0..<200 {
                let url = scratch.write("m\(i)/\(name)", Data(mutate(original, i, &rng)))
                try timed("\(name) #\(i)") {
                    _ = try PlainPreview.document(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
                    _ = try PlainThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 128, height: 128), scale: 1, contentType: nil))
                }
            }
        }
    }

    /// Files that stall a naive text view: the whole path the user waits for (read, decode, view,
    /// window attach, layout, display), not only the model. 5 s is the first content ceiling.
    @MainActor
    func testPathologicalInputs() async throws {
        let cases: [(String, Data)] = [
            ("one-line", Data(String(repeating: "a", count: 3 << 20).utf8)),
            ("newlines", Data(repeating: 10, count: 2 << 20)),
            ("crlf", Data(String(repeating: "\r\n", count: 1 << 20).utf8)),
            ("short-lines", Data((0..<200_000).map { "word \($0)\n" }.joined().utf8)),
            (".env", Data((0..<100_000).map { "K\($0)=v\n" }.joined().utf8)),
            (".gitignore", Data((0..<100_000).map { "dir\($0)/\n" }.joined().utf8)),
            ("short-script", Data(("#!/bin/sh\n" + String(repeating: "x=1\n", count: 250_000)).utf8)),
            ("ff", Data(repeating: 0xFF, count: 100_000)),
            ("ctrl", Data(repeating: 1, count: 100_000)),
        ]
        for (name, data) in cases {
            let url = scratch.write(name, data)
            let start = Date()
            let view = try await PlainPreview.makeView(for: PreviewInput(url: url, contentType: nil, catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings()))
            let made = Date().timeIntervalSince(start)
            let window = OffscreenWindow(view)
            let shown = Date().timeIntervalSince(start)
            print("PERF pathological_\(name)=\(Int(made * 1000))ms make, \(Int(shown * 1000))ms shown")
            XCTAssertLessThan(shown, 2.0, name)
            window.close()
            _ = try PlainThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil))
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.0, name)
        }
    }
}

/// Medians of ≥ 5 warm runs against the budgets. Numbers are printed as "PERF name=ms".
final class PlainPerfTests: PlainTestCase {
    func median(_ runs: Int = 7, warmup: Int = 2, _ body: () throws -> Void) rethrows -> Double {
        for _ in 0..<warmup { try body() }
        var times: [Double] = []
        for _ in 0..<runs {
            let t = DispatchTime.now().uptimeNanoseconds
            try body()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        return times.sorted()[times.count / 2]
    }

    func report(_ name: String, _ ms: Double) { print("PERF \(name)=\(String(format: "%.1f", ms))ms") }

    /// Budget: text thumbnail warm ≤ 50 ms (hook + drawing into a 256 pt @2x bitmap).
    func testTextThumbnailWarm() throws {
        let line = "Satır: Pijamalı hasta yağız şoföre çabucak güvendi 0123456789\n"
        let url = scratch.write("thumb-notes", String(repeating: line, count: 1200).data(using: .windowsCP1254)!) // ~74 KB
        let ms = try median {
            let d = try XCTUnwrap(try PlainThumbnails.drawing(for: ThumbnailInput(url: url, maximumSize: CGSize(width: 256, height: 256), scale: 2, contentType: nil)))
            XCTAssertNotNil(ThumbnailCanvas.png(of: d, scale: 2))
        }
        report("plain_text_thumbnail_warm", ms)
        XCTAssertLessThanOrEqual(ms, 50)
    }

    /// Budget: 1 MB preview first content ≤ 150 ms warm (plain text and coloured script).
    @MainActor
    func testOneMegabytePreviewFirstContent() async throws {
        let plainLine = "Plain notes line with some words and numbers 0123456789 ğüşıöç\n"
        let plain = scratch.write("big-notes", Data(String(repeating: plainLine, count: (1 << 20) / plainLine.utf8.count).utf8))
        let scriptLine = "if [ -f \"$HOME/.config/x\" ]; then echo \"value $i\" | grep -v foo; fi # comment\n"
        let script = scratch.write("big-script", Data(("#!/bin/bash\n" + String(repeating: scriptLine, count: (1 << 20) / scriptLine.utf8.count)).utf8))
        for (name, url) in [("plain_preview_1MB_text", plain), ("plain_preview_1MB_coloured_script", script)] {
            let inp = PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
            var times: [Double] = [], made: [Double] = []
            for run in 0..<7 {
                let t = DispatchTime.now().uptimeNanoseconds
                let view = try await PlainPreview.makeView(for: inp)
                let t1 = DispatchTime.now().uptimeNanoseconds
                let window = OffscreenWindow(view) // attach, layout and display: what the user waits for
                let t2 = DispatchTime.now().uptimeNanoseconds
                if run >= 2 { made.append(Double(t1 - t) / 1e6); times.append(Double(t2 - t) / 1e6) }
                XCTAssertTrue(view is PlainDocumentView)
                window.close()
            }
            let m = times.sorted()[times.count / 2]
            report(name + "_make_only", made.sorted()[made.count / 2])
            report(name, m)
            XCTAssertLessThanOrEqual(m, 150, name)
        }
    }

    /// Finished background colours must not freeze scrolling: the longest main-thread step (taking
    /// over the colours, then every page scrolled to, with its layout and display) stays short.
    /// 2 MB is the largest text that gets colours. Median of five runs, as for the other budgets.
    @MainActor
    func testColouringNeverBlocksTheMainThread() async throws {
        let line = "if [ -f \"$HOME/.config/x\" ]; then echo \"value $i\" | grep -v foo; fi # comment\n"
        let text = "#!/bin/bash\n" + String(repeating: line, count: (2 << 20) / line.utf8.count - 1)
        var settings = SharedSettings()
        settings.theme = .light
        let inp = PreviewInput(url: scratch.write("steps", Data(text.utf8)), contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: settings)
        let full = PlainDocumentView.Colours(light: PlainPreview.colour(text, style: .code, fileName: "steps", fontSize: 12, dark: false),
                                             dark: PlainPreview.colour(text, style: .code, fileName: "steps", fontSize: 12, dark: true))
        for (place, fraction) in [("top", 0.0), ("middle", 0.5), ("end", 1.0)] {
            var takeOvers: [Double] = [], longestPages: [Double] = []
            for _ in 0..<5 {
                let made = try await PlainPreview.makeView(for: inp)
                let doc = try XCTUnwrap(made as? PlainDocumentView)
                doc.colouringTask?.cancel()
                let window = OffscreenWindow(doc)
                let textView = doc.textView.textView
                func timed(_ step: () -> Void) -> Double {
                    let t = DispatchTime.now().uptimeNanoseconds
                    step()
                    window.display()
                    return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
                }
                _ = timed { textView.scroll(NSPoint(x: 0, y: (textView.frame.height - doc.textView.contentSize.height) * fraction)) }
                takeOvers.append(timed { doc.showColours(full) })
                longestPages.append((0..<30).map { i in // 15 pages up, 15 down
                    timed { textView.scroll(NSPoint(x: 0, y: max(0, textView.visibleRect.minY + (i < 15 ? -550 : 550)))) }
                }.max() ?? 0)
                window.close()
            }
            let takeOver = takeOvers.sorted()[2], longestPage = longestPages.sorted()[2]
            report("plain_colouring_take_over_2MB_\(place)", takeOver)
            report("plain_colouring_longest_page_2MB_\(place)", longestPage)
            XCTAssertLessThanOrEqual(max(takeOver, longestPage), 50, place)
        }
    }

    /// Binary preview (format card + 64 KB hex dump) and the secret check over 2 MB.
    @MainActor
    func testBinaryPreviewAndLayout() async throws {
        let url = scratch.write("big-blob", SyntheticBinaries.blob(count: 4 << 20))
        let inp = PreviewInput(url: url, contentType: "public.data", catalogEntryID: nil, catalogFamily: nil, settings: SharedSettings())
        var first: [Double] = [], rendered: [Double] = []
        for run in 0..<7 {
            let t = DispatchTime.now().uptimeNanoseconds
            let view = try await PlainPreview.makeView(for: inp)
            let t1 = DispatchTime.now().uptimeNanoseconds
            _ = Offscreen.png(of: view, size: CGSize(width: 800, height: 600))
            let t2 = DispatchTime.now().uptimeNanoseconds
            if run >= 2 { first.append(Double(t1 - t) / 1e6); rendered.append(Double(t2 - t) / 1e6) }
        }
        let m = first.sorted()[first.count / 2]
        report("plain_preview_binary_hex64KB_first_content", m)
        report("plain_preview_binary_hex64KB_with_offscreen_render", rendered.sorted()[rendered.count / 2])
        XCTAssertLessThanOrEqual(m, 150)
    }
}
