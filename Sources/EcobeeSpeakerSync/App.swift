import AppKit
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--render-screenshots"), i + 1 < arguments.count {
            renderScreenshots(to: URL(fileURLWithPath: arguments[i + 1]))
        } else {
            EcobeeSpeakerSyncApp.main()
        }
    }
}

struct EcobeeSpeakerSyncApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("Ecobee Speaker Sync", systemImage: "hifispeaker.2") {
            PanelView(model: delegate.model) { delegate.showGuide() }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var guide: NSWindow?
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The installer quits the app with SIGTERM: stop the helpers then too.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminationSignal = source
        if !UserDefaults.standard.bool(forKey: "guideShown") {
            UserDefaults.standard.set(true, forKey: "guideShown")
            showGuide()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.shutDown() }

    func showGuide() {
        if guide == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: GuideView(model: model)))
            window.title = "Setup guide"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            guide = window
        }
        NSApp.activate(ignoringOtherApps: true)
        guide?.makeKeyAndOrderFront(nil)
    }
}

/// Draws the README pictures from sample data in windows that are never shown.
@MainActor
private func renderScreenshots(to folder: URL) {
    _ = NSApplication.shared
    func save(_ name: String, _ view: some View) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let scale = 2
        let size = host.bounds.size
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                           pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("no bitmap") }
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        do { try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name)) }
        catch { fatalError("\(error)") }
    }
    save("panel.png", PanelView(model: AppModel(demoPlaying: true)))
    save("guide.png", GuideView(model: AppModel(demoPlaying: false)))
}
