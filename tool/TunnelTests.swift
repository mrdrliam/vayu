import Foundation

// No admin prompt, routing writes or traffic. Validate the actual preflight
// against the current machine and exercise the pinned endpoint builder.
let helperDigest = ""
@main struct LocalTunnelChecks {
  static func main() throws {
    let current = try MacTunnel.routeInterfaces()
    let conflict = current.contains {
      $0.hasPrefix("utun") || $0.hasPrefix("tun") || $0.hasPrefix("ipsec")
    }
    do {
      try MacTunnel.preflight()
      precondition(!conflict)
      print("PASS read-only tunnel preflight with regular network")
    } catch TunError.conflict {
      precondition(conflict)
      print("PASS read-only tunnel preflight rejected competing route")
    } catch TunError.setup {
      precondition(current.isEmpty || MacTunnel.uplink() == nil)
      print("PASS no suitable physical network")
    }
    let cfg: ObjectMap = [
      "inbounds": [["protocol": "tun"]],
      "outbounds": [
        [
          "protocol": "vless", "settings": ["address": "localhost"],
          "streamSettings": ["network": "ws", "security": "tls"],
        ]
      ],
    ]
    let prepared = try MacTunnel.prepared(cfg, uplink: "lo0")
    let proxy = (prepared["outbounds"] as! [ObjectMap])[0]
    let stream = proxy["streamSettings"] as! ObjectMap
    let socket = stream["sockopt"] as! ObjectMap
    precondition(socket["interface"] as? String == "lo0")
    precondition(socket["domainStrategy"] as? String == "ForceIP")
    precondition(stream["security"] as? String == "tls")
    precondition(stream["network"] as? String == "ws")
    let hosts = (prepared["dns"] as! ObjectMap)["hosts"] as! [String: [String]]
    precondition(hosts["full:localhost"]?.isEmpty == false)
    print("PASS relay bootstrap, outbound interface, original transport and TLS settings")
  }
}
