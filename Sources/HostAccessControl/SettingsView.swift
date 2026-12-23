import HACCore
import SwiftUI

struct SettingsView: View {
    @State private var tab = Demo.initialTab

    var body: some View {
        TabView(selection: $tab) {
            GeneralTab().tabItem { Label("一般", systemImage: "shield") }.tag(0)
            NetworksTab().tabItem { Label("信頼ネットワーク", systemImage: "wifi") }.tag(1)
            RulesTab().tabItem { Label("ルール", systemImage: "list.bullet.rectangle") }.tag(2)
            ListenersTab().tabItem { Label("待ち受け", systemImage: "antenna.radiowaves.left.and.right") }.tag(3)
            LogTab().tabItem { Label("履歴", systemImage: "clock") }.tag(4)
            SetupTab().tabItem { Label("権限・ヘルパー", systemImage: "gearshape") }.tag(5)
        }
        .padding()
    }
}

/// デーモン未接続時の共通表示。
private struct RequireStatus<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @ViewBuilder var content: (Status) -> Content

    var body: some View {
        if let status = model.status {
            content(status)
        } else {
            ContentUnavailableView("デーモンに接続できません", systemImage: "exclamationmark.shield", description: Text(model.connectionError ?? "「権限・ヘルパー」からインストールしてください。"))
        }
    }
}

private struct ErrorLine: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let error = model.actionError {
            Text(error).foregroundStyle(.red).font(.caption)
        }
    }
}

// MARK: - 一般

private struct GeneralTab: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(NotificationPrefs.stateChange) private var notifyState = true
    @AppStorage(NotificationPrefs.exposedListener) private var notifyExposed = true

    var body: some View {
        RequireStatus { s in
            Form {
                Section("状態") {
                    LabeledContent("現在", value: Describe.posture(s.posture, now: model.now))
                    LabeledContent("遮断機能", value: "\(s.pf.enabled ? "動作中" : "停止中") / ルール \(s.pf.anchorLoaded ? "反映済み" : "未反映") / 遮断した通信 \(s.pf.blockedPackets) 件")
                    if let error = s.pf.lastError { Text(error).foregroundStyle(.red) }
                }
                Section("モード") {
                    Picker("モード", selection: binding(s, \.mode)) {
                        ForEach(ProtectionMode.allCases, id: \.self) { Text(Describe.mode($0)).tag($0) }
                    }
                    .pickerStyle(.radioGroup)
                    Text(Describe.modeDetail(s.config.mode)).font(.caption).foregroundStyle(.secondary)
                    if s.config.mode == .delayedTrust {
                        Stepper("猶予: \(s.config.delaySeconds) 秒", value: binding(s, \.delaySeconds), in: 5...600, step: 5)
                    }
                }
                Section("通知") {
                    Toggle("遮断・開放が切り替わったら通知", isOn: $notifyState)
                    Toggle("開放中に開発サーバーが外へ公開されたら通知", isOn: $notifyExposed)
                    Text("遅延モードの開放予告は常に通知します（通知からキャンセルできます）。").font(.caption).foregroundStyle(.secondary)
                }
                ErrorLine()
            }
            .formStyle(.grouped)
        }
    }

    private func binding<T>(_ s: Status, _ keyPath: WritableKeyPath<Config, T>) -> Binding<T> {
        Binding(get: { s.config[keyPath: keyPath] }, set: { value in model.updateConfig { $0[keyPath: keyPath] = value } })
    }
}

// MARK: - 信頼ネットワーク

