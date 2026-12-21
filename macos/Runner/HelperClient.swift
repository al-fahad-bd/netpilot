import Foundation
import HotspotCore
import ServiceManagement
import os

/// App side of the privileged helper: SMAppService registration plus the XPC client.
///
/// The app never runs as root. It registers the launchd daemon embedded in its own
/// bundle (macOS asks the user to approve it in System Settings → General →
/// Login Items & Extensions) and talks to it over a privileged mach service whose
/// peer must be the exact helper binary this bundle ships.
///
/// Not thread-safe by design: NetworkBridge calls it only from its serial queue.
final class HelperClient {
  enum State: String {
    case notRegistered, requiresApproval, enabled, notFound
  }

  struct Probe {
    var response: HelperResponse?
    var error: String?
    var at: Date
    var running: Bool { response?.ok == true && error == nil }
  }

  enum Failure: Error, CustomStringConvertible {
    case notEmbedded, unsigned, timeout, badReply, connection(String)
    var description: String {
      switch self {
      case .notEmbedded: return "the helper is not embedded in this build (Contents/MacOS/hotspot-helper missing)"
      case .unsigned: return "cannot read the embedded helper's code signature"
      case .timeout: return "the helper did not answer in time"
      case .badReply: return "the helper sent an unreadable reply"
      case .connection(let m): return m
      }
    }
  }

  private static let log = Logger(subsystem: "com.machotspotmanager.app", category: "helper-client")
  private let service = SMAppService.daemon(plistName: HelperIdentity.launchdPlistName)
  private var connection: NSXPCConnection?
  private var lastProbe: Probe?

  static var helperPath: String {
    Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/hotspot-helper").path
  }

  var isEmbedded: Bool { FileManager.default.isExecutableFile(atPath: Self.helperPath) }

  var state: State {
    switch service.status {
    case .notRegistered: return .notRegistered
    case .enabled: return .enabled
    case .requiresApproval: return .requiresApproval
    case .notFound: return .notFound
    @unknown default: return .notFound
    }
  }

  // MARK: Registration

  /// Registers the daemon. Usually ends in `.requiresApproval` the first time.
  func register() throws -> State {
    guard isEmbedded else { throw Failure.notEmbedded }
    do {
      try service.register()
    } catch {
      // register() throws "Operation not permitted" while approval is pending,
      // which is the expected first-run outcome, not a failure.
      let s = state
      Self.log.notice("register: \(String(describing: error), privacy: .public) (status \(s.rawValue, privacy: .public))")
      if s != .requiresApproval && s != .enabled { throw error }
    }
    lastProbe = nil
    return state
  }

  func unregister() throws {
    let done = DispatchSemaphore(value: 0)
    var failure: Error?
    service.unregister { error in
      failure = error
      done.signal()
    }
    if done.wait(timeout: .now() + 20) == .timedOut { throw Failure.timeout }
    invalidate()
    if let failure { throw failure }
  }

  func openSystemSettings() {
    SMAppService.openSystemSettingsLoginItems()
  }

  // MARK: XPC

  /// Liveness, cached for `maxAge` seconds. Never contacts launchd unless the daemon is enabled.
  func probe(maxAge: TimeInterval) -> Probe {
    if let p = lastProbe, Date().timeIntervalSince(p.at) < maxAge { return p }
    var p = Probe(at: Date())
    if state != .enabled {
      p.error = "not installed"
    } else {
      do {
        let r = try send(HelperRequest(.snapshot), timeout: 5)
        p.response = r
        if !r.ok { p.error = r.error ?? "helper error" }
      } catch {
        p.error = "\(error)"
      }
    }
    lastProbe = p
    return p
  }

  func invalidateProbeCache() { lastProbe = nil }

  /// Most recent successful snapshot, without contacting the helper.
  var cachedSnapshot: HelperResponse? { lastProbe?.running == true ? lastProbe?.response : nil }

  func send(_ request: HelperRequest, timeout: TimeInterval = 30) throws -> HelperResponse {
    let conn = try connect()
    let box = ReplyBox()
    let proxy = conn.remoteObjectProxyWithErrorHandler { error in
      box.finish(.failure(Failure.connection(error.localizedDescription)))
    } as? HotspotHelperXPC
    guard let proxy else { throw Failure.connection("XPC proxy has the wrong type") }
    proxy.perform(try HelperCoding.encoder().encode(request)) { data in
      if let r = try? HelperCoding.decoder().decode(HelperResponse.self, from: data) {
        box.finish(.success(r))
      } else {
        box.finish(.failure(Failure.badReply))
      }
    }
    guard box.wait(timeout) else {
      invalidate()
      throw Failure.timeout
    }
    let response: HelperResponse
    do {
      response = try box.result!.get()
    } catch {
      // Invalidated or interrupted (helper restarted / unregistered): reconnect next time.
      invalidate()
      throw error
    }
    if request.command == .snapshot { lastProbe = Probe(response: response, error: response.ok ? nil : response.error, at: Date()) }
    return response
  }

  private func connect() throws -> NSXPCConnection {
    if let c = connection { return c }
    guard isEmbedded else { throw Failure.notEmbedded }
    guard let dr = CodeSigning.designatedRequirement(atPath: Self.helperPath) else { throw Failure.unsigned }
    let requirement = CodeSigning.peerRequirement(designated: dr, identifier: HelperIdentity.helperIdentifier,
                                                  team: CodeSigning.ownTeamIdentifier())
    let c = NSXPCConnection(machServiceName: HelperIdentity.machServiceName, options: .privileged)
    c.remoteObjectInterface = NSXPCInterface(with: HotspotHelperXPC.self)
    // Refuse to talk to anything but the helper binary embedded in this bundle.
    c.setCodeSigningRequirement(requirement)
    c.invalidationHandler = { Self.log.info("helper connection invalidated") }
    c.resume()
    connection = c
    return c
  }

  func invalidate() {
    connection?.invalidate()
    connection = nil
    lastProbe = nil
  }
}

/// One-shot reply slot shared between the XPC reply and error handlers.
private final class ReplyBox: @unchecked Sendable {
  private let lock = NSLock()
  private let sem = DispatchSemaphore(value: 0)
  private(set) var result: Result<HelperResponse, Error>?

  func finish(_ r: Result<HelperResponse, Error>) {
    lock.lock()
    defer { lock.unlock() }
    guard result == nil else { return }
    result = r
    sem.signal()
  }

  func wait(_ timeout: TimeInterval) -> Bool {
    sem.wait(timeout: .now() + timeout) == .success
  }
}
