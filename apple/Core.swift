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
