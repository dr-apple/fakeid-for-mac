// swift scripts/sign.swift keygen            new key -> login keychain, prints public key
// swift scripts/sign.swift sign <file>       prints the base64 signature
import CryptoKit
import Foundation
import Security

let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "fakeid-update-key",
                             kSecAttrAccount: "ed25519"]

func security(_ command: String?, _ args: [String]) -> String {
    let p = Process(), out = Pipe(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = args
    p.standardOutput = out
    p.standardInput = input
    try! p.run()
    if let command { input.fileHandleForWriting.write(Data((command + "\n").utf8)) }
    input.fileHandleForWriting.closeFile()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { exit(1) }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

switch CommandLine.arguments.dropFirst().first {
case "keygen":
    guard SecItemCopyMatching(base as CFDictionary, nil) == errSecItemNotFound else {
        FileHandle.standardError.write(Data("key exists already\n".utf8)); exit(1)
    }
    let key = Curve25519.Signing.PrivateKey()
    // Passed on stdin, so it never shows up in the process list.
    _ = security("add-generic-password -a ed25519 -s fakeid-update-key -w \(key.rawRepresentation.base64EncodedString())", ["-i"])
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    let secret = security(nil, ["find-generic-password", "-s", "fakeid-update-key", "-w"])
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: secret)!)
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
    print(try key.signature(for: data).base64EncodedString())
default:
    exit(2)
}
