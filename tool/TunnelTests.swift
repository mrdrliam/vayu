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
      "inbounds": [["protocol": "tun", "tag": "in", "settings": ["mtu": 1500, "name": "vayu"]]],
      "outbounds": [
        [
          "protocol": "vless", "tag": "proxy", "settings": ["address": "localhost"],
          "streamSettings": ["network": "ws", "security": "tls"],
        ]
      ],
    ]
    let prepared = try MacTunnel.prepared(cfg, uplink: "lo0", resolver: "auto")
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
    var multi = cfg
    var relays = cfg["outbounds"] as! [ObjectMap]
    var alternate = relays[0]
    alternate["tag"] = "spare1"
    relays.append(["tag": "direct-ir", "protocol": "freedom"])
    relays.append(alternate)
    multi["outbounds"] = relays
    multi["routing"] = ["balancers": [["tag": "smart"]]]
    let balanced = try MacTunnel.prepared(multi, uplink: "lo0", resolver: "auto")
    let route = balanced["routing"] as! ObjectMap
    precondition(route["balancers"] != nil)
    precondition((route["rules"] as! [ObjectMap]).first?["balancerTag"] as? String == "smart")
    for out in (balanced["outbounds"] as! [ObjectMap]).prefix(3) {
      let stream = out["streamSettings"] as! ObjectMap
      precondition((stream["sockopt"] as! ObjectMap)["interface"] as? String == "lo0")
    }
    print("PASS standby interface pinning and balanced DNS")
    let cf = "https://1.1.1.1/dns-query"
    let google = "https://8.8.8.8/dns-query"
    for (mode, expected) in [
      ("auto", [cf, google]), ("1.1.1.1", [cf]), ("8.8.8.8", [google]), ("invalid", [cf, google]),
    ] {
      let config = try MacTunnel.prepared(cfg, uplink: "lo0", resolver: mode)
      let dns = config["dns"] as! ObjectMap
      let endpoints = dns["servers"] as! [ObjectMap]
      precondition(endpoints.compactMap { $0["address"] as? String } == expected)
      let rules = (config["routing"] as! ObjectMap)["rules"] as! [ObjectMap]
      precondition(rules[0]["inboundTag"] as? [String] == [dns["tag"] as! String])
      precondition(rules[0]["outboundTag"] as? String == "proxy")
      precondition(rules[1]["inboundTag"] as? [String] == ["in"])
      precondition(rules[1]["port"] as? String == "53")
      precondition(rules[1]["network"] as? String == "tcp,udp")
    }
    let original = try MacTunnel.prepared(cfg, uplink: "lo0", resolver: "original")
    precondition(original["routing"] == nil)
    precondition((original["outbounds"] as! [ObjectMap]).count == 1)
    precondition((original["dns"] as! ObjectMap)["servers"] as? [String] == ["localhost"])
    print("PASS tunnel DNS resolver selection, relay routing and original mode")
    if CommandLine.arguments.count == 2 {
      // Hand the native configuration to the in-memory packet test. Its
      // outbound is replaced with a local-only UDP echo fixture there.
      try JSONSerialization.data(withJSONObject: prepared)
        .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
    if CommandLine.arguments.count == 3 {
      let raw = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
      var split = try JSONSerialization.jsonObject(with: raw) as! ObjectMap
      var outs = split["outbounds"] as! [ObjectMap]
      outs[0]["settings"] = ["address": "127.0.0.1"]
      split["outbounds"] = outs
      for mode in ["original", "auto"] {
        let config = try MacTunnel.prepared(split, uplink: "lo0", resolver: mode)
        let rules = (config["routing"] as! ObjectMap)["rules"] as! [ObjectMap]
        let tags = rules.map { $0["outboundTag"] as! String }
        let first = mode == "auto" ? ["proxy", "vayu-resolver"] : []
        precondition(tags == first + ["direct-ir", "direct-ir"])
        let direct = (config["outbounds"] as! [ObjectMap])[1]
        let stream = direct["streamSettings"] as! ObjectMap
        let sock = stream["sockopt"] as! ObjectMap
        precondition(sock["interface"] as? String == "lo0")
        if mode == "auto" {
          try JSONSerialization.data(withJSONObject: config)
            .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
      }
      print("PASS macOS TUN DNS priority, geo rule preservation and physical interface binding")
    }
  }
}
