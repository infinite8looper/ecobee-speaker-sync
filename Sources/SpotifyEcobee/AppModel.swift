import EcobeeCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let speakerName = "All Ecobees"
    static let defaultVolume = 30.0

    @Published var speakers: [Speaker] = []
    @Published var snapshot = Engine.Snapshot()
    @Published var selected: Set<String> { didSet { save(); apply() } }
    @Published var volumes: [String: Double] { didSet { save(); apply() } }
    @Published var opensAtLogin = false
    @Published var loginError: String?

    let librespot: URL?
    let sender: URL?
    private let isDemo: Bool
    private var engine: Engine?
    private var browser: SpeakerBrowser?

    init() {
        isDemo = false
        selected = Set(UserDefaults.standard.stringArray(forKey: "selected") ?? [])
        volumes = UserDefaults.standard.dictionary(forKey: "volumes") as? [String: Double] ?? [:]
        librespot = Self.executable(["/opt/homebrew/bin/librespot", "/usr/local/bin/librespot"])
        sender = Self.executable([Bundle.main.bundlePath + "/Contents/Helpers/cliairplay"])
        opensAtLogin = SMAppService.mainApp.status == .enabled
        browser = SpeakerBrowser { [weak self] found in
            MainActor.assumeIsolated {
                self?.speakers = found
                self?.apply()
            }
        }
        browser?.start()
        if let librespot, let sender {
            Self.endOrphans(librespot: librespot, sender: sender)
            engine = Engine(source: .librespot(at: librespot, name: Self.speakerName), senderTool: sender) { [weak self] s in
                Task { @MainActor in self?.snapshot = s }
            }
            engine?.start()
            apply()
        }
    }

    /// Sample data for the README pictures. Finds, plays and saves nothing.
    init(demoPlaying: Bool, tools: Bool = true) {
        isDemo = true
        let tool = URL(fileURLWithPath: "/usr/bin/true")
        librespot = tools ? tool : nil
        sender = tools ? tool : nil
        selected = ["1", "2", "3"]
        volumes = ["1": 35, "2": 25, "3": 45]
        speakers = ["Bedroom", "Hallway", "Living Room"].enumerated().map {
            Speaker(id: String($0.offset + 1), name: $0.element, address: "", port: 7000, txt: [:])
        }
        snapshot.sourceRunning = true
        snapshot.phase = demoPlaying ? .playing : .waiting
        if demoPlaying { snapshot.speakers = ["1": .playing, "2": .playing, "3": .playing] }
    }

    var toolsInstalled: Bool { librespot != nil && sender != nil }

    var chosenCount: Int { speakers.filter { selected.contains($0.id) }.count }

    var status: String {
        if !toolsInstalled { return "A helper is missing. Run install.sh again." }
        if speakers.isEmpty { return "Looking for ecobees…" }
        if chosenCount == 0 { return "Tick the ecobees to play on" }
        switch snapshot.phase {
        case .stopped: return "Starting…"
        case .waiting: return snapshot.sourceRunning ? "Ready. Pick “\(Self.speakerName)” in Spotify." : "Starting the Spotify speaker…"
        case .connecting: return "Connecting…"
        case .playing: return "Playing"
        }
    }

    func volume(of id: String) -> Binding<Double> {
        Binding { self.volumes[id] ?? Self.defaultVolume } set: { self.volumes[id] = $0 }
    }

    func isSelected(_ id: String) -> Binding<Bool> {
        Binding { self.selected.contains(id) } set: { on in
            if on { self.selected.insert(id) } else { self.selected.remove(id) }
        }
    }

    func searchAgain() { browser?.restart() }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func shutDown() { engine?.stop() }

    private func apply() {
        engine?.setSpeakers(speakers.filter { selected.contains($0.id) }
            .map { ($0, Int((volumes[$0.id] ?? Self.defaultVolume).rounded())) })
    }

    private func save() {
        guard !isDemo else { return }
        UserDefaults.standard.set(Array(selected), forKey: "selected")
        UserDefaults.standard.set(volumes, forKey: "volumes")
    }

    private static func executable(_ paths: [String]) -> URL? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Ends this app's helpers that outlived a crash: only ones whose parent is gone (now launchd).
    private static func endOrphans(librespot: URL, sender: URL) {
        for pattern in ["librespot --name \(speakerName) --backend pipe", "\(sender.path) --ptp-daemon"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            p.arguments = ["-P", "1", "-f", pattern]
            try? p.run()
            p.waitUntilExit()
        }
    }
}
