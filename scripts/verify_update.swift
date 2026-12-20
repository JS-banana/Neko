import CryptoKit
import Foundation

// This verifier receives only the public key embedded in the archived app.
let args = CommandLine.arguments
guard args.count == 4,
    let publicBytes = Data(base64Encoded: args[1]),
    let signature = Data(base64Encoded: args[2]),
    let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicBytes),
    let archive = try? Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe),
    key.isValidSignature(signature, for: archive)
else { exit(1) }
