import ContainerCore
import XCTest
@testable import PackageKit

/// Cases that showed up on real files: partial data is shown and named as partial, one damaged part
/// does not hide the rest, links are followed, other platforms are not described as macOS.
final class RobustnessTests: PackageTestCase {
    private let partial = "Content could not be read completely."

    private func report(_ url: URL) throws -> Report { try PackageInspector.inspect(url: url).report }
    private func bytes(_ rel: String) throws -> Data { try Data(contentsOf: fixture(rel)) }
    private func rows(_ r: Report, _ key: String) -> [String] { r.sections.flatMap(\.rows).filter { $0.key == key }.map(\.value) }

    // MARK: Limits are reported

    func testLimitsAreNamed() throws {
        let box = try Sandbox()
        let pkg = fixture("pkg/component.pkg")
        XCTAssertEqual(try report(pkg).warnings, [])
        try with(\.bomItems, 3) {
            let r = try report(pkg)
            XCTAssertEqual(r.warnings, ["\(partial) The list is cut off. (Bom)"])
            XCTAssertTrue(rows(r, "Files").contains { $0.hasPrefix("at least ") }, r.plainText)
        }
        // Without a Bom the payload archive itself is listed.
        let xar = try XarArchive(url: pkg)
        func member(_ n: String) throws -> Data { try xar.data(XCTUnwrap(xar.entry(n)), maxBytes: 1 << 20) }
        let noBom = try box.file("nobom.pkg", Make.xar([("PackageInfo", member("PackageInfo")), ("Payload", member("Payload"))]))
        XCTAssertEqual(try report(noBom).warnings, [])
        try with(\.cpioEntries, 2) { XCTAssertEqual(try report(noBom).warnings, ["\(partial) The list is cut off. (Payload)"]) }

        try with(\.isoLines, 1) {
            let r = try report(fixture("iso/joliet.iso"))
            XCTAssertEqual(r.warnings, ["\(partial) The list is cut off."])
            XCTAssertTrue(rows(r, "Files").allSatisfy { $0.hasPrefix("at least ") })
        }
        let app = try box.bundle("bundles/Demo_app")
        XCTAssertEqual(rows(try report(app), "Size"), ["61 KB · 14 files"])
        try with(\.bundleFiles, 5) {
            let size = try XCTUnwrap(rows(try report(app), "Size").first)
            XCTAssertTrue(size.hasPrefix("at least ") && size.hasSuffix(" · 5 files"), size)
        }
        XCTAssertFalse(AppleInspector.directorySize(box.root.appendingPathComponent("missing")).complete)
    }

    func testVeryLargeIPAExecutable() throws {
        let ipa = fixture("ipa/Demo.ipa")
        XCTAssertEqual(try report(ipa).warnings, [])
        try with(\.ipaExecutableBytes, 1000) {
            let r = try report(ipa)
            XCTAssertEqual(rows(r, "Architectures"), ["arm64"], "architectures come from the first bytes")
            XCTAssertEqual(r.warnings.count, 1)
            XCTAssertTrue(r.warnings[0].contains("signature and entitlements were not read"), r.warnings[0])
            XCTAssertFalse(r.plainText.contains("Not signed"))
        }
    }

    func testUndecodablePackageMembersAreNamed() throws {
        let box = try Sandbox()
        let files = [("PackageInfo", Data("junk".utf8)), ("Bom", Data("junk".utf8)), ("Distribution", Data("junk".utf8))]
        let odd = try report(try box.file("odd.pkg", Make.xar(files, encoding: "application/x-unknown")))
        XCTAssertEqual(odd.warnings.count, 2, "\(odd.warnings)")          // the Bom belongs to the unreadable PackageInfo
        XCTAssertTrue(odd.warnings.allSatisfy { $0.hasPrefix(partial) && $0.contains("application/x-unknown") })
        let broken = try report(try box.file("broken.pkg", Make.xar([("PackageInfo", Data("<pkg-info identifier=\"a\"/>".utf8)), ("Bom", Data("junk".utf8))])))
        XCTAssertEqual(broken.warnings, ["\(partial) A part of the package could not be decoded. (Bom: invalid: bom magic)"])
    }

