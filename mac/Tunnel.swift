import CryptoKit
import Darwin
import Foundation
import SystemConfiguration

@_silgen_name("vayu_listen") private func listenLocal(_ path: UnsafePointer<CChar>) -> Int32
@_silgen_name("vayu_accept") private func acceptHelper(_ socket: Int32, _ timeout: Int32) -> Int32
@_silgen_name("vayu_transfer") private func receiveTunnel(_ socket: Int32, _ descriptor: Int32)
  -> Int32
@_silgen_name("vayu_ready") private func handshake(_ socket: Int32, _ send: Int32) -> Int32

typealias ObjectMap = [String: Any]

enum TunError: Error { case permission, setup, conflict }

// Xray always runs as the signed-in user. Only the short-lived, fixed-function
// adapter helper requests authorization. A profile never goes to that process.
final class MacTunnel {
  private var network: String?
  private var device: String?

  // On macOS, route(8) can report ESRCH on stderr and still exit successfully.
  // Only this diagnostic means the address family has no route. Unknown output
  // must not hide a competing tunnel or be mistaken for an offline family.
  static func routeInterface(output: String, status: Int32) throws -> String? {
    let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
    if text == "route: writing to routing socket: not in table" { return nil }
    guard status == 0 else { throw TunError.setup }
    let fields = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { $0.hasPrefix("interface:") }
    guard fields.count == 1 else { throw TunError.setup }
    let name = String(fields[0].dropFirst("interface:".count)).trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else { throw TunError.setup }
    return name
  }

  // A numeric route lookup asks the kernel for an interface. No packet is
  // transmitted, and no DNS request or routing change is made here.
  static func routeInterfaces() throws -> [String] {
    var result = [String]()
    for (family, address) in [("-inet", "192.0.2.42"), ("-inet6", "2001:db8::42")] {
      let query = Process()
      query.executableURL = URL(fileURLWithPath: "/sbin/route")
      query.arguments = ["-n", "get", family, address]
      query.environment = ["LC_ALL": "C"]
      let output = Pipe()
      query.standardOutput = output
      query.standardError = output
      do { try query.run() } catch { throw TunError.setup }
      let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      query.waitUntilExit()
      guard query.terminationReason == .exit else { throw TunError.setup }
      if let name = try routeInterface(output: lines, status: query.terminationStatus) {
        result.append(name)
      }
    }
    return result
  }

  static func preflight() throws {
    try validateUplink(paths: routeInterfaces(), uplink: uplink())
  }

  static func validateUplink(paths: [String], uplink: String?) throws {
    if paths.contains(where: {
      $0.hasPrefix("utun") || $0.hasPrefix("tun") || $0.hasPrefix("ipsec")
    }) {
      throw TunError.conflict
    }
    guard !paths.isEmpty, uplink != nil else { throw TunError.setup }
  }

  static func uplink() -> String? {
    for family in ["IPv4", "IPv6"] {
      let key = "State:/Network/Global/\(family)" as CFString
      if let info = SCDynamicStoreCopyValue(nil, key) as? ObjectMap,
        let name = info["PrimaryInterface"] as? String, !name.isEmpty,
        !name.hasPrefix("utun"), !name.hasPrefix("tun"),
        name != "lo0", if_nametoindex(name) > 0
      {
        return name
      }
    }
    return nil
  }
  var hasLostNetwork: Bool {
    guard let network, let device else { return false }
    return network != Self.uplink() || if_nametoindex(device) == 0
  }
  func reset() {
    network = nil
    device = nil
  }

