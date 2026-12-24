import CryptoKit
import Foundation
import Security

enum Failure: Error { case vault, proxy }
struct Vault {
  let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("dev.vayulink.vayu")
  var file: URL { dir.appendingPathComponent("profiles.bin") }
  func key(_ create: Bool) throws -> SymmetricKey {
    let q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.vayulink.vayu",
      kSecAttrAccount as String: "vault-v1",
    ]
    var r: CFTypeRef?
    var read = q
    read[kSecReturnData as String] = true
    let status = SecItemCopyMatching(read as CFDictionary, &r)
    if status == errSecSuccess, let d = r as? Data { return SymmetricKey(data: d) }
    guard create && status == errSecItemNotFound else { throw Failure.vault }
    let sk = SymmetricKey(size: .bits256)
    var add = q
    #if os(iOS)
      add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    add[kSecValueData as String] = sk.withUnsafeBytes { Data($0) }
    guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw Failure.vault }
    return sk
  }
  func save(_ value: String) throws {
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let k = try key(!FileManager.default.fileExists(atPath: file.path))
    guard let data = try AES.GCM.seal(Data(value.utf8), using: k).combined else {
      throw Failure.vault
    }
    try data.write(to: file, options: .atomic)
  }
  func read() throws -> String {
    if !FileManager.default.fileExists(atPath: file.path) { return "" }
    let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
    return String(decoding: try AES.GCM.open(box, using: key(false)), as: UTF8.self)
  }
}
