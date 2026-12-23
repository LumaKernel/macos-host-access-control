import HACCore
import SwiftUI

@main
struct HostAccessControlApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
                .environmentObject(model.wifi)
                .environmentObject(model.helper)
        } label: {
            MenuBarLabel(iconName: model.iconName)
        }
        .menuBarExtraStyle(.window)

        Window("ホストアクセス制御", id: "settings") {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.wifi)
                .environmentObject(model.helper)
                .frame(minWidth: 640, minHeight: 460)
        }
        .windowResizability(.contentMinSize)

        // スクリーンショット用: メニューの中身を普通のウィンドウに出す（--demo --menu-window）。
        Window("メニュー", id: "menu-window") {
            MenuView()
                .environmentObject(model)
                .environmentObject(model.wifi)
                .environmentObject(model.helper)
        }
        .windowResizability(.contentSize)
    }
}

/// メニューバーのアイコン。起動直後に描画されるので、起動引数で指定されたウィンドウをここで開く。
/// --settings: 設定ウィンドウ / --menu-window: メニューの中身をウィンドウで（デモのスクリーンショット用）
/// 起動済みのときは `hac gui` が分散通知（AppIdentity.openSettingsNotification）で設定ウィンドウを開かせる。
private struct MenuBarLabel: View {
    let iconName: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: iconName)
            .task {
                let args = CommandLine.arguments
                if args.contains(AppIdentity.settingsArgument) { openWindow(id: "settings") }
                if args.contains("--menu-window") { openWindow(id: "menu-window") }
                if args.contains(AppIdentity.settingsArgument) || args.contains("--menu-window") { NSApp.activate() }
            }
            .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name(AppIdentity.openSettingsNotification))) { _ in
                openWindow(id: "settings")
                NSApp.activate()
            }
    }
}
