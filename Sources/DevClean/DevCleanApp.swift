import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // sem ícone no Dock
    }
}

@main
struct DevCleanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = CleanerModel()

    var body: some Scene {
        MenuBarExtra {
            ContentView().environmentObject(model)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.dropAlert == nil ? "externaldrive" : "exclamationmark.triangle")
                Text(model.menuTitle)
            }
        }
        .menuBarExtraStyle(.window)
    }
}
