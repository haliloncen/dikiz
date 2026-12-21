import CatalogTool
import Foundation

// Usage: gen-catalog --repo <repo root> [--check | --record]
var args = CommandLine.arguments.dropFirst()
var repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
var check = false
var record = false
while let a = args.first {
    args = args.dropFirst()
    switch a {
    case "--repo": if let r = args.first { repo = URL(fileURLWithPath: r); args = args.dropFirst() }
    case "--check": check = true
    case "--record": record = true
    default: FileHandle.standardError.write(Data("unknown argument \(a)\n".utf8)); exit(2)
    }
}
if check && record { FileHandle.standardError.write(Data("--check writes nothing; --record goes without it\n".utf8)); exit(2) }
do {
    print(try CatalogGenerator.run(repo: repo, check: check, record: record), terminator: "")
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
