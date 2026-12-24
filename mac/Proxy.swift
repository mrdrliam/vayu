import Foundation
import Security
import SystemConfiguration

// Modify only the SOCKS keys of one service and only after explicit opt-in.
// Keep a recovery record in case the process is killed before disconnect.
final class SystemProxy {
  let defaults = UserDefaults.standard
  let record = "vayu.ownedSocks.v1"
  let host = "SOCKSProxy", port = "SOCKSPort", enabled = "SOCKSEnable"
  var owned: Bool { defaults.dictionary(forKey: record) != nil }
  var auth: AuthorizationRef?
  func change(enable: Bool) throws {
    if !enable && !owned { return }
    if enable && owned { try change(enable: false) }
    if auth == nil {
      guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess else {
        throw Failure.proxy
      }
    }
    guard let a = auth,
      let prefs = SCPreferencesCreateWithAuthorization(nil, "Vayu" as CFString, nil, a),
      SCPreferencesLock(prefs, false)
    else { throw Failure.proxy }
    defer { SCPreferencesUnlock(prefs) }
    let state =
      SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
    let previous = defaults.dictionary(forKey: record)
    guard let id = (enable ? state?["PrimaryService"] : previous?["service"]) as? String,
      let service = SCNetworkServiceCopy(prefs, id as CFString),
      let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
    else { throw Failure.proxy }
    var dict = SCNetworkProtocolGetConfiguration(proto) as? [String: Any] ?? [:]
    let keys = [host, port, enabled]
    if enable {
      for k in [
        enabled, "HTTPEnable", "HTTPSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable",
      ] {
        if (dict[k] as? NSNumber)?.boolValue == true { throw Failure.proxy }
      }
      var backup: [String: Any] = ["service": id]
      for k in keys { backup[k] = dict[k] }
      defaults.set(backup, forKey: record)
      dict[host] = "127.0.0.1"
      dict[port] = 10808
      dict[enabled] = 1
    } else {
      guard dict[host] as? String == "127.0.0.1", dict[port] as? Int == 10808 else {
        defaults.removeObject(forKey: record)
        return
      }
      for k in keys { dict[k] = previous?[k] }
    }
    guard SCNetworkProtocolSetConfiguration(proto, dict as CFDictionary),
      SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs)
    else { throw Failure.proxy }
    if !enable { defaults.removeObject(forKey: record) }
  }
  deinit { if let a = auth { AuthorizationFree(a, []) } }
}
