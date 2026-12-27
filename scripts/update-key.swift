// The key that signs CahVeil releases, so the app can prove a download is genuine (F-19.7).
//
//   swift scripts/update-key.swift create       once, on the release Mac; then commit UpdateKey.swift
//   swift scripts/update-key.swift sign <dmg>   writes <dmg>.sig (build-dmg.sh does this)
//
// The private key stays in ~/.cahveil-release/update-signing.key, readable only by you.
// Back it up somewhere safe and never commit or share it. If it is lost, copies already
// installed cannot install new releases in the app and must be updated by hand once.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let files = FileManager.default
let folder = files.homeDirectoryForCurrentUser.appendingPathComponent(".cahveil-release", isDirectory: true)
let keyFile = folder.appendingPathComponent("update-signing.key")
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/CahVeil/Updates/UpdateKey.swift")

func builtInKey() -> String {
    guard let text = try? String(contentsOf: source, encoding: .utf8),
          let start = text.range(of: "publicKey = \""),
          let end = text[start.upperBound...].firstIndex(of: "\"") else { fail("Cannot read \(source.path)") }
    return String(text[start.upperBound..<end])
}

func create() throws {
    guard !files.fileExists(atPath: keyFile.path) else { fail("There is already a key at \(keyFile.path). Nothing changed.") }
    guard builtInKey().isEmpty else { fail("CahVeil already has an update key built in. Restore its private key from your backup instead.") }
    let key = Curve25519.Signing.PrivateKey()
    try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard files.createFile(atPath: keyFile.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                           attributes: [.posixPermissions: 0o600]) else { fail("Cannot write \(keyFile.path)") }
    let text = try String(contentsOf: source, encoding: .utf8)
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    try text.replacingOccurrences(of: "publicKey = \"\"", with: "publicKey = \"\(publicKey)\"")
        .write(to: source, atomically: true, encoding: .utf8)
    print("Private key: \(keyFile.path)  (back it up; never share it)")
    print("Public key:  written to Sources/CahVeil/Updates/UpdateKey.swift  (commit this file)")
}

func sign(_ path: String) throws {
    guard let text = try? String(contentsOf: keyFile, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("No usable key at \(keyFile.path)") }
    guard key.publicKey.rawRepresentation.base64EncodedString() == builtInKey() else {
        fail("The key at \(keyFile.path) is not the one built into CahVeil. Its signature would be refused.")
    }
    let signature = try key.signature(for: Data(contentsOf: URL(fileURLWithPath: path)))
    try Data((signature.base64EncodedString() + "\n").utf8).write(to: URL(fileURLWithPath: path + ".sig"))
    print("Signed: \(path).sig")
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("create", 1): try create()
case ("sign", 2): try sign(arguments[1])
default: fail("Usage: swift scripts/update-key.swift create | sign <dmg>")
}
