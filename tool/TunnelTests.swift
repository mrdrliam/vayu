import Foundation

// No admin prompt, routing writes or traffic. Validate the actual preflight
// against the current machine and exercise the pinned endpoint builder.
let helperDigest = ""
@main struct LocalTunnelChecks {
  static func checkRouteLookups() throws {
    let missing = "route: writing to routing socket: not in table\n"
    let physical = "   route to: 192.0.2.42\n  interface: en1\n      flags: <UP>\n"
    func check(_ v4: String, _ v6: String, uplink: String? = "en1") throws {
      let paths = try [v4, v6].compactMap { try MacTunnel.routeInterface(output: $0, status: 0) }
      try MacTunnel.validateUplink(paths: paths, uplink: uplink)
    }

    try check(physical, missing)
    try check(missing, physical)
    try check(physical, physical)
    do {
      try check(missing, missing)
      preconditionFailure("Accepted a network with no usable route")
    } catch TunError.setup {}
    do {
      try check(physical, missing, uplink: nil)
      preconditionFailure("Accepted a missing uplink")
    } catch TunError.setup {}
    for tunnel in ["utun8", "tun0", "ipsec1"] {
      let route = "  interface: " + tunnel + "\n"
      for (v4, v6) in [(missing, route), (route, missing), (physical, route)] {
        do {
          try check(v4, v6)
          preconditionFailure("Accepted a competing tunnel")
        } catch TunError.conflict {}
      }
    }
    for (text, status) in [
      ("", 0), ("route: permission denied", 0), ("interface:  ", 0),
      (physical + "interface: utun3", 0), (physical, 1),
    ] {
      do {
        _ = try MacTunnel.routeInterface(output: text, status: Int32(status))
        preconditionFailure("Accepted an invalid route result")
      } catch TunError.setup {}
    }
    print("PASS single-stack, dual-stack, missing routes, conflicts and invalid route results")
  }

  static func main() throws {
    try checkRouteLookups()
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
