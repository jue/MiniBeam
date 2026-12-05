import Darwin
import Foundation

public enum LocalPortCheckResult: Sendable, Equatable {
    case available
    case inUse(detail: String?)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// Checks local TCP port availability before creating or resuming a forwarding session,
/// and resolves the Mac's primary LAN IPv4 address for mobile/real-device debugging.
public enum PortAvailabilityChecker {
    /// Verifies that `port` is not already listening on loopback (IPv4 `127.0.0.1` or IPv6 `::1`)
    /// and can be bound on `bindAddress` (`"127.0.0.1"` or `"0.0.0.0"`).
    public static func checkLocalTCPPort(
        _ port: Int,
        bindAddress: String = "127.0.0.1"
    ) -> LocalPortCheckResult {
        guard (1...65535).contains(port) else {
            return .inUse(detail: "端口号超出有效范围")
        }

        // 1. Fast loopback listener probe: catches wildcard (*:port), 127.0.0.1:port, and [::1]:port
        //    listeners (e.g. local Vite / Node / Docker) that would intercept `localhost:<port>`.
        if isLoopbackIPv4Listening(port: UInt16(port)) {
            return .inUse(detail: "127.0.0.1:\(port) 已有服务正在监听")
        }
        if isLoopbackIPv6Listening(port: UInt16(port)) {
            return .inUse(detail: "[::1]:\(port) 已有服务正在监听")
        }

        // 2. Direct IPv4 bind probe on the requested bind address (127.0.0.1 or 0.0.0.0).
        let normalizedBind = bindAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetIPv4 = (normalizedBind == "0.0.0.0") ? "0.0.0.0" : "127.0.0.1"
        if let bindError = probeIPv4BindError(address: targetIPv4, port: UInt16(port)) {
            return .inUse(detail: bindError)
        }

        return .available
    }

    /// Picks the primary non-loopback LAN IPv4 address (preferring `en0` / `en1` private ranges)
    /// so users enabling `0.0.0.0` LAN access can copy a ready-to-use URL for phone testing.
    public static func primaryLANIPv4Address() -> String? {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return nil
        }
        defer { freeifaddrs(ifaddrPointer) }

        struct Candidate {
            let name: String
            let ip: String
            let priority: Int
        }

        var candidates: [Candidate] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let current = cursor {
            let interface = current.pointee
            cursor = interface.ifa_next

            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoopback, let addr = interface.ifa_addr else { continue }
            guard addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: interface.ifa_name)
            // Skip virtual/tunnel interfaces when looking for Wi-Fi / Ethernet LAN IP
            if name.hasPrefix("utun") || name.hasPrefix("llw") || name.hasPrefix("awdl") || name.hasPrefix("bridge") {
                continue
            }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }

            let ip = String(
                decoding: hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
            guard !ip.isEmpty, !ip.hasPrefix("127."), !ip.hasPrefix("169.254.") else { continue }

            let priority: Int
            if name == "en0" {
                priority = 0
            } else if name == "en1" {
                priority = 1
            } else if name.hasPrefix("en") {
                priority = 2
            } else {
                priority = 3
            }
            candidates.append(Candidate(name: name, ip: ip, priority: priority))
        }

        return candidates.sorted { $0.priority < $1.priority }.first?.ip
    }

    // MARK: - Low-Level Socket Probes

    private static func isLoopbackIPv4Listening(port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        setNonBlocking(fd: fd)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = "127.0.0.1".withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let connectResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if connectResult == 0 {
            return true
        }
        guard errno == EINPROGRESS else {
            return false
        }
        return waitForConnectCompletion(fd: fd, timeoutMs: 40)
    }

    private static func isLoopbackIPv6Listening(port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        setNonBlocking(fd: fd)

        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = port.bigEndian
        _ = "::1".withCString { inet_pton(AF_INET6, $0, &addr.sin6_addr) }

        let connectResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }

        if connectResult == 0 {
            return true
        }
        guard errno == EINPROGRESS else {
            return false
        }
        return waitForConnectCompletion(fd: fd, timeoutMs: 40)
    }

    private static func probeIPv4BindError(address: String, port: UInt16) -> String? {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var reuseAddr: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuseAddr, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = address.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bindResult != 0 else { return nil }
        let code = errno
        if code == EACCES {
            return "无权限绑定特权端口 \(port)"
        }
        if code == EADDRINUSE {
            return "\(address):\(port) 地址已被占用"
        }
        return String(cString: strerror(code))
    }

    private static func setNonBlocking(fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    private static func waitForConnectCompletion(fd: Int32, timeoutMs: Int32) -> Bool {
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = Darwin.poll(&pfd, 1, timeoutMs)
        guard ready > 0 else { return false }

        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 else {
            return false
        }
        return soError == 0
    }
}
