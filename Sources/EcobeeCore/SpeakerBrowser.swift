import Foundation

/// Finds AirPlay receivers with Bonjour. Use on the main thread.
public final class SpeakerBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var found: [String: Speaker] = [:]
    private let accept: ([String: String]) -> Bool
    private let onChange: ([Speaker]) -> Void

    public init(accept: @escaping ([String: String]) -> Bool = Speaker.isEcobee(txt:),
                onChange: @escaping ([Speaker]) -> Void) {
        self.accept = accept
        self.onChange = onChange
        super.init()
        browser.delegate = self
    }

    public func start() { browser.searchForServices(ofType: "_airplay._tcp.", inDomain: "local.") }

    public func restart() {
        browser.stop()
        services.removeAll()
        found.removeAll()
        onChange([])
        start()
    }

    public func netServiceBrowser(_ b: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 10)
    }

    public func netServiceBrowser(_ b: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        if found.removeValue(forKey: service.name) != nil { publish() }
    }

    public func netServiceDidResolveAddress(_ service: NetService) {
        let txt = Self.decode(service.txtRecordData())
        guard accept(txt), let address = service.addresses?.lazy.compactMap(Self.ipv4).first else { return }
        found[service.name] = Speaker(id: txt["deviceid"] ?? service.name, name: service.name,
                                      address: address, port: service.port, txt: txt)
        publish()
    }

    private func publish() {
        onChange(found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }

    static func decode(_ data: Data?) -> [String: String] {
        guard let data else { return [:] }
        return NetService.dictionary(fromTXTRecord: data).mapValues { String(decoding: $0, as: UTF8.self) }
    }

    static func ipv4(_ data: Data) -> String? {
        data.withUnsafeBytes { raw -> String? in
            guard raw.count >= MemoryLayout<sockaddr_in>.size,
                  raw.loadUnaligned(as: sockaddr.self).sa_family == sa_family_t(AF_INET) else { return nil }
            var address = raw.loadUnaligned(as: sockaddr_in.self).sin_addr
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address, &text, socklen_t(text.count)) != nil else { return nil }
            return String(cString: text)
        }
    }
}
