import Foundation
import MCP
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

func getUsage(provider: String?, timeout: TimeInterval = 25) -> Value {
    guard let arguments = Usage.arguments(provider: provider) else {
        return failure("invalid_provider")
    }
    let process = Process()
    let pipe = Pipe()
    // No shell, no MCP stdin, and no credentials/raw diagnostics in logs.
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    let path = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":")
        .filter { $0.hasPrefix("/") }.joined(separator: ":")
    guard !path.isEmpty else { return failure("codexbar_not_found") }
    environment["PATH"] = path
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    do { try process.run() } catch { return failure("cli_error") }

    let reader = pipe.fileHandleForReading
    try? pipe.fileHandleForWriting.close()
    defer {
        try? reader.close()
        if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
    }

    // Drain concurrently with execution via poll; neither full pipes nor a stalled CLI
    // can block the tool beyond its deadline. Never persist raw output.
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
    while true {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return failure("timeout") }
        let ready = poll(&fd, 1, Int32((remaining * 1000).rounded(.up)))
        if ready == 0 { return failure("timeout") }
        if ready < 0 {
            if errno == EINTR { continue }
            return failure("cli_error")
        }
        let count = buffer.withUnsafeMutableBytes { bytes in
            read(fd.fd, bytes.baseAddress, bytes.count)
        }
        if count == 0 { break }
        if count < 0 {
            if errno == EINTR { continue }
            return failure("cli_error")
        }
        guard data.count + count <= 4_000_000 else { return failure("invalid_response") }
        data.append(contentsOf: buffer.prefix(count))
    }
    while process.isRunning {
        guard ProcessInfo.processInfo.systemUptime < deadline else { return failure("timeout") }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return Usage.response(data: data, exit: process.terminationStatus)
}
