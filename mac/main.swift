import Cocoa
import CryptoKit
import FlutterMacOS
import Security
import UniformTypeIdentifiers

final class App: FlutterAppDelegate {
  var window: NSWindow!
  let proxy = SystemProxy()
  let tunnel = MacTunnel()
  func stopCore() {
    _ = coreStop()
    tunnel.reset()
    session = nil
  }
  var session: String?
  override func applicationWillTerminate(_ note: Notification) {
    worker.sync {
      if session != nil {
        try? proxy.change(enable: false)
        stopCore()
      }
    }
  }
  var bridge: FlutterMethodChannel!
  let worker = DispatchQueue(label: "dev.vayulink.engine")
  override func applicationDidFinishLaunching(_ note: Notification) {
    let vc = FlutterViewController(project: nil)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1152, height: 760),
      styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "Vayu"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(calibratedRed: 0.035, green: 0.06, blue: 0.09, alpha: 1)
    window.appearance = NSAppearance(named: .darkAqua)
    window.isMovableByWindowBackground = false
    window.minSize = NSSize(width: 395, height: 620)
    window.contentViewController = vc
    let available = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1180, height: 800)
    window.setContentSize(
      NSSize(width: min(1152, available.width - 28), height: min(760, available.height - 30)))
    window.center()
    mainFlutterWindow = window
    bridge = FlutterMethodChannel(name: "vayu/native", binaryMessenger: vc.engine.binaryMessenger)
    bridge.setMethodCallHandler { [weak self] c, reply in
      if c.method == "drag" {
        if let e = NSApp.currentEvent { self?.window.performDrag(with: e) }
        reply(nil)
        return
      }
      if c.method == "pick" {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic]
        panel.begin { status in
          guard status == .OK, let url = panel.url else {
            reply(nil)
            return
          }
          guard let info = try? url.resourceValues(forKeys: [.fileSizeKey]),
            (info.fileSize ?? Int.max) <= 10_000_000,
            let bytes = try? Data(contentsOf: url)
          else {
            reply(FlutterError(code: "pick", message: nil, details: nil))
            return
          }
          reply(FlutterStandardTypedData(bytes: bytes))
        }
        return
      }
      guard let self = self else { return }
      self.worker.async { [self] in
        let arg = c.arguments as? String ?? ""
        var answer: Any?
        do {
          switch c.method {
          case "invoke": answer = call(arg)
          case "tunPreflight": try MacTunnel.preflight()
          case "session":
            if self.tunnel.hasLostNetwork { self.stopCore() }
            answer = self.session
          case "recover": try self.proxy.change(enable: false)
          case "stale": answer = self.proxy.owned && self.session == nil
          case "stop":
            try self.proxy.change(enable: false)
            answer = call(arg)
            self.tunnel.reset()
            self.session = nil
          case "start":
            let request = try JSONSerialization.jsonObject(with: Data(arg.utf8)) as! [String: Any]
            func encode(_ o: Any) throws -> String {
              String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self)
            }
            guard self.session == nil, let config = request["config"] as? ObjectMap,
              let metadata = request["session"] as? ObjectMap
            else { throw TunError.setup }
            let info = try encode(metadata)
            if request["mode"] as? String == "tun" {
              guard !self.proxy.owned else { throw Failure.proxy }
              answer = try self.tunnel.start(
                config: config, resolver: request["resolver"] as? String ?? "auto",
                run: coreStart, stop: self.stopCore)
              self.session = info
            } else {
              let response = try coreStart(config)
              if (try JSONSerialization.jsonObject(with: Data(response.utf8)) as? ObjectMap)?[
                "success"] as? Bool == true
              {
                if request["system"] as? Bool == true {
                  do { try self.proxy.change(enable: true) } catch {
                    try? self.proxy.change(enable: false)
                    self.stopCore()
                    throw Failure.proxy
                  }
                }
                self.session = info
              }
              answer = response
            }
          case "load": answer = try Vault().read()
          case "save": try Vault().save(arg)
          default: answer = FlutterMethodNotImplemented
          }
        } catch TunError.permission {
          answer = FlutterError(code: "tunAuth", message: nil, details: nil)
        } catch TunError.conflict {
          answer = FlutterError(code: "tunConflict", message: nil, details: nil)
        } catch is TunError {
          answer = FlutterError(code: "tun", message: nil, details: nil)
        } catch Failure.proxy {
          answer = FlutterError(code: "proxy", message: nil, details: nil)
        } catch { answer = FlutterError(code: "vault", message: nil, details: nil) }
        let result = answer
        DispatchQueue.main.async { reply(result) }
      }
    }
    let menu = NSMenu()
    func submenu(_ title: String, _ items: [(String, Selector, String)]) {
      let root = NSMenuItem()
      menu.addItem(root)
      let m = NSMenu(title: title)
      root.submenu = m
      for (name, action, key) in items {
        m.addItem(withTitle: name, action: action, keyEquivalent: key)
      }
    }
    submenu(
      "Vayu",
      [
        ("Hide Vayu", #selector(NSApplication.hide(_:)), "h"),
        ("Quit Vayu", #selector(NSApplication.terminate(_:)), "q"),
      ])
    submenu(
      "Edit",
      [
        ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
        ("Paste", #selector(NSText.paste(_:)), "v"),
        ("Select All", #selector(NSText.selectAll(_:)), "a"),
      ])
    NSApp.mainMenu = menu
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    super.applicationDidFinishLaunching(note)
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