    func testBzip2() throws {
        let plain = try report(fixture("pkg/component.pkg")), bz = try report(fixture("pkg/bzip2.pkg"))
        XCTAssertEqual(bz.warnings, [])
        XCTAssertEqual(bz.sections.dropFirst().map(\.title), plain.sections.dropFirst().map(\.title))
        XCTAssertEqual(bz.sections.last, plain.sections.last)
        // python3: bz2.compress(b"hello dikiz " * 4). One stream, two streams in a row, output cap, cut off, garbage.
        let one = try XCTUnwrap(Data(base64Encoded: "QlpoOTFBWSZTWT9IfTIAAAmRgEAABmyAECAAMQZMQFVGjT0kMKLNnSEIYKPi7kinChIH6Q+mQA=="))
        let text = Data(String(repeating: "hello dikiz ", count: 4).utf8)
        XCTAssertEqual(try Decompress.bzip2(one, maxOutput: 1 << 20), text)
        XCTAssertEqual(try Decompress.bzip2(one + one, maxOutput: 1 << 20), text + text)
        XCTAssertEqual(try Decompress.bzip2(one, maxOutput: 5), text.prefix(5))
        XCTAssertThrowsError(try Decompress.bzip2(Data("BZh9garbage".utf8), maxOutput: 100))
        XCTAssertThrowsError(try Decompress.bzip2(Data(), maxOutput: 100))
    }

    // MARK: Binaries

    func testStaticLibraries() throws {
        let box = try Sandbox()
        let lib = try bytes("bin/libdikiz-universal.a")
        let m = try MachOFile.read(data: lib)
        XCTAssertEqual(m.slices.map(\.cpu), ["x86_64", "arm64"])
        XCTAssertEqual(m.slices.map { $0.archive?.members.map(\.name) ?? [] }, [["add.o", "mul.o"], ["add.o", "mul.o"]])
        // One damaged slice: the other one is still shown, and the report says which is missing.
        var damaged = lib
        let offset = Int(try ByteReader(lib).u32be(8 + 8))
        damaged.replaceSubrange(offset..<(offset + 8), with: Data("garbage!".utf8))
        let r = try report(try box.file("damaged.a", damaged))
        XCTAssertEqual(r.kind, "Universal static library")
        XCTAssertEqual(rows(r, "Architectures"), ["x86_64, arm64"])
        XCTAssertEqual(r.warnings, ["\(partial) An architecture could not be read. (x86_64: invalid: mach-o magic)"])
        // Cut off in the middle of the last member.
        XCTAssertEqual(try report(try box.file("cut.a", try bytes("bin/libdikiz.a").dropLast(100))).warnings, ["\(partial) The list is cut off."])
        XCTAssertTrue(try ArArchive.parse(ByteReader(try bytes("bin/libdikiz.a")), maxMembers: 0).truncated)

        // A framework around a static library keeps its architecture rows.
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Static", "CFBundleIdentifier": "a.b"], format: .xml, options: 0)
        _ = try box.file("Static.framework/Versions/A/Resources/Info.plist", info)
        let exe = try box.file("Static.framework/Versions/A/Static", lib)
        let framework = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(atPath: framework.appendingPathComponent("Versions/Current").path, withDestinationPath: "A")
        let f = try report(framework)
        XCTAssertEqual(rows(f, "Architectures"), ["x86_64, arm64"])
        XCTAssertEqual(rows(f, "File type"), ["static library"])
    }

    /// Archives nested in archives must not recurse.
    func testNestedStaticLibraries() throws {
        var d = Data("x".utf8)
        for _ in 0..<2000 {
            let size = String(d.count).padding(toLength: 10, withPad: " ", startingAt: 0)
            d = Data("!<arch>\na.o/            0           0     0     644     \(size)`\n".utf8) + d
        }
        XCTAssertEqual(try ArArchive.parse(d).members.count, 1)
    }

    /// Section table past 64 MB, where a whole-file read used to stop.
    func testLargeELF() throws {
        let box = try Sandbox()
        var elf = try bytes("bin/libdikiz.so")
        let small = try ELFInfo.parse(elf)
        let r = ByteReader(elf)
        let table = Int(try r.u64le(40)), n = Int(try r.u16le(60)) * 64
        let sections = try r.bytes(table, n), far = 70 << 20
        elf.replaceSubrange(40..<48, with: Make.le(far, 8))
        let url = try box.file("big.so", elf)
        let h = try FileHandle(forWritingTo: url)
        try h.seek(toOffset: UInt64(far)); try h.write(contentsOf: sections); try h.close()
        let big = try ELFInfo.parse(try PagedReader(try FileWindow(url)))
        XCTAssertEqual(big, small)
        XCTAssertEqual(big.soname, "libdikiz.so.1")
        XCTAssertEqual(try report(url).warnings, [])
        // Cut off before the section table: header facts plus a warning.
        let cut = try report(try box.file("cut.so", elf))
        XCTAssertEqual(cut.warnings, ["\(partial) The file ends too early (incomplete download or copy)."])
        XCTAssertEqual(rows(cut, "File type"), ["shared object"])
    }

