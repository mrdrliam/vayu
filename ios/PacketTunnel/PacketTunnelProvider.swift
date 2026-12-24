import Darwin
import Foundation
import NetworkExtension

// Xray expects Darwin utun frames (four-byte family followed by IP).
// A private datagram pair lets us use the public packetFlow API exclusively.
final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let queue = DispatchQueue(label: "dev.vayulink.tunnel")
  private var source: DispatchSourceRead?
  private var flowSocket: Int32 = -1
  private var token: Data?
  private var generation = 0
  private var running = false
  private let invalid = NSError(domain: "Vayu.Tunnel", code: 1)

  override func startTunnel(
    options: [String: NSObject]?,
    completionHandler completion: @escaping (Error?) -> Void
  ) {
    guard let payload = options?["request"] as? Data,
      let request = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
      request["mode"] as? String == "tun",
      let cfg = request["config"] as? [String: Any],
      let session = request["session"] as? [String: Any],
      let metadata = try? JSONSerialization.data(withJSONObject: session),
      let resolver = request["resolver"] as? String,
      ["1.1.1.1", "8.8.8.8", "9.9.9.9"].contains(resolver)
    else {
      completion(invalid)
      return
    }
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.77.1")
    let v4 = NEIPv4Settings(addresses: ["198.18.77.2"], subnetMasks: ["255.255.255.252"])
    v4.includedRoutes = [.default()]
    settings.ipv4Settings = v4
    let v6 = NEIPv6Settings(addresses: ["fd76:6179:7500::2"], networkPrefixLengths: [64])
    v6.includedRoutes = [.default()]
    settings.ipv6Settings = v6
    let dns = NEDNSSettings(servers: [resolver])
    dns.matchDomains = [""]
    settings.dnsSettings = dns
    settings.mtu = 1500
    setTunnelNetworkSettings(settings) { error in
      self.queue.async {
        if let error {
          completion(error)
          return
        }
        do {
          try self.open(cfg)
          self.token = metadata
          completion(nil)
        } catch {
          self.shutdown()
          completion(self.invalid)
        }
      }
    }
  }

  private func open(_ config: [String: Any]) throws {
    var pair = [Int32](repeating: -1, count: 2)
    guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0 else { throw invalid }
    flowSocket = pair[0]
    defer { close(pair[1]) }
    guard fcntl(flowSocket, F_SETFL, O_NONBLOCK) == 0 else { throw invalid }
    var cfg = config
    cfg["env"] = ["xray.tun.fd": String(pair[1])]
    guard coreSucceeded(try coreStart(cfg)) else { throw invalid }
    running = true
    let reader = DispatchSource.makeReadSource(fileDescriptor: flowSocket, queue: queue)
    reader.setEventHandler { [weak self] in self?.receive() }
    source = reader
    reader.resume()
    forward(generation)
  }

  private func forward(_ version: Int) {
    packetFlow.readPackets { [weak self] packets, protocols in
      guard let self else { return }
      self.queue.async {
        guard self.running, self.generation == version else { return }
        for (packet, family) in zip(packets, protocols) {
          var af = family.uint32Value.bigEndian
          var frame = Data(bytes: &af, count: 4)
          frame.append(packet)
          _ = frame.withUnsafeBytes { bytes in
            Darwin.send(self.flowSocket, bytes.baseAddress, bytes.count, 0)
          }
        }
        self.forward(version)
      }
    }
  }

  private func receive() {
    guard running else { return }
    var packets = [Data]()
    var protocols = [NSNumber]()
    var frame = [UInt8](repeating: 0, count: 65540)
    let capacity = frame.count
    for _ in 0..<32 {
      let n = recv(flowSocket, &frame, capacity, 0)
      guard n > 4 else { break }
      let family = Int32(frame[3])
      guard family == AF_INET || family == AF_INET6 else { continue }
      protocols.append(NSNumber(value: family))
      packets.append(Data(frame[4..<n]))
    }
    if !packets.isEmpty { packetFlow.writePackets(packets, withProtocols: protocols) }
  }

  override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
    queue.async { completionHandler?(messageData == Data("session".utf8) ? self.token : nil) }
  }

  private func shutdown() {
    generation += 1
    token = nil
    if running { _ = coreStop() }
    running = false
    if let source {
      let fd = flowSocket
      source.setCancelHandler { close(fd) }
      source.cancel()
      self.source = nil
    } else if flowSocket >= 0 {
      close(flowSocket)
    }
    flowSocket = -1
  }

  override func stopTunnel(
    with reason: NEProviderStopReason, completionHandler: @escaping () -> Void
  ) {
    queue.async {
      self.shutdown()
      completionHandler()
    }
  }
}
