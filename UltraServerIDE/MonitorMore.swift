import SwiftUI

struct MonitorView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var cpu: Double = 0
    @State private var ramUsed: Double = 0
    @State private var ramTotal: Double = 1
    @State private var diskUsed: Double = 0
    @State private var diskTotal: Double = 1
    @State private var raw = ""
    @State private var auto = true
    @State private var cpuHistory: [Double] = []
    @State private var ramHistory: [Double] = []
    @State private var swapUsed: Double = 0
    @State private var swapTotal: Double = 1
    @AppStorage("monitorInterval") private var interval = 3
    @AppStorage("alertThreshold") private var alertThreshold = 90
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 6) {
                        metric("CPU", value: cpu, text: String(format: "%.0f%%", cpu * 100), color: .cyan)
                        Sparkline(values: cpuHistory, color: .cyan).padding(.horizontal, 14)
                    }
                    metric("RAM", value: ramTotal > 0 ? ramUsed / ramTotal : 0,
                           text: "\(Int(ramUsed)) / \(Int(ramTotal)) МБ", color: .purple)
                    if cpu * 100 >= Double(alertThreshold) || (ramTotal > 0 && ramUsed / ramTotal * 100 >= Double(alertThreshold)) {
                        GlassCard {
                            Text("⚠️ Нагрузка выше порога \(alertThreshold)%: CPU \(Int(cpu * 100))%, RAM \(ramTotal > 0 ? Int(ramUsed / ramTotal * 100) : 0)%")
                                .foregroundStyle(.red).bold()
                        }
                    }
                    metric("Swap", value: swapTotal > 0 ? swapUsed / swapTotal : 0,
                           text: "\(Int(swapUsed)) / \(Int(swapTotal)) МБ", color: .red)
                    Sparkline(values: ramHistory, color: .purple).padding(.horizontal, 14)
                    metric("Диск /", value: diskTotal > 0 ? diskUsed / diskTotal : 0,
                           text: "\(Int(diskUsed)) / \(Int(diskTotal)) ГБ", color: .orange)
                    GlassCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Подробно").font(.headline).foregroundStyle(.white)
                                Spacer()
                                Toggle("Авто", isOn: $auto).labelsHidden()
                                Picker("Интервал", selection: $interval) {
                                    Text("2 с").tag(2); Text("3 с").tag(3); Text("5 с").tag(5); Text("10 с").tag(10)
                                }.pickerStyle(.menu).font(.caption)
                                Button("Обновить") { Task { await load() } }
                            }
                            Text(raw.isEmpty ? "Подключи сервер" : raw)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.green.opacity(0.9))
                                .textSelection(.enabled)
                        }
                    }
                }.padding()
            }
            .navigationTitle("Мониторинг")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await load()
                while auto && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                    if auto { await load() }
                }
            }
        }
    }
    func metric(_ title: String, value: Double, text: String, color: Color) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(title).bold().foregroundStyle(.white); Spacer(); Text(text).foregroundStyle(color) }
                ProgressView(value: min(max(value, 0), 1)).tint(color).animation(.spring(response: 0.5, dampingFraction: 0.8), value: value)
            }
        }
    }
    func load() async {
        guard ssh.connected else { return }
        let out = await ssh.execSafe("""
        echo "HOST $(hostname)"
        echo "UPTIME $(uptime -p 2>/dev/null || uptime)"
        echo "LOAD $(cat /proc/loadavg)"
        top -bn1 | head -5
        free -m
        df -h / /root 2>/dev/null | head -5
        echo "--- процессы по RAM ---"
        ps aux --sort=-%mem | head -12
        echo "--- сеть ---"
        cat /proc/net/dev | tail -n +3 | awk '{print $1, "rx", $2, "tx", $10}'
        """)
        raw = out
        // parse free -m Mem line
        for line in out.components(separatedBy: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            if line.hasPrefix("Mem:"), parts.count >= 3 {
                ramTotal = Double(parts[1]) ?? 1
                ramUsed = Double(parts[2]) ?? 0
            }
            if line.contains("%Cpu") || line.contains("Cpu(s)") {
                if let idleRange = line.range(of: "id") {
                    let before = line[..<idleRange.lowerBound]
                    let nums = before.split(whereSeparator: { !$0.isNumber && $0 != "." })
                    if let last = nums.last, let idle = Double(last) { cpu = max(0, (100 - idle) / 100) }
                }
            }
            if line.hasPrefix("Swap:"), parts.count >= 3 {
                swapTotal = Double(parts[1]) ?? 1
                swapUsed = Double(parts[2]) ?? 0
            }
            if line.hasPrefix("/dev/"), parts.count >= 6, line.contains(" /") {
                diskTotal = parseGB(parts[1]); diskUsed = parseGB(parts[2])
            }
        }
        cpuHistory.append(cpu); if cpuHistory.count > 40 { cpuHistory.removeFirst() }
        ramHistory.append(ramTotal > 0 ? ramUsed / ramTotal : 0)
        if ramHistory.count > 40 { ramHistory.removeFirst() }
    }
    func parseGB(_ s: String) -> Double {
        let n = Double(s.filter { $0.isNumber || $0 == "." }) ?? 0
        if s.hasSuffix("M") { return n / 1024 }
        if s.hasSuffix("T") { return n * 1024 }
        return n
    }
}

