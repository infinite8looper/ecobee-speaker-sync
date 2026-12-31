import EcobeeCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: AppModel
    var openGuide: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play on ecobees").font(.headline)
                    Text(model.status).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Play on ecobees", isOn: $model.isOn).toggleStyle(.switch).labelsHidden()
                    .disabled(!model.isOn && (!model.toolsInstalled || model.chosenCount == 0))
            }
            Divider()
            if model.speakers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No ecobees found yet. AirPlay has to be turned on for each one.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Show me how", action: openGuide)
                        Button("Search again") { model.searchAgain() }
                    }
                }
            }
            ForEach(model.speakers) { SpeakerRow(model: model, speaker: $0) }
            Divider()
            Toggle("Open at login", isOn: Binding { model.opensAtLogin } set: { model.setOpensAtLogin($0) })
            if let error = model.loginError { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Setup guide", action: openGuide)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

struct SpeakerRow: View {
    @ObservedObject var model: AppModel
    let speaker: Speaker

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(speaker.name, isOn: model.isSelected(speaker.id))
                Spacer()
                if let note { Text(note.text).font(.caption).foregroundStyle(note.color).help(note.help) }
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2").foregroundStyle(.secondary)
                Slider(value: model.volume(of: speaker.id), in: 0...100)
                    .accessibilityLabel("Volume of \(speaker.name)")
            }
            .disabled(!model.selected.contains(speaker.id))
        }
    }

    private var note: (text: String, color: Color, help: String)? {
        switch model.snapshot.speakers[speaker.id] {
        case .playing: ("Playing", .green, "")
        case .connecting: ("Connecting…", .secondary, "")
        case .usedByAnotherApp: ("In use elsewhere", .orange, "Untick and tick it to take it back.")
        case .failed(let message): ("Not reachable, retrying", .red, message)
        case nil: nil
        }
    }
}

struct GuideView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Play your Mac’s sound on all your ecobees").font(.title2.bold())
            step(1, done: model.toolsInstalled, "Helper installed",
                 model.toolsInstalled ? "The AirPlay helper is in place."
                    : "A helper is missing. Run install.sh again.")
            step(2, done: !model.speakers.isEmpty, "Turn on AirPlay on each ecobee",
                 model.speakers.isEmpty
                    ? "On an iPhone or iPad, add each ecobee to Apple Home. Open its settings there and turn on “AirPlay Speaker (Beta)”. This Mac must be on the same network. If macOS asks to let Ecobee Speaker Sync find devices on your local network, choose Allow."
                    : "Found: " + model.speakers.map(\.name).joined(separator: ", ") + ".")
            step(3, done: model.chosenCount > 0, "Tick the ecobees to play on",
                 "Click the speaker icon in the menu bar. The Mac’s volume keys change them all, and each ecobee has its own slider.")
            step(4, done: model.snapshot.phase == .playing && model.snapshot.hasSound, "Switch it on and play something",
                 "Any app works. The Mac’s own speakers go silent while it is on. The first time, macOS asks to let the app record system audio: choose Allow. If the ecobees stay silent, check System Settings > Privacy & Security > Screen & System Audio Recording.")
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
    }

    private func step(_ number: Int, done: Bool, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2).foregroundStyle(done ? Color.green : Color.secondary)
                .accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
