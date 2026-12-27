import Foundation
import Darwin

/// A camera host and port. Pass the address shown on the camera without a URL,
/// path or credentials. Plain HTTP is opt-in and limited to local IPv4 addresses.
public struct CameraEndpoint: Equatable, Sendable {
    public let host: String
    public let port: Int
    public let useHTTPS: Bool

    public init?(_ address: String, useHTTPS: Bool = true) {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let host: String
        var portText: Substring?
        if input.hasPrefix("[") {
            guard let end = input.firstIndex(of: "]") else { return nil }
            host = String(input[input.index(after: input.startIndex)..<end])
            guard host.contains(":") else { return nil }
            let tail = input[input.index(after: end)...]
            if !tail.isEmpty {
                guard tail.first == ":" else { return nil }
                portText = tail.dropFirst()
            }
        } else if input.filter({ $0 == ":" }).count == 1, let colon = input.firstIndex(of: ":") {
            host = String(input[..<colon])
            portText = input[input.index(after: colon)...]
        } else {
            host = input
        }
        let port: Int
        if let text = portText {
            guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(text), (1...65535).contains(number) else { return nil }
            port = number
        } else {
            port = useHTTPS ? 443 : 8080
        }
        guard Self.validHost(host, useHTTPS: useHTTPS) else { return nil }
        self.host = host
        self.port = port
        self.useHTTPS = useHTTPS
    }

    static func validHost(_ host: String, useHTTPS: Bool) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253, !host.utf8.contains(0) else { return false }
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let bytes = host.split(separator: ".").compactMap { UInt8($0) }
            guard bytes.count == 4 else { return false }
            return useHTTPS || bytes[0] == 10 || bytes[0] == 127
                || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168)
                || (bytes[0] == 169 && bytes[1] == 254)
        }
        guard useHTTPS else { return false }
        if host.contains(":") {
            var ipv6 = in6_addr()
            return inet_pton(AF_INET6, host, &ipv6) == 1
        }
        guard host.contains(where: { $0.isLetter }) else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