struct MoreView: View {
    var body: some View {
        NavigationStack {
            List {
                Group {
                NavigationLink("🧠 ИИ сервера") { ServerAIView() }
                NavigationLink("🧪 ИИ-тестер") { AITesterView() }
                NavigationLink("Процессы и службы") { ProcessesView() }
                NavigationLink("Docker") { DockerActionsView() }
                NavigationLink("Git проекта") { GitView() }
                NavigationLink("Проекты и команды") { ProjectsView() }
                NavigationLink("Палитра команд") { PaletteView() }
                NavigationLink("Логи") { LogViewerView() }
                }
                Group {
                NavigationLink("Сниппеты") { SnippetsView() }
                NavigationLink("Cron") { CronView() }
                NavigationLink("Сеть") { NetworkToolsView() }
                NavigationLink("Бэкап профилей") { BackupProfilesView() }
                NavigationLink("SSH ключ сгенерировать") { KeyGenView() }
                NavigationLink("Импорт SSH config") { SSHConfigImportView() }
                NavigationLink("Настройки и безопасность") { SettingsView() }
                }
            }
            .navigationTitle("Ещё")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct CommandRunner: View {
    @EnvironmentObject var ssh: SSHService
    var title: String
    var initial: String
    @State private var cmd = ""
    @State private var out = ""
    @State private var running = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Команда", text: $cmd).font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(running ? "…" : "Выполнить") { Task { await run() } }
                    .buttonStyle(.borderedProminent).disabled(running || !ssh.connected)
            }.padding(10)
            ScrollView {
                Text(out.isEmpty ? "Результат появится здесь" : out)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(10)
            }.background(Color.black.opacity(0.85))
        }
        .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        .onAppear { if cmd.isEmpty { cmd = initial } }
        .task { await run() }
    }
    func run() async {
        guard ssh.connected, !cmd.isEmpty else { out = "Подключи сервер"; return }
        running = true
        out = await ssh.execSafe(cmd)
        running = false
    }
}

