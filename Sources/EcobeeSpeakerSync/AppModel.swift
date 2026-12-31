import EcobeeCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    /// With a Mac volume to scale it, a slider starts at full; without one, low.
    var defaultVolume: Double { macLevel.volume == nil ? 30 : 100 }

    @Published var speakers: [Speaker] = []
    @Published var snapshot = Engine.Snapshot()
    @Published var selected: Set<String> { didSet { save(); apply() } }
    @Published var volumes: [String: Double] { didSet { save(); apply() } }
    /// Off at every launch, so that the Mac is never muted unexpectedly.
    @Published var isOn = false { didSet { if isOn { engine?.start() } else { engine?.stop() } } }
    @Published var macLevel = MacVolume.Level(volume: nil, muted: false)
    @Published var opensAtLogin = false
    @Published var loginError: String?

    let sender: URL?
    private let isDemo: Bool
    private var engine: Engine?
    private var browser: SpeakerBrowser?
    private var macVolume: MacVolume?

    init() {
        isDemo = false
        selected = Set(UserDefaults.standard.stringArray(forKey: "selected") ?? [])
        volumes = UserDefaults.standard.dictionary(forKey: "volumes") as? [String: Double] ?? [:]
        sender = Self.executable(Bundle.main.bundlePath + "/Contents/Helpers/cliairplay")
        opensAtLogin = SMAppService.mainApp.status == .enabled
        browser = SpeakerBrowser { [weak self] found in
            MainActor.assumeIsolated {
                self?.speakers = found
                self?.apply()
            }
        }
        browser?.start()
        macVolume = MacVolume { [weak self] level in
            MainActor.assumeIsolated {
                self?.macLevel = level
                self?.apply()
            }
        }
        if let level = macVolume?.level { macLevel = level }
        if let sender {
            Self.endOrphans(sender: sender)
            engine = Engine(source: SystemAudioSource(), senderTool: sender) { [weak self] s in
                Task { @MainActor in self?.snapshot = s }
            }
            apply()
        }
    }

    /// Sample data for the README pictures. Finds, plays and saves nothing.
    init(demoPlaying: Bool) {
        isDemo = true
        sender = URL(fileURLWithPath: "/usr/bin/true")
        selected = ["1", "2", "3"]
        volumes = ["1": 35, "2": 25, "3": 45]
        speakers = ["Bedroom", "Hallway", "Living Room"].enumerated().map {
            Speaker(id: String($0.offset + 1), name: $0.element, address: "", port: 7000, txt: [:])
        }
        isOn = demoPlaying
        snapshot.phase = demoPlaying ? .playing : .stopped
        snapshot.hasSound = demoPlaying
        if demoPlaying { snapshot.speakers = ["1": .playing, "2": .playing, "3": .playing] }
    }

    var toolsInstalled: Bool { sender != nil }

    var chosenCount: Int { speakers.filter { selected.contains($0.id) }.count }

    var status: String {
        if !toolsInstalled { return "A helper is missing. Run install.sh again." }
        if speakers.isEmpty { return "Looking for ecobees…" }
        if chosenCount == 0 { return "Tick the ecobees to play on" }
        if let error = snapshot.sourceError { return error }
        switch snapshot.phase {
        case .stopped: return "Off. Sound plays on the Mac."
        case .noSpeakers: return "Tick the ecobees to play on"
        case .connecting: return "Connecting…"
        case .resting: return "Waiting for sound"
        case .playing where macLevel.muted: return "The Mac is muted, so the ecobees are too"
        case .playing: return snapshot.hasSound ? "Playing the Mac’s sound" : "Connected. Play something on this Mac."
        }
    }

    func volume(of id: String) -> Binding<Double> {
        Binding { self.volumes[id] ?? self.defaultVolume } set: { self.volumes[id] = $0 }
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
            .map { ($0, macLevel.applied(to: volumes[$0.id] ?? defaultVolume)) })
    }

    private func save() {
        guard !isDemo else { return }
        UserDefaults.standard.set(Array(selected), forKey: "selected")
        UserDefaults.standard.set(volumes, forKey: "volumes")
    }

    private static func executable(_ path: String) -> URL? {
        FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    /// Ends clock helpers that outlived a crash: only ones whose parent is gone (now launchd).
    private static func endOrphans(sender: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-P", "1", "-f", "\(sender.path) --ptp-daemon"]
        try? p.run()
        p.waitUntilExit()
    }
}
