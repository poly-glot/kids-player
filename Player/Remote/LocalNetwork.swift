import Foundation
import Network
import os

nonisolated enum LocalNetwork {
    #if targetEnvironment(simulator)
    private static let isSimulator = true
    #else
    private static let isSimulator = false
    #endif

    static func hosts() -> [String]? {
        wifiAddress().map { hosts(around: $0, includingSelf: isSimulator) }
    }

    static func hosts(around address: String, includingSelf: Bool) -> [String] {
        guard let octets = IPv4Address(address)?.rawValue else { return [] }

        let ownOctet = octets[octets.startIndex + 3]
        let network = octets.prefix(3).map(String.init).joined(separator: ".")

        return (UInt8(1)...254)
            .filter { includingSelf || $0 != ownOctet }
            .map { "\(network).\($0)" }
    }

    private static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else {
            Log.remote.error("Listing network interfaces failed: errno \(errno, privacy: .public)")
            return nil
        }
        defer { freeifaddrs(first) }

        return sequence(first: first, next: { $0?.pointee.ifa_next })
            .lazy
            .compactMap { $0?.pointee }
            .filter(isActiveWiFi)
            .compactMap(ipv4Address)
            .first(where: isUsable)
    }

    private static func isActiveWiFi(_ interface: ifaddrs) -> Bool {
        let name = String(cString: interface.ifa_name)
        let isRunning = interface.ifa_flags & UInt32(IFF_RUNNING) != 0

        return isRunning && (isSimulator ? name.hasPrefix("en") : name == "en0")
    }

    private static func ipv4Address(_ interface: ifaddrs) -> String? {
        guard let address = interface.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { return nil }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(
            address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
        )
        guard result == 0 else {
            Log.remote.error("Reading the interface address failed: \(result, privacy: .public)")
            return nil
        }

        return host.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
    }

    private static func isUsable(_ address: String) -> Bool {
        guard let parsed = IPv4Address(address), !parsed.isLinkLocal else { return false }

        return !isSimulator || isPrivate(parsed)
    }

    private static func isPrivate(_ address: IPv4Address) -> Bool {
        let octets = Array(address.rawValue)

        switch octets[0] {
        case 10: return true
        case 172: return (16...31).contains(octets[1])
        case 192: return octets[1] == 168
        default: return false
        }
    }
}