  // Resolve only the relay, before installing routes. Keep the name in the
  // actual outbound so the original SNI, Host and certificate checks survive.
  static func prepared(_ config: ObjectMap, uplink: String, resolver: String) throws -> ObjectMap {
    guard var outputs = config["outbounds"] as? [ObjectMap],
      (1...4).contains(outputs.count), let relay = outputs[0]["tag"] as? String,
      relay == "proxy",
      let incoming = config["inbounds"] as? [ObjectMap],
      let tunnel = incoming.first?["tag"] as? String,
      incoming.first?["protocol"] as? String == "tun"
    else { throw TunError.setup }
    var cfg = config
    var hosts = [String: [String]]()
    var tags = Set<String>()
    for index in outputs.indices {
      guard let tag = outputs[index]["tag"] as? String, tags.insert(tag).inserted else {
        throw TunError.setup
      }
      if tag == "direct-ir", outputs[index]["protocol"] as? String == "freedom" {
        outputs[index]["streamSettings"] = ["sockopt": ["interface": uplink]]
        continue
      }
      guard ["proxy", "spare1", "spare2"].contains(tag),
        let settings = outputs[index]["settings"] as? ObjectMap
      else { throw TunError.setup }
      var stream = outputs[index]["streamSettings"] as? ObjectMap ?? [:]
      var sock: ObjectMap = ["interface": uplink]
      var names = [String]()
      if let host = settings["address"] as? String { names.append(host) }
      if let peers = settings["peers"] as? [ObjectMap] {
        for peer in peers {
          if let address = peer["endpoint"] as? String,
            let name = URLComponents(string: "udp://" + address)?.host
          {
            names.append(name.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
          }
        }
      }
      guard !names.isEmpty else { throw TunError.setup }
      for name in names {
        guard !name.isEmpty, !name.utf8.contains(0) else { throw TunError.setup }
        var a4 = in_addr()
        var a6 = in6_addr()
        if inet_pton(AF_INET, name, &a4) == 1 || inet_pton(AF_INET6, name, &a6) == 1 { continue }
        var head: UnsafeMutablePointer<addrinfo>?
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_flags = AI_ADDRCONFIG
        guard getaddrinfo(name, nil, &hints, &head) == 0, let head else { throw TunError.setup }
        defer { freeaddrinfo(head) }
        var next: UnsafeMutablePointer<addrinfo>? = head
        var answers = [String]()
        while let item = next?.pointee {
          var address = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          if getnameinfo(
            item.ai_addr, item.ai_addrlen, &address, socklen_t(address.count), nil, 0,
            NI_NUMERICHOST)
            == 0
          {
            answers.append(String(cString: address))
          }
          next = item.ai_next
        }
        guard !answers.isEmpty else { throw TunError.setup }
        hosts["full:" + name.lowercased()] = answers
      }
      if !hosts.isEmpty { sock["domainStrategy"] = "ForceIP" }
      stream["sockopt"] = sock
      outputs[index]["streamSettings"] = stream
    }
    if resolver == "original" {
      if !hosts.isEmpty { cfg["dns"] = ["hosts": hosts, "servers": ["localhost"]] }
    } else {
      // A resolver assigned by the access network may ignore a query arriving
      // from the exit server. Resolve A/AAAA in Xray instead. Numeric HTTPS
      // endpoints and pinned relay addresses avoid recursive system lookups.
      let servers: [String]
      switch resolver {
      case "1.1.1.1", "8.8.8.8": servers = [resolver]
      default: servers = ["1.1.1.1", "8.8.8.8"]
      }
      let endpoints: [ObjectMap] = servers.map {
        ["address": "https://" + $0 + "/dns-query", "timeoutMs": 2500]
      }
      cfg["dns"] =
        [
          "tag": "vayu-doh", "hosts": hosts, "servers": endpoints,
          "enableParallelQuery": false,
        ] as ObjectMap
      outputs.append(["protocol": "dns", "tag": "vayu-resolver", "settings": ObjectMap()])
      // Only port 53 from the TUN enters the DNS handler. Queries to the
      // upstream HTTPS resolver always use the selected Xray relay.
      var routing = cfg["routing"] as? ObjectMap ?? [:]
      var upstream: ObjectMap = ["type": "field", "inboundTag": ["vayu-doh"]]
      if routing["balancers"] != nil {
        upstream["balancerTag"] = "smart"
      } else {
        upstream["outboundTag"] = relay
      }
      let rules: [ObjectMap] = [
        upstream,
        [
          "type": "field", "inboundTag": [tunnel], "port": "53", "network": "tcp,udp",
          "outboundTag": "vayu-resolver",
        ],
      ]
      let userRules = routing["rules"] as? [ObjectMap] ?? []
      routing["rules"] = rules + userRules
      routing["domainStrategy"] = "AsIs"
      cfg["routing"] = routing
    }
    cfg["outbounds"] = outputs
    return cfg
  }

  private func authorize(path: String) throws -> Process {
    guard let bin = Bundle.main.url(forAuxiliaryExecutable: "VayuTun"),
      let bytes = try? Data(contentsOf: bin),
      bytes.count < 110000,
      SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == helperDigest
    else { throw TunError.setup }
    // All variable inputs are either fixed-format values created here
    // (UUID, PID, UID) or a pinned, signed executable in Base64. Never
    // execute an elevated file out of a user-writable bundle or directory.
    let command = """
      set -eu
      umask 077
      d=$(/usr/bin/mktemp -d /private/var/tmp/vayu.XXXXXXXX)
      trap '/bin/rm "$d/VayuTun" 2>/dev/null || true; /bin/rmdir "$d"' EXIT
      /usr/bin/printf '%s' '\(bytes.base64EncodedString())' | /usr/bin/base64 -D > "$d/VayuTun"
      /bin/chmod 700 "$d/VayuTun"
      "$d/VayuTun" '\(path)' \(getuid()) \(getpid())
      """
    let script = """
      on run args
        do shell script (item 1 of args) with administrator privileges with prompt "Vayu TUN – create a temporary network interface and IPv4/IPv6 routes."
      end run
      """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script, command]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw TunError.permission }
    return process
  }

  func start(
    config: ObjectMap, resolver: String, run: (ObjectMap) throws -> String,
    stop: () -> Void
  ) throws -> String {
    try Self.preflight()
    guard let link = Self.uplink() else { throw TunError.setup }
    var cfg = try Self.prepared(config, uplink: link, resolver: resolver)
    let directory = "/private/tmp/vayu-" + UUID().uuidString
    guard mkdir(directory, 0o700) == 0 else { throw TunError.setup }
    let path = directory + "/control"
    defer {
      unlink(path)
      rmdir(directory)
    }
    let server = path.withCString { listenLocal($0) }
    guard server >= 0 else { throw TunError.setup }
    defer { close(server) }
    let auth = try authorize(path: path)
    var client: Int32 = -1
    let deadline = ProcessInfo.processInfo.systemUptime + 100
    while auth.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
      client = acceptHelper(server, 150)
      if client >= 0 { break }
    }
    guard client >= 0 else {
      if auth.isRunning { auth.terminate() }
      throw TunError.permission
    }
    defer { close(client) }
    let fd = receiveTunnel(client, -1)
    guard fd >= 0 else { throw TunError.setup }
    defer { close(fd) }
    var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
    var size = socklen_t(name.count)
    guard getsockopt(fd, 2, 2, &name, &size) == 0,
      String(cString: name).hasPrefix("utun"), Self.uplink() == link
    else { throw TunError.setup }
    try Self.preflight()
    cfg["env"] = ["xray.tun.fd": String(fd)]
    let response = try run(cfg)
    guard let json = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? ObjectMap,
      json["success"] as? Bool == true
    else { throw TunError.setup }
    guard handshake(client, 1) == 1, handshake(client, 0) == 1 else {
      stop()
      throw TunError.setup
    }
    let tunnelName = String(cString: name)
    // The helper installs both families even on an IPv4-only uplink.
    guard let interfaces = try? Self.routeInterfaces(), interfaces.count == 2,
      interfaces.allSatisfy({ $0 == tunnelName })
    else {
      stop()
      throw TunError.setup
    }
    device = tunnelName
    network = link
    return response
  }
}
