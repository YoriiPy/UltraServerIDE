import SwiftUI

@main
struct UltraServerIDEApp: App {
    @StateObject private var store = ProfileStore()
    @StateObject private var ssh = SSHService()
    @AppStorage("theme") private var theme = "dark"
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(ssh)
                .preferredColorScheme(theme == "light" ? .light : theme == "system" ? nil : .dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var unlocked = false
    @State private var tab = 0
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.14),
                                    Color(red: 0.10, green: 0.04, blue: 0.20),
                                    .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            if !unlocked {
                VStack(spacing: 18) {
                    Image(systemName: "server.rack").font(.system(size: 54)).foregroundStyle(.cyan)
                    Text("ULTRA SERVER IDE").font(.title2.bold()).foregroundStyle(.white)
                    Text(ssh.status).foregroundStyle(.white.opacity(0.7))
                    Button("Открыть Face ID") {
                        Task { unlocked = await Keychain.unlock() }
                    }.buttonStyle(.borderedProminent)
                }
                .task { unlocked = await Keychain.unlock() }
            } else {
                ZStack(alignment: .bottom) {
                    // Все вкладки живы: переключение без пересоздания NavigationStack,
                    // иначе заголовки двоятся призраками при анимации.
                    ZStack {
                        HomeView(tab: $tab).opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                        ServersView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                        TerminalView(active: tab == 2).opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
                        FilesView().opacity(tab == 3 ? 1 : 0).allowsHitTesting(tab == 3)
                        MonitorView().opacity(tab == 4 ? 1 : 0).allowsHitTesting(tab == 4)
                        MoreView().opacity(tab == 5 ? 1 : 0).allowsHitTesting(tab == 5)
                    }
                    .transaction { $0.animation = nil }
                    .padding(.bottom, 64)
                    GlassTabBar(tab: $tab)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
                .tint(.cyan)
                .sensoryFeedback(.selection, trigger: tab)
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @Binding var tab: Int
    @State private var stats = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Circle().fill(ssh.connected ? .green : .red).frame(width: 10, height: 10)
                                Text(ssh.status).font(.headline).foregroundStyle(.white)
                                Spacer()
                                if let ms = ssh.latencyMs { Text("\(ms) мс").foregroundStyle(.cyan) }
                            }
                            if let p = ssh.profile {
                                Text("\(p.username)@\(p.host):\(p.port)").foregroundStyle(.white.opacity(0.7))
                            }
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                homeBtn("Терминал", "terminal", prominent: true) { tab = 2 }
                                homeBtn("Файлы", "folder") { tab = 3 }
                                homeBtn("Монитор", "gauge") { tab = 4 }
                                if ssh.connected {
                                    homeBtn("Пинг", "antenna.radiowaves.left.and.right") { Task { await ssh.ping() } }
                                    homeBtn("Отключить", "xmark.circle", destructive: true) { ssh.disconnect() }
                                } else if ssh.profile != nil {
                                    homeBtn("Переподключить", "arrow.clockwise", prominent: true) {
                                        Task { await ssh.reconnect(); await refresh() }
                                    }
                                }
                            }
                        }
                    }
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Серверы").font(.headline).foregroundStyle(.white)
                            if store.profiles.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("1. Добавь сервер во вкладке «Серверы»").foregroundStyle(.white.opacity(0.85))
                                    Text("2. Или сгенерируй SSH-ключ в «Ещё» и добавь публичный на сервер").foregroundStyle(.white.opacity(0.85))
                                    Text("3. Подключись и открой Терминал, Файлы или ИИ-тестер").foregroundStyle(.white.opacity(0.85))
                                    Text("Пароль и ключ хранятся только в Keychain, Face ID на входе.")
                                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                                    Button("Добавить сервер") { tab = 1 }.buttonStyle(.borderedProminent)
                                }
                            }
                            ForEach(store.profiles) { p in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(p.name).foregroundStyle(.white).bold()
                                        Text("\(p.username)@\(p.host)").font(.caption).foregroundStyle(.white.opacity(0.6))
                                    }
                                    Spacer()
                                    Button(ssh.connecting ? "…" : "Подключить") {
                                        Task { await ssh.connect(p); await refresh() }
                                    }.buttonStyle(.borderedProminent).disabled(ssh.connecting)
                                }
                            }
                        }
                    }
                    if !stats.isEmpty {
                        GlassCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Состояние").font(.headline).foregroundStyle(.white)
                                Text(stats).font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.green.opacity(0.9))
                            }
                        }
                    }
                }.padding()
            }
            .navigationTitle("UltraServer")
            .navigationBarTitleDisplayMode(.inline)
            .task { await refresh() }
            .refreshable { await refresh() }
        }
    }
    func homeBtn(_ title: String, _ icon: String, prominent: Bool = false,
                 destructive: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: act) {
            Label(title, systemImage: icon)
                .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(destructive ? .red : (prominent ? .cyan : .gray))
    }
    func refresh() async {
        guard ssh.connected else { return }
        stats = await ssh.execSafe("echo \"$(hostname) · uptime: $(uptime -p 2>/dev/null || uptime)\"; free -h | head -2; df -h / | tail -1; echo \"load: $(cat /proc/loadavg)\"")
    }
}