private struct NetworksTab: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var wifi: WiFiService

    var body: some View {
        RequireStatus { s in
            HSplitView {
                trustedList(s).frame(minWidth: 300)
                visibleList(s).frame(minWidth: 240)
            }
        }
        .onAppear { wifi.scan() }
    }

    private func trustedList(_ s: Status) -> some View {
        VStack(alignment: .leading) {
            Text("信頼済み").font(.headline)
            List {
                ForEach(s.config.trustedNetworks) { net in
                    TrustedRow(network: net, isCurrent: isCurrent(net, s))
                }
            }
            HStack {
                Menu("今のネットワークを追加") {
                    ForEach(TrustMatch.allCases, id: \.self) { match in
                        Button(Describe.match(match)) { model.perform(.trustCurrent(name: "", match: match)) }
                    }
                }
                .fixedSize()
                Spacer()
            }
            ErrorLine()
        }
        .padding(.trailing, 8)
    }

    private func visibleList(_ s: Status) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Wi-Fi 一覧").font(.headline)
                Spacer()
                Button(wifi.scanning ? "スキャン中…" : "再スキャン") { wifi.scan() }.disabled(wifi.scanning)
            }
            if !wifi.isAuthorized {
                Text("位置情報が未許可のため、周囲のネットワーク名は表示されません（登録済みネットワークのみ）。").font(.caption).foregroundStyle(.secondary)
            }
            if let error = wifi.scanError { Text(error).font(.caption).foregroundStyle(.red) }
            List(wifi.networks) { net in
                HStack {
                    VStack(alignment: .leading) {
                        Text(net.ssid)
                        Text([net.isPreferred ? "登録済み" : nil, net.rssi.map { "電波の強さ \($0)" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if s.config.trustedNetworks.contains(where: { $0.ssid == net.ssid }) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Button("信頼") { trust(ssid: net.ssid, s) }
                    }
                }
            }
            Text("一覧から追加すると「SSID + ゲートウェイ MAC」で登録し、初めて接続したときのゲートウェイ MAC を記録します。").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.leading, 8)
    }

    private func isCurrent(_ net: TrustedNetwork, _ s: Status) -> Bool {
        if case .matched(let m, _) = Policy.matchTrusted([net], snapshot: s.snapshot) { return m.id == net.id }
        return false
    }

    private func trust(ssid: String, _ s: Status) {
        let connected = s.snapshot.ssid == ssid
        let mac = connected ? s.snapshot.gatewayMAC : nil
        model.updateConfig {
            $0.trustedNetworks.append(TrustedNetwork(
                name: ssid,
                ssid: ssid,
                gatewayMACs: [mac].compactMap { $0 },
                match: .ssidAndGateway,
                learnGatewayOnFirstUse: mac == nil
            ))
        }
    }
}

private struct TrustedRow: View {
    @EnvironmentObject private var model: AppModel
    let network: TrustedNetwork
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(network.name).bold()
                if isCurrent { Text("接続中").font(.caption).padding(.horizontal, 4).background(.green.opacity(0.2), in: .capsule) }
                Spacer()
                Button(role: .destructive) {
                    model.updateConfig { $0.trustedNetworks.removeAll { $0.id == network.id } }
                } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
            }
            Picker("照合", selection: Binding(get: { network.match }, set: { m in edit { $0.match = m } })) {
                ForEach(TrustMatch.allCases, id: \.self) { Text(Describe.match($0)).tag($0) }
            }
            .font(.caption)
            Text("SSID: \(network.ssid ?? "-")").font(.caption)
            Text("ゲートウェイ: \(network.gatewayMACs.isEmpty ? (network.learnGatewayOnFirstUse ? "次の接続時に記録" : "なし") : network.gatewayMACs.joined(separator: ", "))")
                .font(.caption).foregroundStyle(.secondary)
            if !network.gatewayMACs.isEmpty {
                Button("ゲートウェイを記録し直す") { edit { $0.gatewayMACs = []; $0.learnGatewayOnFirstUse = true } }
                    .font(.caption).buttonStyle(.link)
            }
        }
        .padding(.vertical, 2)
    }

    private func edit(_ change: @escaping (inout TrustedNetwork) -> Void) {
        model.updateConfig { config in
            guard let i = config.trustedNetworks.firstIndex(where: { $0.id == network.id }) else { return }
            change(&config.trustedNetworks[i])
        }
    }
}

// MARK: - ルール

