import Cocoa
import CryptoKit

enum InstallError: Error { case invalid }

// The Dart release client authenticated the envelope. Hash a private copy
// again, check the bundle and swap directories on the same volume. Keep the
// old bundle until Launch Services confirms the new process started.
enum MacUpdate {
  static func stage(_ request: [String: Any], app: URL) throws -> URL {
    let files = FileManager.default
    guard let path = request["path"] as? String,
      let digest = request["sha256"] as? String,
      let build = request["build"] as? Int,
      app.pathExtension == "app", files.isWritableFile(atPath: app.deletingLastPathComponent().path)
    else { throw InstallError.invalid }
    let folder = app.deletingLastPathComponent().appendingPathComponent(
      ".vayu-" + UUID().uuidString)
    try files.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    do {
      let archive = folder.appendingPathComponent("update.zip")
      try files.copyItem(at: URL(fileURLWithPath: path), to: archive)
      let content = try Data(contentsOf: archive, options: .mappedIfSafe)
      guard SHA256.hash(data: content).map({ String(format: "%02x", $0) }).joined() == digest
      else { throw InstallError.invalid }
      func run(_ executable: String, _ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw InstallError.invalid }
      }
      try run("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path])
      let next = folder.appendingPathComponent("Vayu.app")
      try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", next.path])
      guard let bundle = Bundle(url: next), bundle.bundleIdentifier == "dev.vayulink.vayu",
        bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(build),
        let current = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
        build > (Int(current) ?? Int.max)
      else { throw InstallError.invalid }
      return next
    } catch {
      try? files.removeItem(at: folder)
      throw error
    }
  }

  static func install(_ request: [String: Any], completion: @escaping (Bool) -> Void) {
    let app = Bundle.main.bundleURL
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let next = try stage(request, app: app)
        guard renamex_np(app.path, next.path, UInt32(RENAME_SWAP)) == 0 else {
          try? FileManager.default.removeItem(at: next.deletingLastPathComponent())
          throw InstallError.invalid
        }
        DispatchQueue.main.async {
          let options = NSWorkspace.OpenConfiguration()
          options.createsNewApplicationInstance = true
          NSWorkspace.shared.openApplication(at: app, configuration: options) { running, _ in
            DispatchQueue.main.async {
              if running == nil {
                _ = renamex_np(app.path, next.path, UInt32(RENAME_SWAP))
                completion(false)
                return
              }
              try? FileManager.default.removeItem(at: next.deletingLastPathComponent())
              completion(true)
              NSApp.terminate(nil)
            }
          }
        }
      } catch {
        DispatchQueue.main.async { completion(false) }
      }
    }
  }
}