struct ServersView: View {
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var ssh: SSHService
    @State private var editing: ServerProfile?
    @State private var showNew = false
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.profiles) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.name).bold()
                            Text("\(p.username)@\(p.host):\(p.port) · \(p.authKind == "key" ? "ключ" : "пароль")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Подключить") { Task { await ssh.connect(p) } }
                            .buttonStyle(.borderedProminent)
                    }
                    .swipeActions {
                        Button("Изменить") { editing = p }
                        Button("Удалить", role: .destructive) { store.delete(p) }
                    }
                }
            }
            .navigationTitle("Серверы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button { showNew = true } label: { Image(systemName: "plus") }
            }
            .sheet(isPresented: $showNew) { ServerForm(profile: nil) }
            .sheet(item: $editing) { p in ServerForm(profile: p) }
        }
    }
}

struct ServerForm: View {
    @EnvironmentObject var store: ProfileStore
    @Environment(\.dismiss) var dismiss
    var profile: ServerProfile?
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = "root"
    @State private var authKind = "password"
    @State private var secret = ""
    @State private var startPath = "~"
    var body: some View {
        NavigationStack {
            Form {
                Section("Сервер") {
                    TextField("Название", text: $name)
                    TextField("Хост или IP", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Порт", text: $port).keyboardType(.numberPad)
                    TextField("Пользователь", text: $username).textInputAutocapitalization(.never)
                    TextField("Стартовая папка", text: $startPath).textInputAutocapitalization(.never)
                }
                Section("Вход") {
                    Picker("Способ", selection: $authKind) {
                        Text("Пароль").tag("password")
                        Text("SSH-ключ").tag("key")
                    }.pickerStyle(.segmented)
                    if authKind == "password" {
                        SecureField(profile == nil ? "Пароль" : "Новый пароль (пусто = старый)", text: $secret)
                    } else {
                        TextEditor(text: $secret).frame(height: 140)
                            .font(.system(.caption, design: .monospaced))
                        Text("Вставь приватный OpenSSH ключ Ed25519 или RSA без passphrase. Хранится только в Keychain.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(profile == nil ? "Новый сервер" : "Сервер")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        var p = profile ?? ServerProfile(name: name, host: host, username: username)
                        p.name = name.isEmpty ? host : name
                        p.host = host.trimmingCharacters(in: .whitespaces)
                        p.port = Int(port) ?? 22
                        p.username = username
                        p.authKind = authKind
                        p.startPath = startPath
                        store.upsert(p, secret: secret)
                        dismiss()
                    }.disabled(host.isEmpty || username.isEmpty)
                }
            }
            .onAppear {
                if let p = profile {
                    name = p.name; host = p.host; port = String(p.port)
                    username = p.username; authKind = p.authKind; startPath = p.startPath
                }
            }
        }
    }
}


struct GlassTabBar: View {
    @Binding var tab: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [(String, String)] = [
        ("house", "Главная"), ("server.rack", "Серверы"), ("terminal", "Терминал"),
        ("folder", "Файлы"), ("gauge", "Монитор"), ("ellipsis.circle", "Ещё")
    ]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { i in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75)) {
                        tab = i
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: items[i].0)
                            .font(.system(size: 17, weight: tab == i ? .bold : .regular))
                            .scaleEffect(tab == i && !reduceMotion ? 1.12 : 1)
                        Text(items[i].1).font(.system(size: 9, weight: tab == i ? .bold : .regular))
                    }
                    .foregroundStyle(tab == i ? .cyan : .white.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if tab == i {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(.cyan.opacity(0.16))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(.cyan.opacity(0.35), lineWidth: 1))
                                .shadow(color: .cyan.opacity(0.35), radius: 8)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[i].1)
                .accessibilityAddTraits(tab == i ? .isSelected : [])
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.08)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
    }
}
