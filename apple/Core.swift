import Foundation

@_silgen_name("CGoInvoke") func invokeCore(_ s: UnsafePointer<CChar>) -> UnsafeMutablePointer<
  CChar
>?
@_silgen_name("CGoFree") func freeResponse(_ p: UnsafeMutablePointer<CChar>)
func call(_ request: String) -> String {
  guard let p = request.withCString({ invokeCore($0) }) else { return "{}" }
  defer { freeResponse(p) }
  return String(cString: p)
}

func coreStart(_ config: [String: Any]) throws -> String {
  var config = config
  if let outputs = config["outbounds"] as? [[String: Any]],
    outputs.contains(where: { $0["tag"] as? String == "direct-ir" })
  {
    #if os(macOS)
      let root = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/App.framework/Resources")
    #else
      // The PacketTunnel extension shares the signed parent app's read-only
      // Flutter resources. No profile or configuration file is shared.
      var app = Bundle.main.bundleURL
      if app.pathExtension == "appex" {
        app = app.deletingLastPathComponent().deletingLastPathComponent()
      }
      let root = app.appendingPathComponent("Frameworks/App.framework")
    #endif
    let geo = root.appendingPathComponent("flutter_assets/assets/geo")
    var env = config["env"] as? [String: String] ?? [:]
    env["xray.location.asset"] = geo.path
    config["env"] = env
  }
  let data = try JSONSerialization.data(withJSONObject: config)
  let json = String(decoding: data, as: UTF8.self)
  let command: [String: Any] = [
    "apiVersion": 3, "method": "runXray", "payload": ["xrayJson": json],
  ]
  let payload = try JSONSerialization.data(withJSONObject: command)
  return call(String(decoding: payload, as: UTF8.self))
}
func coreStop() -> String {
  call(#"{"apiVersion":3,"method":"stopXray","payload":{}}"#)
}
func coreSucceeded(_ response: String) -> Bool {
  let value = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
  return value?["success"] as? Bool == true
}