struct ProcessesView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var out = ""
    @State private var service = ""
    @State private var confirmAction: String?
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Systemd служба").font(.headline).foregroundStyle(.white)
                        TextField("Имя, например plsuper", text: $service).textInputAutocapitalization(.never)
                        HStack {
                            ForEach(["status", "restart", "stop", "start"], id: \.self) { act in
                                Button(act) {
                                    if act == "status" {
                                        Task { out = await ssh.execSafe("systemctl status \(shellQuote(service)) --no-pager -l | head -40") }
                                    } else { confirmAction = act }
                                }.buttonStyle(.bordered).font(.caption)
                            }
                            Button("Логи") {
                                Task { out = await ssh.execSafe("journalctl -u \(shellQuote(service)) -n 80 --no-pager") }
                            }.buttonStyle(.bordered).font(.caption)
                        }
                    }
                }
                HStack {
                    Button("Процессы") { Task { out = await ssh.execSafe("ps aux --sort=-%mem | head -30") } }
                    Button("Службы") { Task { out = await ssh.execSafe("systemctl list-units --type=service --state=running --no-pager | head -40") } }
                    Button("Порты") { Task { out = await ssh.execSafe("ss -tulpn 2>/dev/null | head -40") } }
                }.buttonStyle(.bordered)
                Text(out.isEmpty ? "Выбери действие" : out)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(10)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
            }.padding()
        }
        .navigationTitle("Процессы")
            .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Выполнить systemctl \(confirmAction ?? "") \(service)?",
                            isPresented: Binding(get: { confirmAction != nil }, set: { if !$0 { confirmAction = nil } })) {
            Button("Выполнить", role: .destructive) {
                if let act = confirmAction {
                    Task { out = await ssh.execSafe("systemctl \(act) \(shellQuote(service)) && systemctl is-active \(shellQuote(service))") }
                }
                confirmAction = nil
            }
            Button("Отмена", role: .cancel) { confirmAction = nil }
        }
    }
}

struct DockerView: View {
    var body: some View {
        CommandRunner(title: "Docker", initial: "docker ps -a --format 'table {{.Names}}\\t{{.Status}}\\t{{.Image}}' 2>&1 | head -40")
    }
}

struct GitView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var path = "/root"
    @State private var out = ""
    @State private var message = ""
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                TextField("Папка проекта", text: $path).textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder)
                ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Group {
                    gitBtn("Status", "status --short --branch")
                    gitBtn("Diff", "diff --stat; git diff | head -200")
                    gitBtn("Log", "log --oneline -15")
                    gitBtn("Pull", "pull")
                    gitBtn("Ветки", "branch -a")
                    }
                    Group {
                    gitBtn("Stash", "stash list")
                    gitBtn("Статус файлов", "status")
                    gitBtn("Stash push", "stash push -m ultra")
                    gitBtn("Stash pop", "stash pop")
                    }
                }
                }
                HStack {
                    TextField("Сообщение коммита", text: $message)
                    Button("Commit+Push") {
                        Task {
                            out = await ssh.execSafe("cd \(shellQuote(path)) && git add -A && git commit -m \(shellQuote(message)) && git push")
                        }
                    }.buttonStyle(.borderedProminent)
                }
                Text(out.isEmpty ? AttributedString("Git вывод") : diffAttributed(out))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(10)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
            }.padding()
        }
        .navigationTitle("Git")
            .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let p = ssh.profile, !p.projectPath.isEmpty { path = p.projectPath } }
    }
    func gitBtn(_ title: String, _ args: String) -> some View {
        Button(title) {
            Task { out = await ssh.execSafe("cd \(shellQuote(path)) && git \(args) 2>&1") }
        }.buttonStyle(.bordered).font(.caption)
    }
}

