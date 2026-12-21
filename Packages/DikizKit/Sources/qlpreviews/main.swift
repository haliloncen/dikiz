// qlpreviews: end-to-end preview check against the REGISTERED build, for many files.
//
//   qlpreviews [--wait 3] [--timeout 12] [--settle 0] <file>...
//
// Shows each file in a `QLPreviewView` (the view behind the Quick Look panel) in a window outside
// the screen, so nothing appears and nothing takes the focus. Which extension answered comes from
// the DIKIZ-HANDLED / DIKIZ-RESULT lines our extensions log. A HANDLED line counts for the file only
// if its uti= (or ext=) is the file's (`MarkerAttribution`, first match wins): markers of other types
// are ignored and counted in the last column. A background request for another file of the SAME type
// can still be counted: close Finder windows showing that type while measuring. A file without a
// matching marker within `--wait` seconds was drawn by the system or another extension. The files
// are only read. `--settle` keeps each preview open that many seconds (to measure memory); a later
// marker does not change a file's attribution. Prints a TSV report.
import AppKit
import Core
import Foundation
import Quartz

var wait = 3.0, timeout = 12.0, settle = 0.0
var files: [URL] = []
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    switch a {
    case "--wait": wait = it.next().flatMap(Double.init) ?? wait
    case "--timeout": timeout = it.next().flatMap(Double.init) ?? timeout
    case "--settle": settle = it.next().flatMap(Double.init) ?? settle
    default: files.append(URL(fileURLWithPath: a))
    }
}
guard !files.isEmpty else { print("usage: qlpreviews [--wait 3] [--timeout 12] [--settle 0] <file>..."); exit(2) }

/// Our marker lines, as they are logged.
final class Markers: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var rest = Data()
    private let process = Process()

    init() throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--style", "compact", "--predicate",
                             "subsystem == \"\(Brand.logSubsystem)\" AND eventMessage CONTAINS \"DIKIZ-\""]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] in self?.add($0.availableData) }
        try process.run()
    }

    private func add(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        rest.append(data)
        while let end = rest.firstIndex(of: 10) {
            let line = String(decoding: rest[..<end], as: UTF8.self)
            if line.contains("DIKIZ-") { lines.append(line) }
            rest.removeSubrange(...end)
        }
    }

    func take() -> [DikizMarker] { lock.lock(); defer { lock.unlock() }; return MarkerAttribution.markers(fromLines: lines) }
    func clear() { lock.lock(); lines = []; lock.unlock() }
    func stop() { process.terminate(); process.waitUntilExit() }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
guard let view = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), style: .normal) else { print("error: no QLPreviewView"); exit(1) }
view.autostarts = true
window.contentView = view
window.orderFrontRegardless()

let markers = try Markers()
func spin(_ seconds: Double, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}
spin(1.5) // `log stream` needs a moment before it delivers

print("file\tuti\tresponder\tresult\tms\thandler_ms\tignored")
for url in files {
    markers.clear()
    let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier
    let uti = type ?? "-"
    func mine() -> MarkerAttribution {
        MarkerAttribution.attribute(markers.take(), fileUTI: type, fileExtension: url.pathExtension, point: "preview")
    }
    let start = Date()
    view.previewItem = url as NSURL
    spin(wait) { mine().handled != nil }
    if mine().handled != nil { spin(timeout) { mine().result != nil } }
    let ms = Date().timeIntervalSince(start) * 1000
    if settle > 0 { spin(settle) }
    let a = mine()
    let verdict: String
    if a.handled == nil { verdict = "-" } else if let result = a.result {
        verdict = result.verdict == "ok" ? "ok" : "declined " + (result.fields["error"] ?? result.fields["reason"] ?? "")
    } else { verdict = "no result in \(Int(timeout)) s" }
    print([url.lastPathComponent, uti, a.handled?.appex ?? "system", verdict,
           a.handled == nil ? "-" : String(Int(ms)), a.result?.fields["ms"] ?? "-", String(a.ignored)].joined(separator: "\t"))
    fflush(stdout)
    view.previewItem = nil
    spin(0.1)
}
view.close()
markers.stop()
