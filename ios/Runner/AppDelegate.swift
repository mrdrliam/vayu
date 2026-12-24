import Flutter
import Network
import PhotosUI
import UIKit

@main
@objc
class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PHPickerViewControllerDelegate
{
  private let queue = DispatchQueue(label: "dev.vayulink.core")
  private let path = NWPathMonitor()
  private var quick = false
  func requestQuick() {
    quick = true
    channel?.invokeMethod("quick", arguments: nil)
  }
  private let vpn = VPNController()
  private var local: String?
  private var pickReply: FlutterResult?
  private var channel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let bridge = FlutterMethodChannel(
      name: "vayu/native",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    path.start(queue: queue)
    channel = bridge
    bridge.setMethodCallHandler { [weak self] method, reply in
      self?.handle(method, reply)
    }
  }

  private func handle(_ method: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    let arg = method.arguments as? String ?? ""
    switch method.method {
    case "network":
      let current = path.currentPath
      reply(
        current.usesInterfaceType(.wifi)
          ? "wifi" : current.usesInterfaceType(.cellular) ? "mobile" : "wired")
    case "takeQuick":
      reply(quick)
      quick = false
    case "private": reply(nil)
    case "pick":
      guard pickReply == nil,
        let root = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene })
          .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController
      else {
        reply(FlutterError(code: "pick", message: nil, details: nil))
        return
      }
      var config = PHPickerConfiguration()
      config.selectionLimit = 1
      config.filter = .images
      let picker = PHPickerViewController(configuration: config)
      pickReply = reply
      picker.delegate = self
      root.present(picker, animated: true)
    case "session":
      if let local { reply(local) } else { vpn.status(reply) }
    case "stop":
      if local != nil {
        queue.async {
          let response = coreStop()
          DispatchQueue.main.async {
            self.local = nil
            reply(response)
          }
        }
      } else {
        vpn.stop(reply)
      }
    case "start":
      guard let request = try? JSONSerialization.jsonObject(with: Data(arg.utf8)) as? [String: Any],
        let config = request["config"] as? [String: Any],
        let session = request["session"] as? [String: Any],
        let meta = try? JSONSerialization.data(withJSONObject: session)
      else {
        reply(FlutterError(code: "core", message: nil, details: nil))
        return
      }
      if request["mode"] as? String == "tun" {
        vpn.start(arg, reply: reply)
      } else {
        queue.async {
          let response = (try? coreStart(config)) ?? #"{"success":false}"#
          DispatchQueue.main.async {
            if coreSucceeded(response) { self.local = String(decoding: meta, as: UTF8.self) }
            reply(response)
          }
        }
      }
    default:
      queue.async {
        let result: Any?
        do {
          switch method.method {
          case "load": result = try Vault().read()
          case "save":
            try Vault().save(arg)
            result = nil
          case "invoke": result = call(arg)
          default: result = FlutterMethodNotImplemented
          }
        } catch { result = FlutterError(code: "vault", message: nil, details: nil) }
        DispatchQueue.main.async { reply(result) }
      }
    }
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    let reply = pickReply
    pickReply = nil
    guard let provider = results.first?.itemProvider else {
      reply?(nil)
      return
    }
    provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
      DispatchQueue.main.async {
        guard let data, data.count <= 10_000_000 else {
          reply?(FlutterError(code: "pick", message: nil, details: nil))
          return
        }
        reply?(FlutterStandardTypedData(bytes: data))
      }
    }
  }
}