struct ProjectsView: View {
    @EnvironmentObject var store: ProfileStore
    @EnvironmentObject var ssh: SSHService
    @State private var newProject = ""
    @State private var out = ""
    @State private var newCommand = ""
    let commands: [(String, String)] = [
        ("Обновить и тесты Python", "git pull; python3 -m pytest -q 2>&1 | tail -30"),
        ("Сборка C++", "cmake -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build -j2"),
        ("Сборка .NET", "dotnet build -c Release"),
        ("Логи ошибок", "journalctl -p err -n 50 --no-pager"),
        ("Место и RAM", "df -h; free -h"),
        ("Бэкап папки", "tar -czf /tmp/backup-$(date +%F-%H%M).tgz . && ls -lh /tmp/backup-*.tgz | tail -1"),
    ]
    var body: some View {
        List {
            Section("Проекты") {
                ForEach(store.projects, id: \.self) { p in
                    HStack {
                        Text(p).font(.system(.caption, design: .monospaced))
                        Spacer()
                        Button("Терминал сюда") { ssh.sendTerminal("cd \(shellQuote(p))\n") }
                            .font(.caption)
                    }
                }
                HStack {
                    TextField("/root/project", text: $newProject).textInputAutocapitalization(.never)
                    Button("Добавить") {
                        if !newProject.isEmpty { store.projects.append(newProject); store.save(); newProject = "" }
                    }
                }
            }
            Section("Быстрые команды") {
                ForEach(commands, id: \.0) { c in
                    Button(c.0) { Task { out = await ssh.execSafe(c.1) } }
                }
            }
            if !out.isEmpty {
                Section("Результат") {
                    Text(out).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            }
            Section("Мои команды") {
                ForEach(store.customCommands, id: \.self) { c in
                    HStack {
                        Button(c) { Task { out = await ssh.execSafe(c) } }
                            .font(.system(.caption, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            store.customCommands.removeAll { $0 == c }; store.save()
                        } label: { Image(systemName: "trash") }
                    }
                }
                HStack {
                    TextField("Своя команда, {project} = папка", text: $newCommand).textInputAutocapitalization(.never)
                    Button("Добавить") {
                        if !newCommand.isEmpty {
                            store.customCommands.append(newCommand); store.save(); newCommand = ""
                        }
                    }
                }
            }
            Section("История команд") {
                ForEach(store.history.prefix(30), id: \.self) { h in
                    Button(h) { ssh.sendTerminal(h + "\n") }
                        .font(.system(.caption, design: .monospaced))
                }
            }
        }
        .navigationTitle("Проекты")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsView: View {
    @EnvironmentObject var ssh: SSHService
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("terminalFont") private var terminalFont = 12.0
    @AppStorage("monitorInterval") private var interval = 3
    @AppStorage("alertThreshold") private var alertThreshold = 90
    var body: some View {
        List {
            Section("Безопасность") {
                Label("Пароли и ключи только в Keychain", systemImage: "key.fill")
                Label("Face ID при запуске", systemImage: "faceid")
                Label("Host key: TOFU-пининг, смена ключа блокирует вход", systemImage: "checkmark.shield")
                Button("Сбросить запомненные host keys", role: .destructive) {
                    TOFUHostKeyValidator.resetAllPins()
                }
                Text("Ограничение iOS: SSH в фоне долго не живёт, после сворачивания переподключение вручную одной кнопкой.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Внешний вид") {
                Picker("Тема", selection: $theme) {
                    Text("Тёмная").tag("dark"); Text("Светлая").tag("light"); Text("Системная").tag("system")
                }
                HStack {
                    Text("Шрифт терминала")
                    Spacer()
                    Button("A-") { terminalFont = max(9, terminalFont - 1) }
                    Text("\(Int(terminalFont))")
                    Button("A+") { terminalFont = min(20, terminalFont + 1) }
                }
                Picker("Мониторинг", selection: $interval) {
                    Text("2 с").tag(2); Text("3 с").tag(3); Text("5 с").tag(5); Text("10 с").tag(10)
                }
                Stepper("Порог алерта CPU/RAM: \(alertThreshold)%", value: $alertThreshold, in: 50...99, step: 5)
            }
            Section("Приложение") {
                LabeledContent("Версия", value: "1.0.5 build 22")
                LabeledContent("SSH движок", value: "Citadel / NIOSSH")
                LabeledContent("Статус", value: ssh.status)
                if ssh.connected {
                    Button("Отключить сервер", role: .destructive) { ssh.disconnect() }
                }
            }
        }
        .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
    }
}
