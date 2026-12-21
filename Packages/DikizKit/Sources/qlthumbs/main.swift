// qlthumbs: end-to-end thumbnail check through the same path Finder uses.
//
//   qlthumbs --out <dir> [--size 256] [--scale 2] [--icon] [--no-copy] <file>...
//
// For every file: copy it to <out>/work/<n>/<name> (a fresh path => no thumbnail cache hit; the
// original name is kept because the type of Dockerfile, Makefile, .env and friends comes from the
// name), ask QLThumbnailGenerator for a .thumbnail representation, write <out>/<n>-<name>.png and
// time it. Afterwards read the unified log for our "DIKIZ-HANDLED" marker lines. A marker counts for
// a request only if it was logged inside its time window AND its uti= (or ext=) is the file's
// (`DikizMarker.belongs`); markers of other types are counted in the "ignored" column. A background
// request for another file of the SAME type in the window can still be counted: close Finder windows
// showing that type while measuring. "-" = not ours: a system or other third-party extension, or the cache.
// Prints a TSV report.
import AppKit
import Core
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

struct Options {
    var out = URL(fileURLWithPath: "qlthumbs-out")
    var size: CGFloat = 256
    var scale: CGFloat = 2
    var icon = false
    var copy = true
    var files: [URL] = []
}

func parse() -> Options {
    var o = Options()
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let a = it.next() {
        switch a {
        case "--out": o.out = URL(fileURLWithPath: it.next() ?? "qlthumbs-out")
        case "--size": o.size = CGFloat(Double(it.next() ?? "256") ?? 256)
        case "--scale": o.scale = CGFloat(Double(it.next() ?? "2") ?? 2)
        case "--icon": o.icon = true
        case "--no-copy": o.copy = false
        case "-h", "--help":
            print("usage: qlthumbs --out <dir> [--size 256] [--scale 2] [--icon] [--no-copy] <file>..."); exit(0)
        default: o.files.append(URL(fileURLWithPath: a))
        }
    }
    return o
}

struct Row {
    var name: String
    var uti: String
    var result: String
    var ms: Double
    var png: String
    var start: Date
    var end: Date
    var ext: String
    var responder = "-"
    var ignored = 0
}

let o = parse()
let fm = FileManager.default
try? fm.createDirectory(at: o.out.appendingPathComponent("work"), withIntermediateDirectories: true)
var rows: [Row] = []
let runStart = Date()

for (i, src) in o.files.enumerated() {
    var url = src
    if o.copy {
        let dir = o.out.appendingPathComponent("work").appendingPathComponent(String(format: "%03d", i))
        let dst = dir.appendingPathComponent(src.lastPathComponent)
        try? fm.removeItem(at: dst)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst); url = dst
        } catch {
            rows.append(Row(name: src.lastPathComponent, uti: "-", result: "copy-failed", ms: 0, png: "-", start: Date(), end: Date(),
                            ext: src.pathExtension))
            continue
        }
    }
    let uti = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier ?? "-"
    let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: o.size, height: o.size), scale: o.scale, representationTypes: .thumbnail)
    req.iconMode = o.icon
    let sem = DispatchSemaphore(value: 0)
    let t0 = Date()
    var result = "none", png = "-"
    QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, err in
        if let rep {
            let image = rep.cgImage
            let path = o.out.appendingPathComponent(String(format: "%03d-%@.png", i, src.lastPathComponent))
            if let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? data.write(to: path); png = path.lastPathComponent
            }
            result = "ok \(image.width)x\(image.height) type=\(rep.type.rawValue)"
        } else {
            result = "error " + ((err as NSError?).map { "\($0.domain)/\($0.code)" } ?? "?")
        }
        sem.signal()
    }
    if sem.wait(timeout: .now() + 30) == .timedOut { result = "timeout" }
    let t1 = Date()
    rows.append(Row(name: src.lastPathComponent, uti: uti, result: result, ms: t1.timeIntervalSince(t0) * 1000, png: png, start: t0, end: t1,
                    ext: url.pathExtension))
    Thread.sleep(forTimeInterval: 0.3) // keep request windows apart for log attribution
}

// Attribute requests using the unified log.
Thread.sleep(forTimeInterval: 1.0)
let df = DateFormatter()
df.locale = Locale(identifier: "en_US_POSIX")
df.dateFormat = "yyyy-MM-dd HH:mm:ss"
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
p.arguments = ["show", "--style", "ndjson", "--start", df.string(from: runStart.addingTimeInterval(-1)),
               "--predicate", "subsystem == \"\(Brand.logSubsystem)\" AND eventMessage CONTAINS \"\(DikizLog.handledMarker)\""]
let pipe = Pipe()
p.standardOutput = pipe
p.standardError = FileHandle.nullDevice
try? p.run()
let logData = pipe.fileHandleForReading.readDataToEndOfFile()
p.waitUntilExit()

let tsf = DateFormatter()
tsf.locale = Locale(identifier: "en_US_POSIX")
tsf.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
var markers: [(Date, DikizMarker)] = []
for line in logData.split(separator: UInt8(ascii: "\n")) {
    guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
          let ts = obj["timestamp"] as? String, let msg = obj["eventMessage"] as? String,
          let date = tsf.date(from: ts), let marker = DikizMarker(line: msg) else { continue }
    markers.append((date, marker))
}
for i in rows.indices {
    let inWindow = markers.filter { $0.0 >= rows[i].start.addingTimeInterval(-0.05) && $0.0 <= rows[i].end.addingTimeInterval(0.05) }.map(\.1)
    let type = rows[i].uti == "-" ? nil : rows[i].uti
    // Every matching request in the window counts (the agent may ask twice); the rest is other files' activity.
    let mine = inWindow.filter { $0.point != "preview" && $0.belongs(toFileOfType: type, extension: rows[i].ext) }
    rows[i].ignored = inWindow.count - mine.count
    if !mine.isEmpty { rows[i].responder = Set(mine.compactMap(\.appex)).sorted().joined(separator: "+") }
}

print("file\tuti\tresult\tms\tresponder\tpng\tignored")
for r in rows {
    print("\(r.name)\t\(r.uti)\t\(r.result)\t\(String(format: "%.0f", r.ms))\t\(r.responder)\t\(r.png)\t\(r.ignored)")
}
