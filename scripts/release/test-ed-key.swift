// A throwaway EdDSA key for rehearsals (release.yml's dry run, docs/ci.md): writes a fresh private key in Sparkle's
// key-file format (the 32-byte seed, base64; what `sign_update --ed-key-file` reads) to the given file with mode 0600
// and prints its public key. Never the real key: that one lives only in the owner's keychain and the release
// environment's secret. Nothing signed with this key is accepted by an installed Dikiz.
//
// Adapted from Zembil (preview/scripts/ci/test-ed-key.swift).
// Usage: swift scripts/release/test-ed-key.swift <key file>
import CryptoKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift test-ed-key.swift <key file>\n".utf8))
    exit(2)
}
let path = CommandLine.arguments[1]
guard !FileManager.default.fileExists(atPath: path) else {
    FileHandle.standardError.write(Data("test-ed-key: \(path) exists; not overwritten\n".utf8))
    exit(1)
}
let key = Curve25519.Signing.PrivateKey()
guard FileManager.default.createFile(atPath: path, contents: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8),
                                     attributes: [.posixPermissions: 0o600]) else {
    FileHandle.standardError.write(Data("test-ed-key: cannot write \(path)\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
