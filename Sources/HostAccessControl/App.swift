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
    }
}

/// メニューバーのアイコン。起動引数 --settings があれば設定ウィンドウを開く（ラベルは起動直後に描画されるため、ここで行う）。
private struct MenuBarLabel: View {
    let iconName: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: iconName)
            .task {
                guard CommandLine.arguments.contains("--settings") else { return }
                openWindow(id: "settings")
                NSApp.activate()
            }
    }
}
