import Foundation

/// An AirPlay receiver found on the local network.
public struct Speaker: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let port: Int
    public let txt: [String: String]
    /// Sender options used instead of the ones derived from `txt`.
    public let overrideArguments: [String]?

    public init(id: String, name: String, address: String, port: Int,
                txt: [String: String], overrideArguments: [String]? = nil) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.txt = txt
        self.overrideArguments = overrideArguments
    }

    public var isEcobee: Bool { Self.isEcobee(txt: txt) }

    public static func isEcobee(txt: [String: String]) -> Bool {
        (txt["manufacturer"] ?? "").lowercased().contains("ecobee")
    }

    /// AirPlay feature bit 41 (SupportsPTP). `features` is "low,high" in hex.
    public var usesSharedClock: Bool {
        let words = (txt["features"] ?? "").split(separator: ",").map {
            UInt32($0.trimmingCharacters(in: .whitespaces).dropFirst(2), radix: 16) ?? 0
        }
        return words.count == 2 && words[1] & (1 << 9) != 0
    }

    var senderArguments: [String] {
        if let overrideArguments { return overrideArguments }
        // The sender splits this list on spaces, so values must not contain any.
        let list = txt.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.replacingOccurrences(of: " ", with: "_"))" }
            .joined(separator: " ")
        return ["--protocol", "auto", "--txt", list, "--ptp-shared"]
    }
}
