import Foundation
import HotspotCore
import os

// NetPilot privileged helper.
//
// Installed by the app with SMAppService.daemon and run by launchd as root
// (Contents/Library/LaunchDaemons/com.machotspotmanager.helper.plist). It exposes
// a single XPC method that accepts typed policy requests from the app bundle that
// contains it, and nothing else. It never runs a shell and only executes
// /sbin/pfctl and /usr/sbin/dnctl with arguments built from validated values.

let log = Logger(subsystem: "com.machotspotmanager.helper", category: "main")

guard geteuid() == 0 else {
    FileHandle.standardError.write(Data("hotspot-helper is started by launchd as root; it is not meant to be run by hand\n".utf8))
    exit(78) // EX_CONFIG
}

/// The XPC client requirement, recomputed for every connection so that a rebuilt
/// app (new cdhash in development) is accepted without restarting the helper.
enum ClientRequirement {
    /// .../NetPilot.app/Contents/MacOS/hotspot-helper -> .../NetPilot.app
    static var appBundlePath: String? {
        guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? app.path : nil
    }

    static func current() -> String? {
        guard let app = appBundlePath, let dr = CodeSigning.designatedRequirement(atPath: app) else { return nil }
        let req = CodeSigning.peerRequirement(designated: dr, identifier: HelperIdentity.appIdentifier,
                                              team: CodeSigning.ownTeamIdentifier())
        return CodeSigning.isValidRequirement(req) ? req : nil
    }
}

final class Exported: NSObject, HotspotHelperXPC {
    let service: HelperService
    init(_ service: HelperService) { self.service = service }

    func perform(_ request: Data, withReply reply: @escaping (Data) -> Void) {
        service.handle(request, reply: reply)
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let service: HelperService
    init(_ service: HelperService) { self.service = service }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard let req = ClientRequirement.current() else {
            log.error("rejecting connection from pid \(c.processIdentifier, privacy: .public): cannot read the containing app's signature")
            return false
        }
        // Enforced by the XPC runtime on every message: a process whose signature
        // does not satisfy the requirement is disconnected before reaching us.
        c.setCodeSigningRequirement(req)
        c.exportedInterface = NSXPCInterface(with: HotspotHelperXPC.self)
        c.exportedObject = Exported(service)
        c.resume()
        log.info("accepted connection from pid \(c.processIdentifier, privacy: .public)")
        return true
    }
}

let service = HelperService()
let delegate = ListenerDelegate(service)
let listener = NSXPCListener(machServiceName: HelperIdentity.machServiceName)
listener.delegate = delegate
listener.resume()
service.start()

// launchd sends SIGTERM on unregister and shutdown. History is flushed; kernel rules are left in place
// on purpose: enforcement must survive a helper restart. The app calls `restore`
// before unregistering, and nothing survives a reboot.
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler {
    log.notice("SIGTERM: flushing history and exiting")
    service.shutdown()
    exit(0)
}
term.resume()

log.notice("hotspot-helper \(HelperService.version, privacy: .public) started (pid \(getpid(), privacy: .public)), client requirement: \(ClientRequirement.current() ?? "UNAVAILABLE", privacy: .public)")
dispatchMain()
