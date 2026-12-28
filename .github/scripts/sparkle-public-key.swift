// Sparkle's modern export format is a base64-encoded 32-byte Ed25519 seed.
// Read stdin only. Never forward the private key to the app build.
import CryptoKit
import Foundation

guard let line = readLine(), let seed = Data(base64Encoded: line),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
    FileHandle.standardError.write(Data("Expected a base64-encoded Sparkle signing seed.\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
