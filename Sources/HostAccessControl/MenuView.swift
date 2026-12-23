import HACCore
import SwiftUI

struct MenuView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var helper: HelperInstaller
    @Environment(\.openWindow) private var openWindow
    @State private var portText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = model.status {
                header(status)
                Divider()
                networkSection(status)
                Divider()
                openSection(status)
                Divider()
                modePicker(status)
                if !model.exposedListeners.isEmpty {
                    Divider()
                    listenerSection
                }
            } else {
                disconnected
            }
            if let error = model.actionError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("設定…") {
                    openWindow(id: "settings")
                    NSApp.activate()
                }
                Spacer()
                Button("終了") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func header(_ s: Status) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: model.iconName).font(.title2).foregroundStyle(s.posture.isOpen ? .orange : .green)
                Text(Describe.posture(s.posture, now: model.now)).font(.headline)
            }
            if case .pendingOpen = s.posture {
                Button("今回は開放しない", role: .destructive) { model.perform(.cancelPendingOpen) }
            }
            if let error = s.pf.lastError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if s.dryRun { Text("動作確認モード（実際には遮断していません）").font(.caption).foregroundStyle(.secondary) }
            HelperVersionNotice()
        }
    }

    private func networkSection(_ s: Status) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let net = s.snapshot
            LabeledContent("ネットワーク", value: net.ssid ?? (net.isWiFi ? "SSID 不明" : (net.primaryInterface ?? "なし")))
            LabeledContent("ゲートウェイ", value: net.gatewayMAC ?? "-").font(.caption)
            if net.isWiFi && net.ssid == nil {
                Text("SSID を読むには設定の「権限」で位置情報を許可してください。").font(.caption).foregroundStyle(.secondary)
            }
            let trusted = Policy.matchTrusted(s.config.trustedNetworks, snapshot: net)
            if case .none = trusted, net.primaryInterface != nil {
                Menu("このネットワークを信頼") {
                    ForEach(TrustMatch.allCases, id: \.self) { match in
                        Button(Describe.match(match)) { model.perform(.trustCurrent(name: "", match: match)) }
                    }
                }
            }
        }
    }

    private func openSection(_ s: Status) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("一時開放").font(.subheadline.bold())
            HStack {
                ForEach([5, 15, 60], id: \.self) { m in
                    Button(m < 60 ? "\(m)分" : "1時間") { model.openTemporarily(minutes: m) }
                }
                if !s.grants.isEmpty {
                    Spacer()
                    Button("閉じる") { model.perform(.revokeGrants) }
                }
            }
            HStack {
                TextField("ポート（例: 5173,3000-3010）", text: $portText).textFieldStyle(.roundedBorder)
                Button("15分") {
                    if let ports = PortRange.parseList(portText) { model.openTemporarily(minutes: 15, ports: ports) }
                }
                .disabled(PortRange.parseList(portText) == nil)
            }
            ForEach(s.grants) { grant in
                Text(Describe.grant(grant, now: model.now)).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func modePicker(_ s: Status) -> some View {
        Picker("モード", selection: Binding(get: { s.config.mode }, set: { mode in model.updateConfig { $0.mode = mode } })) {
            ForEach(ProtectionMode.allCases, id: \.self) { Text(Describe.mode($0)).tag($0) }
        }
    }

    private var listenerSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("外から届く待ち受け").font(.subheadline.bold())
            ForEach(model.exposedListeners.prefix(8), id: \.self) { l in
                HStack {
                    Text(l.command).foregroundStyle(l.looksLikeDevServer ? .orange : .primary)
                    Spacer()
                    Text(verbatim: "\(l.address):\(l.port)").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }

    private var disconnected: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("デーモンに接続できません", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            Text(model.connectionError ?? "").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !helper.isInstalled {
                Button("ヘルパーをインストール…") { helper.install() }.disabled(helper.running)
            }
            if let message = helper.lastMessage { Text(message).font(.caption) }
        }
    }
}

/// デーモンとアプリのバージョンが違うときの警告。デーモンが古ければ、その場で入れ直せる。
struct HelperVersionNotice: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var helper: HelperInstaller

    var body: some View {
        if let check = model.helperVersion, let message = check.message() {
            VStack(alignment: .leading, spacing: 4) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                switch check {
                case .helperOlder, .unknown:
                    Button("ヘルパーを更新…") { helper.install() }.disabled(helper.running)
                case .helperNewer, .same:
                    EmptyView()
                }
                if let result = helper.lastMessage { Text(result).font(.caption) }
            }
        }
    }
}