    /// The paged file reader and the in-memory reader agree, also across page borders.
    func testPagedReader() throws {
        let box = try Sandbox()
        var rng = FuzzTests.RNG(state: 7)
        let d = Data((0..<200_000).map { _ in UInt8.random(in: 0...255, using: &rng) })
        let file = try PagedReader(try FileWindow(try box.file("r.bin", d)), offset: 1000, size: 150_000), memory = ByteReader(d[1000..<151_000])
        XCTAssertEqual(file.count, memory.count)
        for o in [0, 1, 64_535, 64_536, 130_071, 149_990] {
            XCTAssertEqual(try file.u64le(o), try memory.u64le(o))
            XCTAssertEqual(try file.u32be(o), try memory.u32be(o))
            XCTAssertEqual(try file.bytes(o, 9), try memory.bytes(o, 9))
            XCTAssertEqual(try file.cString(o, max: 40), try memory.cString(o, max: 40))
        }
        XCTAssertEqual(try file.bytes(60_000, 80_000), try memory.bytes(60_000, 80_000))
        XCTAssertEqual(try file.part(65_000, 5000).u32le(4000), try memory.part(65_000, 5000).u32le(4000))
        for o in [-1, 149_993, 150_000, .max] { XCTAssertThrowsError(try file.u64le(o)); XCTAssertThrowsError(try memory.u64le(o)) }
        XCTAssertThrowsError(try file.bytes(0, -1))
        XCTAssertThrowsError(try file.part(150_001, 1))
    }

    func testWasmKeepsWhatItCouldRead() throws {
        let good = try bytes("wasm/demo.wasm")
        // Import section (id 2) whose first import has an unknown kind.
        var bad = Data(good.prefix(8))
        bad.append(contentsOf: [1, 1, 0, 2, 9, 1, 3] as [UInt8]); bad.append(Data("env".utf8))
        bad.append(contentsOf: [1, 0x6C, 0x7E, 0, 7, 7, 1, 3] as [UInt8]); bad.append(Data("add".utf8))
        bad.append(contentsOf: [0, 0] as [UInt8])
        let m = try WasmModule.parse(bad)
        XCTAssertEqual(m.problems, ["import: invalid: import kind 126"])
        XCTAssertEqual(m.exports, ["add  (func)"])
        XCTAssertEqual(m.report(fileName: "x", size: UInt64(bad.count), loaded: UInt64(bad.count)).warnings,
                       ["\(partial) A section could not be read. (import: invalid: import kind 126)"])
        let cut = try WasmModule.parse(good.prefix(60))
        XCTAssertTrue(cut.truncated)
        XCTAssertEqual(cut.typeCount, 2)
    }

    // MARK: Appliances

    func testAppliancesWithHugeOrMissingDisks() throws {
        let box = try Sandbox()
        let ovf = Make.tarMember("demo.ovf", try bytes("vm/demo.ovf"))
        let whole = try report(fixture("vm/demo.ova"))

        // 9 GiB disk: size in GNU base-256, data as a hole in the file.
        let huge = UInt64(9) << 30
        let size = Data([0x80, 0, 0, 0]) + Make.be(Int(huge), 8)
        let url = try box.file("huge.ova", ovf + Make.tarHeader("demo-disk1.vmdk", size: size))
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: UInt64(ovf.count) + 512 + huge + 1024); try h.close()
        let r = try report(url)
        XCTAssertEqual(r.warnings, [])
        XCTAssertEqual(r.title, whole.title)
        XCTAssertEqual(r.sections.last?.items.last, "demo-disk1.vmdk  9.0 GB")