private struct RulesTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var proto: IPProto = .tcp
    @State private var ports = ""
    @State private var source = ""
    @State private var note = ""
    @State private var exemptText = ""

    var body: some View {
        RequireStatus { s in
            Form {
                Section("遮断中でも常に許可") {
                    ForEach(s.config.alwaysAllow) { rule in
                        HStack {
                            Text("\(rule.proto.rawValue.uppercased()) \(rule.ports.description)").monospaced()
                            Text(rule.source.map { "送信元 \($0)" } ?? "送信元を問わない").foregroundStyle(.secondary)
                            Text(rule.note).foregroundStyle(.secondary)
                            Spacer()
                            Button(role: .destructive) {
                                model.updateConfig { $0.alwaysAllow.removeAll { $0.id == rule.id } }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        Picker("プロトコル", selection: $proto) { ForEach(IPProto.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }.frame(width: 80)
                        TextField("ポート", text: $ports, prompt: Text("ポート")).frame(width: 90)
                        TextField("送信元アドレス", text: $source, prompt: Text("送信元（例: 192.168.1.0/24、空なら全て）"))
                        TextField("メモ", text: $note, prompt: Text("メモ")).frame(width: 140)
                        Button("追加") { addRule() }.disabled(PortRange.parse(ports) == nil || !(source.isEmpty || Validation.isCIDR(source)))
                    }
                    .labelsHidden()
                }
                Section("常に通すインターフェース") {
                    TextField("接頭辞（カンマ区切り）", text: $exemptText, prompt: Text("utun"))
                        .onAppear { exemptText = s.config.exemptInterfacePrefixes.joined(separator: ",") }
                        .onSubmit {
                            let list = exemptText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                            model.updateConfig { $0.exemptInterfacePrefixes = list }
                        }
                    Text("utun で始まるものは Tailscale などの VPN です。Return で反映します。現在の対象: \(s.snapshot.interfaces.filter { i in s.config.exemptInterfacePrefixes.contains { i.hasPrefix($0) } }.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("追加の遮断") {
                    Toggle("UDP の着信も遮断（DHCP は常に許可）", isOn: binding(s, \.blockUDP))
                    Toggle("UDP 遮断中も AirDrop / AirPlay の機器検出（ポート 5353）を許可", isOn: binding(s, \.allowMDNS)).disabled(!s.config.blockUDP)
                    Toggle("ping に応答しない", isOn: binding(s, \.blockPing))
                }
                Section("適用中の遮断ルール") {
                    ScrollView { Text(s.rules ?? "(なし)").monospaced().font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(minHeight: 120)
                }
                ErrorLine()
            }
            .formStyle(.grouped)
        }
    }

    private func addRule() {
        guard let range = PortRange.parse(ports) else { return }
        let rule = PortRule(proto: proto, ports: range, source: source.isEmpty ? nil : source, note: note)
        model.updateConfig { $0.alwaysAllow.append(rule) }
        ports = ""; source = ""; note = ""
    }

    private func binding<T>(_ s: Status, _ keyPath: WritableKeyPath<Config, T>) -> Binding<T> {
        Binding(get: { s.config[keyPath: keyPath] }, set: { value in model.updateConfig { $0[keyPath: keyPath] = value } })
    }
}

// MARK: - 待ち受け

private struct ListenersTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var exposedOnly = true

    var body: some View {
        RequireStatus { s in
            VStack(alignment: .leading) {
                Toggle("ループバック以外だけ表示", isOn: $exposedOnly)
                Table(s.listeners.filter { !exposedOnly || $0.isExposed }) {
                    TableColumn("プロセス") { l in
                        Text(l.command).foregroundStyle(l.isExposed && l.looksLikeDevServer ? .orange : .primary)
                    }
                    TableColumn("プロセス番号") { l in Text(verbatim: String(l.pid)).monospacedDigit() }.width(90)
                    TableColumn("アドレス") { l in Text(l.address).monospaced() }
                    TableColumn("ポート") { l in Text(verbatim: String(l.port)).monospacedDigit() }.width(60)
                    TableColumn("") { l in
                        if l.isExposed {
                            Button("15分開放") { model.openTemporarily(minutes: 15, ports: [PortRange(l.port)]) }
                        }
                    }
                    .width(80)
                }
                Text("遮断中はここに出ていても外からは届きません。ポートを指定して一時的に開けられます。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 履歴

private struct LogTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        RequireStatus { s in
            List(s.events.reversed(), id: \.self) { e in
                HStack(alignment: .top) {
                    Text(e.at, format: .dateTime.month().day().hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                    Text(e.message).textSelection(.enabled)
                }
                .font(.caption)
            }
        }
    }
}

// MARK: - 権限・ヘルパー

private struct SetupTab: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var wifi: WiFiService
    @EnvironmentObject private var helper: HelperInstaller

    var body: some View {
        Form {
            Section("ヘルパー（hacd）") {
                LabeledContent("インストール", value: helper.isInstalled ? "済み" : "未")
                LabeledContent("接続", value: model.status.map { "v\($0.version)\($0.dryRun ? "（動作確認モード）" : "")" } ?? (model.connectionError ?? "-"))
                HStack {
                    Button(helper.isInstalled ? "再インストール…" : "インストール…") { helper.install() }
                    Button("アンインストール…", role: .destructive) { helper.uninstall() }.disabled(!helper.isInstalled)
                }
                .disabled(helper.running)
                if let message = helper.lastMessage { Text(message).font(.caption) }
                if let message = model.helperVersion?.message() {
                    Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                Text("hacd は管理者権限で動き、macOS 標準の通信遮断機能（Packet Filter）にこのアプリ専用のルールだけを追加します。アプリを終了しても保護は続きます。").font(.caption).foregroundStyle(.secondary)
            }
            Section("位置情報（SSID の取得に必要）") {
                LabeledContent("状態", value: wifi.isAuthorized ? "許可済み" : "未許可")
                if !wifi.isAuthorized {
                    Button("許可を求める") { wifi.requestAuthorization() }
                    Button("システム設定を開く") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                    }
                }
                Text("SSID が分からないと「SSID + ゲートウェイ MAC」「SSID のみ」の信頼ネットワークは一致せず、遮断のままになります。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
