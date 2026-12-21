import Darwin
import Foundation

/// The only executables the networking core may run. Absolute paths, argv arrays,
/// no shell, no PATH lookup: nothing from the UI is ever interpreted as a command.
/// Arguments are built inside HotspotCore from validated types (IPAddress, Int, etc.).
public enum SystemTool: String, Sendable {
    case pfctl = "/sbin/pfctl"
    case dnctl = "/usr/sbin/dnctl"
}

public struct ToolResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public var combined: String { stdout + stderr }
}

public enum ToolRunner {
    public static var isRoot: Bool { geteuid() == 0 }

    @discardableResult
    public static func run(_ tool: SystemTool, _ args: [String], stdin: String? = nil, check: Bool = true) throws -> ToolResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool.rawValue)
        p.arguments = args
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = inPipe

        // Drain both pipes concurrently so a chatty tool cannot deadlock on a full pipe.
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        try p.run()
        if let stdin { inPipe.fileHandleForWriting.write(Data(stdin.utf8)) }
        try? inPipe.fileHandleForWriting.close()
        p.waitUntilExit()
        group.wait()

        let r = ToolResult(status: p.terminationStatus,
                           stdout: String(decoding: outData, as: UTF8.self),
                           stderr: String(decoding: errData, as: UTF8.self))
        if check && r.status != 0 {
            throw CoreError.toolFailed(tool: tool.rawValue, args: args, status: r.status, stderr: r.stderr)
        }
        return r
    }
}

/// Typed sysctl reads (no `sysctl` binary needed).
public enum SysctlValue {
    public static func int(_ name: String) -> Int? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
    }
}
