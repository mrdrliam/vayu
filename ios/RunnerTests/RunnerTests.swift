import Foundation
import Testing

struct RunnerTests {
  @Test func packetExtensionIsEmbedded() throws {
    let plugins = try #require(Bundle.main.builtInPlugInsURL)
    let tunnel = try #require(Bundle(url: plugins.appendingPathComponent("PacketTunnel.appex")))
    let appID = try #require(Bundle.main.bundleIdentifier)
    #expect(tunnel.bundleIdentifier == appID + ".PacketTunnel")
    let metadata = try #require(tunnel.infoDictionary?["NSExtension"] as? [String: String])
    #expect(metadata["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel")
    #expect(
      tunnel.infoDictionary?["CFBundleVersion"] as? String == Bundle.main.infoDictionary?[
        "CFBundleVersion"] as? String)
  }
}
