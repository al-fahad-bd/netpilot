import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Native-looking chrome: content extends under a transparent title bar,
    // so the Flutter sidebar sits behind the traffic-light buttons.
    self.title = "NetPilot"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = false

    self.minSize = NSSize(width: 1040, height: 680)
    let size = NSSize(width: 1320, height: 860)
    if let screen = NSScreen.main?.visibleFrame {
      let origin = NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
      self.setFrame(NSRect(origin: origin, size: size), display: true)
    } else {
      self.setContentSize(size)
    }
    self.setFrameAutosaveName("MainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    NetworkBridge.register(with: flutterViewController.registrar(forPlugin: "NetworkBridge"))

    super.awakeFromNib()
  }
}
