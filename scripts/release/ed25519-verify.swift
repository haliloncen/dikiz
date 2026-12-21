// Checks an EdDSA (ed25519) signature of a file against a public key, as Sparkle does with an app's SUPublicEDKey.
// release.sh and verify-release.sh run it after sign_update: an update signed with another key than the one the app
// carries would be refused by every installed copy, silently for background updates.
//
// Adapted from Zembil (preview/scripts/ed25519-verify.swift).
// Usage: swift scripts/release/ed25519-verify.swift <public key, base64> <file> <signature, base64>
// Prints "valid" and exits 0, or says why not and exits 1. Only the public key is used; no private key is read.
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("Usage: ed25519-verify.swift <public key> <file> <signature>\n".utf8))
    exit(2)
}
func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data("ed25519-verify: \(why)\n".utf8))
    exit(1)
}
guard let raw = Data(base64Encoded: arguments[1]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
    fail("not an ed25519 public key: \(arguments[1])")
}
guard let signature = Data(base64Encoded: arguments[3]), signature.count == 64 else { fail("not an ed25519 signature") }
guard let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[2]), options: .mappedIfSafe) else { fail("cannot read \(arguments[2])") }
guard key.isValidSignature(signature, for: data) else { fail("the signature does not match the public key \(arguments[1])") }
print("valid")