        // The same in pax form: the octal field is 0, the real size is in the extended header.
        let record = "19 size=\(huge)\n"
        XCTAssertEqual(record.utf8.count, 19, "the length prefix counts the whole record")
        let pax = try box.file("pax.ova", ovf + Make.tarMember("PaxHeader", Data(record.utf8), type: UInt8(ascii: "x")) + Make.tarHeader("demo-disk1.vmdk", size: Data("0".utf8)))
        let p = try FileHandle(forWritingTo: pax)
        try p.truncate(atOffset: UInt64(ovf.count) + 1536 + huge + 1024); try p.close()
        XCTAssertEqual(try report(pax).sections.last?.items.last, "demo-disk1.vmdk  9.0 GB")

        // Half a download.
        let part = try box.file("part.ova", ovf + Make.tarHeader("demo-disk1.vmdk", size: Data("77777777".utf8)) + Data(count: 4000))
        let q = try report(part)
        XCTAssertEqual(q.title, whole.title)
        XCTAssertEqual(q.warnings, ["\(partial) The file ends too early (incomplete download or copy). (truncated)"])
        XCTAssertNotNil(try PackageThumbnails.drawing(for: .init(url: part, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)))
        // Damaged size field after the descriptor, and one in the very first header.
        XCTAssertEqual(try report(try box.file("bad.ova", ovf + Make.tarHeader("x", size: Data("zz".utf8)))).warnings.count, 1)
        XCTAssertThrowsError(try report(try box.file("bad2.ova", Make.tarHeader("demo.ovf", size: Data("zz".utf8)) + Data(count: 512))))
    }

    // MARK: Links

    func testSymbolicLinksAreFollowedOnce() throws {
        let box = try Sandbox()
        let fm = FileManager.default
        let app = try box.bundle("bundles/Demo_app")
        func link(_ name: String, _ target: String) throws -> URL {
            let u = box.root.appendingPathComponent("links/\(name)")
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: u.path, withDestinationPath: target)
            return u
        }
        XCTAssertEqual(try report(try link("Demo.app", "../Demo.app")), try report(app))
        let dylib = try link("libother.dylib", fixture("bin/libdikiz.dylib").path)
        let r = try report(dylib)
        XCTAssertEqual(r.title, "libother.dylib")
        XCTAssertEqual(r.sections, try report(fixture("bin/libdikiz.dylib")).sections)
        XCTAssertTrue(PackageInspector.canInspectBinary(dylib))
        let ipa = try link("App.ipa", fixture("ipa/Demo.ipa").path)
        XCTAssertNotNil(try PackageThumbnails.drawing(for: .init(url: ipa, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)))
        let damaged = try box.file("damaged.dmg", Data(count: 100))
        XCTAssertTrue(PackageInspector.fallback(url: try link("d.dmg", damaged.path), error: ParseError.truncated).report.plainText.contains("File size: 100 B"))
        // Broken link and a link to itself.
        for (name, target) in [("gone.app", "nowhere"), ("loop.dmg", "loop.dmg")] {
            let u = try link(name, target)
            XCTAssertThrowsError(try report(u))
            let card = PackageInspector.fallback(url: u, error: ParseError.invalid("x")).report
            XCTAssertEqual(rows(card, "Problems"), ["The file or the target of the link was not found."], name)
        }
    }

    /// An archive cannot point us to an application outside itself through a link.
    func testXcarchiveLinkOutsideIsIgnored() throws {
        let box = try Sandbox()
        let app = try box.bundle("bundles/Demo_app")
        for inner in ["Products/Applications/Evil.app", "Products/Applications"] {
            let dir = box.root.appendingPathComponent("\(UUID().uuidString).xcarchive")
            let at = dir.appendingPathComponent(inner)
            try FileManager.default.createDirectory(at: at.deletingLastPathComponent(), withIntermediateDirectories: true)
            let direct = inner.hasSuffix(".app")
            try FileManager.default.createSymbolicLink(at: at, withDestinationURL: direct ? app : app.deletingLastPathComponent())
            let plist: [String: Any] = ["Name": "Evil", "ApplicationProperties": ["ApplicationPath": direct ? "Applications/Evil.app" : "Applications/Demo.app"]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: dir.appendingPathComponent("Info.plist"))
            let i = try PackageInspector.inspect(url: dir)
            XCTAssertNil(i.icon)
            XCTAssertFalse(i.report.plainText.contains("works.halil.dikiz.demo"), i.report.plainText)
        }
    }

    // MARK: Bundles of other platforms, signatures

    func testApplePlatforms() throws {
        func platform(_ info: [String: Any]) -> AppleInspector.Platform? { .init(binary: nil, info: info) }
        XCTAssertEqual(platform(["CFBundleSupportedPlatforms": ["iPhoneOS"]]), .iOS)
        XCTAssertEqual(platform(["CFBundleSupportedPlatforms": ["iPhoneSimulator"]]), .iOS)
        XCTAssertEqual(platform(["CFBundleSupportedPlatforms": ["MacOSX"]]), .macOS)
        XCTAssertEqual(platform(["DTPlatformName": "appletvos"]), .tvOS)
        XCTAssertEqual(platform(["DTPlatformName": "watchos"]), .watchOS)
        XCTAssertEqual(platform(["DTPlatformName": "xros"]), .visionOS)
        XCTAssertNil(platform([:]))

        let box = try Sandbox()
        let app = try box.bundle("xcarchive/DemoIOS_xcarchive").appendingPathComponent("Products/Applications/Demo.app")
        let i = try PackageInspector.inspect(url: app)
        XCTAssertEqual(i.report.kind, "iOS app")
        XCTAssertNotNil(i.icon)
        for row in ["Hardened runtime", "Notarization ticket"] { XCTAssertFalse(i.report.plainText.contains(row), row) }
        // No icon of its own: none at all, not the system's "cannot run on this Mac" picture.
        for png in ["AppIcon60x60@2x.png", "AppIcon60x60@3x.png"] { try FileManager.default.removeItem(at: app.appendingPathComponent(png)) }
        XCTAssertNil(try PackageInspector.inspect(url: app).icon)
        let archive = app.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertNil(try PackageInspector.inspect(url: archive).icon)
        XCTAssertNotNil(try PackageThumbnails.drawing(for: .init(url: archive, maximumSize: CGSize(width: 64, height: 64), scale: 1, contentType: nil)))
    }

    func testUnreadableSignatureIsNotCalledUnsigned() throws {
        let box = try Sandbox()
        let unsigned = try report(try box.bundle("bundles/Demo_bundle"))
        XCTAssertEqual(rows(unsigned, "Signed by"), ["Not signed"])
        let dir = box.root.appendingPathComponent("Nothing.app")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let missing = AppleInspector.signatureSection(url: box.root.appendingPathComponent("gone.app"), fallback: nil, isMac: true)
        XCTAssertEqual(missing.rows.count, 1)
        XCTAssertTrue(missing.rows[0].value.hasPrefix("could not be read ("), "\(missing.rows)")
        let appKit = URL(fileURLWithPath: "/System/Library/Frameworks/AppKit.framework")
        if FileManager.default.fileExists(atPath: appKit.path) { XCTAssertNotEqual(rows(try report(appKit), "Signed by"), ["Not signed"]) }
    }

    // MARK: Disk images

    func testFilesystemsWithoutPartitionTable() throws {
        let box = try Sandbox()
        // exFAT: label entry in the root directory. Sectors of 512, clusters of 8 sectors.
        var ex = Data(count: 64 * 512)
        ex.replaceSubrange(0..<11, with: Data([0xEB, 0x76, 0x90]) + Data("EXFAT   ".utf8))
        ex.replaceSubrange(72..<80, with: Make.le(64, 8)); ex.replaceSubrange(88..<92, with: Make.le(32, 4)); ex.replaceSubrange(96..<100, with: Make.le(3, 4))
        ex[108] = 9; ex[109] = 3; ex[510] = 0x55; ex[511] = 0xAA
        let root = (32 + 8) * 512
        ex.replaceSubrange(root..<(root + 12), with: Data([0x83, 5]) + "DIKIZ".utf16.reduce(into: Data()) { $0 += Make.le(Int($1), 2) })
        var r = try report(try box.file("ex.img", ex))
        XCTAssertEqual([rows(r, "Filesystem"), rows(r, "Volume label"), rows(r, "Capacity")], [["exFAT"], ["DIKIZ"], ["32 KB"]])
        var nt = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 5) })
        nt.replaceSubrange(0..<13, with: Data([0xEB, 0x52, 0x90]) + Data("NTFS    ".utf8) + Make.le(512, 2)); nt.replaceSubrange(40..<48, with: Make.le(4096, 8))
        nt[510] = 0x55; nt[511] = 0xAA
        r = try report(try box.file("nt.img", nt))
        XCTAssertEqual([rows(r, "Filesystem"), rows(r, "Capacity")], [["NTFS"], ["2.0 MB"]])
        XCTAssertFalse(r.sections.contains { $0.title == "Partitions" })
        // ext4 without a partition table (Android emulator cache.img, measured 2026-12-19: "not a file Dikiz understands").
        var e4 = Data(count: 4096)
        e4.replaceSubrange(1028..<1032, with: Make.le(16_896, 4)); e4.replaceSubrange(1048..<1052, with: Make.le(2, 4)) // 16896 blocks of 4 KB
        e4.replaceSubrange(1024..<1028, with: Make.le(4_224, 4)); e4.replaceSubrange(1064..<1068, with: Make.le(4_224, 4)) // inodes, per group
        e4.replaceSubrange(1100..<1104, with: Make.le(1, 4)) // dynamic revision
        e4.replaceSubrange(1080..<1082, with: Make.le(0xEF53, 2)); e4.replaceSubrange(1116..<1120, with: Make.le(0x4, 4))
        e4.replaceSubrange(1120..<1124, with: Make.le(0x2C2, 4)); e4.replaceSubrange(1144..<1149, with: Data("cache".utf8))
        r = try report(try box.file("cache.img", e4))
        XCTAssertEqual([rows(r, "Partition scheme"), rows(r, "Filesystem"), rows(r, "Volume label"), rows(r, "Capacity")],
                       [["none"], ["ext4"], ["cache"], ["66 MB"]])
        XCTAssertTrue(r.warnings.isEmpty)
        e4.replaceSubrange(1120..<1124, with: Make.le(0, 4))
        XCTAssertEqual(rows(try report(try box.file("journal.img", e4)), "Filesystem"), ["ext3"])
        // The magic alone does not make a filesystem: no inodes, no inodes per group, no blocks or an
        // unknown revision is "unknown", with its warning.
        for (range, value) in [(1024..<1028, 0), (1064..<1068, 0), (1028..<1032, 0), (1100..<1104, 2)] {
            var bad = e4
            bad.replaceSubrange(range, with: Make.le(value, 4))
            let rejected = try report(try box.file("zero\(range.lowerBound).img", bad))
            XCTAssertEqual(rows(rejected, "Partition scheme"), ["unknown"], "\(range)")
            XCTAssertTrue(rows(rejected, "Filesystem").isEmpty, "\(range)")
            XCTAssertFalse(rejected.warnings.isEmpty, "\(range)")
        }
        e4[1048] = 40 // impossible block size: not ext
        XCTAssertEqual(rows(try report(try box.file("bad.img", e4)), "Partition scheme"), ["unknown"])
        // Boot code that is neither: no invented partitions.
        nt.replaceSubrange(0..<13, with: Data(repeating: 0x33, count: 13))
        r = try report(try box.file("boot.img", nt))
        XCTAssertEqual(rows(r, "Partition scheme"), ["unknown"])
        XCTAssertFalse(r.sections.contains { $0.title == "Partitions" }, r.plainText)
        // A cut-off copy of a partitioned disk still lists its partitions.
        r = try report(try box.file("cut.img", try bytes("iso/mbr.img").prefix(40 * 512)))
        XCTAssertEqual(r.sections.last?.items.count, 2)
        XCTAssertEqual(r.warnings, ["\(partial) The file ends too early (incomplete download or copy)."])
    }

    func testPureUDF() throws {
        let box = try Sandbox()
        var d = Data(count: 262 * 2048)
        for (i, id) in ["BEA01", "NSR02", "TEA01"].enumerated() { d.replaceSubrange((16 + i) * 2048 + 1..<(16 + i) * 2048 + 6, with: Data(id.utf8)) }
        let anchor = 256 * 2048, volume = 260 * 2048
        d.replaceSubrange(anchor..<(anchor + 2), with: Make.le(2, 2))
        d.replaceSubrange((anchor + 16)..<(anchor + 24), with: Make.le(2 * 2048, 4) + Make.le(259, 4))
        d.replaceSubrange(volume..<(volume + 2), with: Make.le(1, 2))
        d.replaceSubrange((volume + 24)..<(volume + 34), with: Data([8]) + Data("UDF Demo!".utf8)); d[volume + 24 + 31] = 10
        for name in ["pure.iso", "pure.img"] {
            let r = try report(try box.file(name, d))
            XCTAssertEqual(r.kind, "Optical disc image (UDF)")
            XCTAssertEqual(r.title, "UDF Demo!")
            XCTAssertEqual(r.warnings, [])
            XCTAssertTrue(r.notes.contains("UDF filesystems are not listed."))
        }
    }

    // MARK: Projects, passes, small things

    func testPersonalSchemes() throws {
        let box = try Sandbox()
        let project = try box.bundle("xcodeproj/Demo_xcodeproj"), workspace = try box.bundle("xcodeproj/Demo_xcworkspace")
        for c in [project, workspace] {
            for s in ["Mine", "Demo"] { _ = try box.file("\(c.lastPathComponent)/xcuserdata/someone.xcuserdatad/xcschemes/\(s).xcscheme", Data("<Scheme/>".utf8)) }
            _ = try box.file("\(c.lastPathComponent)/xcuserdata/someone.xcuserdatad/xcschemes/xcschememanagement.plist", Data())
        }
        XCTAssertEqual(try report(project).sections.last?.items, ["Demo", "DemoWidget", "Mine  (personal)"])
        XCTAssertEqual(try report(workspace).sections.last?.items, ["Demo  (personal)", "Mine  (personal)"])
        XCTAssertFalse(try report(project).plainText.contains("someone"))
    }

    func testLocalisedPass() throws {
        let url = fixture("pkpass/localised.pkpass")
        XCTAssertEqual(try PassInspector.load(url).0.description, "Flight to Istanbul")          // UTF-16 strings
        Loc.forcedLanguage = "tr"
        let (p, _) = try PassInspector.load(url)
        XCTAssertEqual(p.description, "İstanbul uçuşu")                                           // UTF-8 strings
        XCTAssertEqual(p.header.first?.label, "KAPI")
        XCTAssertEqual(p.secondary.map(\.value), ["24.12.2026 10:00", "Ekonomi"])
        XCTAssertNotNil(p.images["logo"])
        Loc.forcedLanguage = "fr"                                                                 // not there: English
        XCTAssertEqual(try PassInspector.load(url).0.header.first?.label, "GATE")
        // Same pass as a folder.
        Loc.forcedLanguage = "en"
        let box = try Sandbox(), zip = try ZipArchive(url: url)
        for e in zip.entries { _ = try box.file("Folder.pkpass/\(e.name)", try zip.data(for: e)) }
        let folder = try PassInspector.load(box.root.appendingPathComponent("Folder.pkpass")).0
        XCTAssertEqual(folder.description, "Flight to Istanbul")
        XCTAssertNotNil(folder.images["logo"])
    }

    func testPassDates() throws {
        let day = try XCTUnwrap(PassInspector.date("2026-12-24T10:00-08:00"))
        XCTAssertEqual(day.0.timeIntervalSince1970, 1_798_135_200)
        XCTAssertEqual(day.1?.secondsFromGMT(), -8 * 3600)
        XCTAssertEqual(PassInspector.date("2026-12-24T18:00:00Z")?.0, day.0)
        XCTAssertNil(PassInspector.date("soon"))
        XCTAssertNil(PassInspector.formatted(["value": "soon", "dateStyle": "PKDateStyleShort"]))
        XCTAssertNil(PassInspector.formatted(["value": "B12"]))
        XCTAssertEqual(PassInspector.formatted(["value": 0.25, "numberStyle": "PKNumberStylePercent"]), "25%")
    }

    func testSmallDisplayDetails() throws {
        XCTAssertEqual(["196608", "0x00030000", "0x00030002", "196610", "?"].map(AndroidInspector.glVersion), ["3.0", "3.0", "3.2", "3.2", "?"])
        var r = Report(kind: "K", title: "T", subtitle: "")
        XCTAssertTrue(r.plainText.hasPrefix("# T\nK\n"))
        r.subtitle = "x"; r.subtitle = ""
        XCTAssertNil(r.subtitle)
        Loc.forcedLanguage = "tr"
        let box = try Sandbox()
        let card = PackageInspector.fallback(url: try box.file("bad.dylib", Data("hello".utf8)), error: ParseError.invalid("mach-o magic")).report
        XCTAssertEqual(rows(card, "Sorunlar"), ["İçerik dosya türüne uymuyor."])
        XCTAssertEqual(rows(card, "Ayrıntı"), ["invalid: mach-o magic"])
    }
}
