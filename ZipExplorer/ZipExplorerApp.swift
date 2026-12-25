import Sparkle
import SwiftUI

@main
struct ZipExplorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = ExplorerModel.shared

    var body: some Scene {
        Window("zipExplorer", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 460)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { appDelegate.updater.checkForUpdates(nil) }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Encrypted Zip…") { model.presentCompressPicker() }
                    .keyboardShortcut("n")
                    .disabled(model.busyMessage != nil)
                Button("Open Archive…") { model.presentOpenPanel() }
                    .keyboardShortcut("o")
                Button("Close Archive") { model.closeArchive() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(model.archiveURL == nil)
            }
            CommandMenu("Archive") {
                Button("Extract Selected…") { model.extractSelected() }
                    .keyboardShortcut("e")
                    .disabled(!model.canExtract || model.selection.isEmpty)
                Button("Extract All…") { model.extractAll() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.canExtract)
                Divider()
                Button("Lock") { model.lock() }
                    .keyboardShortcut("l")
                    .disabled(!model.isEncrypted || model.phase != .ready)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Sparkle: checks https://openstruct.github.io/zipExplorer/appcast.xml for signed updates.
    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    private let services = FinderServices()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
    }

    /// Finder "Open With", drag onto the Dock icon, and Open Recent all land here.
    /// An archive opens in the browser; folders or other files go to "New Encrypted Zip".
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            if urls.count == 1, ContentView.isArchive(urls[0]) {
                ExplorerModel.shared.open(urls[0])
            } else {
                ExplorerModel.shared.compressSources = urls
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { ExplorerModel.shared.removeTempDir() }
    }
}
