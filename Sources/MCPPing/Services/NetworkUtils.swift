import Foundation
import Darwin

public enum NetworkUtils {
    /// Returns the primary routable IPv4 address for remote hosts on the network (e.g. en0 Wi-Fi / Ethernet,
    /// or VPN/Tailscale interface), falling back to 127.0.0.1 only when completely offline.
    public static func primaryHostAddress() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return "127.0.0.1"
        }
        defer { freeifaddrs(ifaddr) }

        var preferredEn0: String?
        var otherLAN: String?
        var vpnOrTunnel: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            guard isUp, isRunning, !isLoopback, let addr = current.pointee.ifa_addr else {
                continue
            }

            guard addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: current.pointee.ifa_name)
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
            let ip = String(cString: hostname)
            if ip.hasPrefix("169.254.") || ip == "127.0.0.1" {
                continue
            }

            if name == "en0" || name == "en1" {
                if preferredEn0 == nil { preferredEn0 = ip }
            } else if name.hasPrefix("en") || name.hasPrefix("bridge") {
                if otherLAN == nil { otherLAN = ip }
            } else if name.hasPrefix("utun") || name.hasPrefix("tailscale") {
                if vpnOrTunnel == nil { vpnOrTunnel = ip }
            }
        }

        return preferredEn0 ?? otherLAN ?? vpnOrTunnel ?? "127.0.0.1"
    }
}
