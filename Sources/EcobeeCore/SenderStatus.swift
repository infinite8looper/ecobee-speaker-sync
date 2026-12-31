import Foundation

/// The lines of cliairplay's output that the engine acts on.
enum SenderStatus: Equatable {
    case connected
    case clock(mode: String, state: String)
    case started(requestedMs: Int, actualMs: Int)
    case flushed
    case receiverClosed
    case error(String)

    init?(line: String) {
        if let r = line.range(of: "[STATUS] ") {
            let body = line[r.upperBound...]
            let words = body.split(separator: " ")
            var fields: [String: String] = [:]
            for w in words.dropFirst() {
                let kv = w.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { fields[String(kv[0])] = String(kv[1]) }
            }
            switch words.first {
            case "connected": self = .connected
            case "flushed": self = .flushed
            case "receiver_closed": self = .receiverClosed
            case "error": self = .error(String(body.dropFirst("error ".count)))
            case "clock_ready":
                guard let m = fields["mode"], let s = fields["state"] else { return nil }
                self = .clock(mode: m, state: s)
            case "started":
                guard let r = fields["requested_unix_ms"].flatMap({ Int($0) }),
                      let a = fields["at_unix_ms"].flatMap({ Int($0) }) else { return nil }
                self = .started(requestedMs: r, actualMs: a)
            default: return nil
            }
        } else if let r = line.range(of: "[ERROR]") {
            self = .error(line[r.upperBound...].trimmingCharacters(in: .whitespaces))
        } else {
            return nil
        }
    }
}
