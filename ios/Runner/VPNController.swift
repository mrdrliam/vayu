import Flutter
import NetworkExtension

/// Own only the configuration installed by this bundle. The connection request
/// is sent in memory on explicit start, never recorded in VPN preferences.
final class VPNController {
  private var manager: NETunnelProviderManager?
  private let provider = (Bundle.main.bundleIdentifier ?? "dev.vayulink.vayu") + ".PacketTunnel"
  private let ok = #"{"success":true}"#
  private let failed = #"{"success":false}"#

  private func load(_ done: @escaping (NETunnelProviderManager?, Error?) -> Void) {
    if let manager {
      done(manager, nil)
      return
    }
    NETunnelProviderManager.loadAllFromPreferences { [self] saved, error in
      manager = saved?.first {
        ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
          == provider
      }
      done(manager, error)
    }
  }

  private func waitFor(
    _ connection: NEVPNConnection, starting: Bool, remaining: Int,
    reply: @escaping FlutterResult
  ) {
    let status = connection.status
    let off = status == .invalid || status == .disconnected
    if (starting && status == .connected) || (!starting && off) {
      reply(ok)
      return
    }
    if remaining <= 0 || (starting && off && remaining < 90) {
      if starting { connection.stopVPNTunnel() }
      reply(failed)
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
      waitFor(connection, starting: starting, remaining: remaining - 1, reply: reply)
    }
  }

  func start(_ request: String, reply: @escaping FlutterResult) {
    load { [self] existing, error in
      let rejected = FlutterError(code: "permission", message: nil, details: nil)
      guard error == nil else {
        reply(rejected)
        return
      }
      let m = existing ?? NETunnelProviderManager()
      guard [.invalid, .disconnected].contains(m.connection.status) else {
        reply(FlutterError(code: "busy", message: nil, details: nil))
        return
      }
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = provider
      proto.serverAddress = "Vayu"
      m.protocolConfiguration = proto
      m.localizedDescription = "Vayu"
      m.isEnabled = true
      m.saveToPreferences { error in
        if error != nil {
          reply(rejected)
          return
        }
        m.loadFromPreferences { error in
          guard error == nil, let session = m.connection as? NETunnelProviderSession
          else {
            reply(rejected)
            return
          }
          self.manager = m
          do {
            try session.startTunnel(options: ["request": Data(request.utf8) as NSData])
            self.waitFor(session, starting: true, remaining: 100, reply: reply)
          } catch { reply(rejected) }
        }
      }
    }
  }

  func status(_ reply: @escaping FlutterResult) {
    load { saved, _ in
      guard let session = saved?.connection as? NETunnelProviderSession,
        [.connected, .reasserting].contains(session.status)
      else {
        reply(nil)
        return
      }
      do {
        try session.sendProviderMessage(Data("session".utf8)) { data in
          DispatchQueue.main.async { reply(data.map { String(decoding: $0, as: UTF8.self) }) }
        }
      } catch { reply(nil) }
    }
  }

  func stop(_ reply: @escaping FlutterResult) {
    load { [self] saved, error in
      guard error == nil else {
        reply(failed)
        return
      }
      guard let c = saved?.connection else {
        reply(ok)
        return
      }
      c.stopVPNTunnel()
      waitFor(c, starting: false, remaining: 50, reply: reply)
    }
  }
}
