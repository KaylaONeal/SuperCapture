import Darwin
import Foundation
import SuperCaptureCore

struct CLIWirePayload: Codable {
    let arguments: [String]
}

let usageText = """
SuperCapture Direct CLI (1.1.0)

Usage:
  supercapture capture [options]
  supercapture --whiteboard [--transparent]
  supercapture --repeat
  supercapture --history
  supercapture --version
  supercapture --help

Capture options:
  --region x,y,w,h    Capture an exact screen region in logical points
  --window            Capture the active window
  --delay N           Wait N seconds (0-30) before capturing
  --cursor            Include the mouse cursor
  --pin               Pin the captured image as a floating panel
  --ocr               Extract text via Apple Vision
  --qr                Decode barcodes and QR codes
  --auto-redact       Auto-redact detected PII and credentials
  --output PATH       Save rendered image directly to PATH
"""

let rawArgs = Array(CommandLine.arguments.dropFirst())
let argsToParse = rawArgs.isEmpty ? ["--help"] : rawArgs

let command: CLICommand
do {
    command = try CLICommandParser.parse(argsToParse)
} catch {
    fputs("supercapture: invalid arguments (\(error))\n\n\(usageText)\n", stderr)
    exit(2)
}

switch command {
case .version:
    print("supercapture 1.1.0 (Direct Full Edition)")
    exit(0)
case .help:
    print(usageText)
    exit(0)
case .capture, .whiteboard, .repeatLastCapture, .openHistory:
    let socketPath = "/tmp/supercapture-\(getuid()).sock"
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
        fputs("supercapture: unable to open IPC socket\n", stderr)
        exit(1)
    }
    defer { close(fd) }

    var noSigPipe: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    var timeout = timeval(tv_sec: 45, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    _ = socketPath.withCString { strncpy(&addr.sun_path.0, $0, maxLen - 1) }

    let connectResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connectResult == 0 else {
        fputs("supercapture: SuperCapture Direct is not running (socket \(socketPath) unavailable)\n", stderr)
        exit(1)
    }

    guard let payload = try? JSONEncoder().encode(CLIWirePayload(arguments: argsToParse)) else {
        fputs("supercapture: failed to encode command\n", stderr)
        exit(1)
    }
    let writeOK = payload.withUnsafeBytes { bytes -> Bool in
        guard let base = bytes.baseAddress else { return false }
        var sent = 0
        while sent < bytes.count {
            let n = write(fd, base.advanced(by: sent), bytes.count - sent)
            if n <= 0 { return false }
            sent += n
        }
        return true
    }
    guard writeOK else {
        fputs("supercapture: failed to send command to SuperCapture Direct\n", stderr)
        exit(1)
    }
    _ = shutdown(fd, SHUT_WR)

    var collected = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while collected.count < 65_536 {
        let count = read(fd, &buffer, buffer.count)
        if count > 0 {
            collected.append(contentsOf: buffer.prefix(count))
        } else {
            break
        }
    }
    guard !collected.isEmpty, let text = String(data: collected, encoding: .utf8) else {
        fputs("supercapture: no response received from SuperCapture Direct\n", stderr)
        exit(1)
    }
    print(text, terminator: "")
    exit(text.hasPrefix("ERROR:") ? 1 : 0)
}
