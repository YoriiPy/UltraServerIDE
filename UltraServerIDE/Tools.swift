import SwiftUI

struct PaletteView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var query = ""
    @State private var out = ""
    var actions: [(String, String)] {
        let base: [(String, String)] = [
            ("Состояние сервера", "hostname; uptime; free -h; df -h /; cat /proc/loadavg"),
            ("Топ процессов RAM", "ps aux --sort=-%mem | head -15"),
            ("Топ процессов CPU", "ps aux --sort=-%cpu | head -15"),
            ("Упавшие службы", "systemctl --failed --no-pager"),
            ("Открытые порты", "ss -tulpn 2>/dev/null | head -40"),
            ("Docker контейнеры", "docker ps -a 2>&1 | head -30"),
            ("Ошибки журнала", "journalctl -p err -n 50 --no-pager"),
            ("Место по папкам /root", "du -sh /root/* 2>/dev/null | sort -h | tail -20"),
            ("Сеть интерфейсы", "ip -brief a; ip route"),
            ("Кто залогинен", "who; last -n 10"),
            ("Cron задачи", "crontab -l 2>&1; ls /etc/cron.d 2>/dev/null"),
            ("Версии инструментов", "python3 --version; git --version; docker --version 2>/dev/null; gcc --version | head -1")
        ]
        let custom = store.customCommands.map { ("Моя: \($0)", $0) }
        let hist = store.history.prefix(20).map { ("История: \($0)", $0) }
        let all = base + custom + hist
        if query.isEmpty { return all }
        return all.filter { $0.0.lowercased().contains(query.lowercased()) || $0.1.lowercased().contains(query.lowercased()) }
    }
    var body: some View {
        VStack(spacing: 0) {
            List(actions, id: \.0) { action in
                Button {
                    let risk = ServerAI.analyze(action.1).risk
                    if risk == .danger {
                        out = "⚠️ Опасная команда, выполни через ИИ сервера с подтверждением:\n\(action.1)"
                    } else {
                        Task { out = await ssh.execSafe(action.1) }
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(action.0)
                        Text(action.1).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $query, prompt: "Команда, действие, история")
            if !out.isEmpty {
                ScrollView {
                    Text(out).font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(10)
                }.frame(maxHeight: 260).background(Color.black.opacity(0.85))
            }
        }
        .navigationTitle("Палитра команд")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct SnippetsView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var path = "/root/snippet.py"
    @State private var status = ""
    let snippets: [(String, String)] = [
        ("Python скрипт", "#!/usr/bin/env python3\n\ndef main():\n    print('hello')\n\nif __name__ == '__main__':\n    main()\n"),
        ("Bash скрипт", "#!/bin/bash\nset -euo pipefail\n\necho \"start\"\n"),
        ("Systemd служба", "[Unit]\nDescription=My Service\nAfter=network.target\n\n[Service]\nExecStart=/usr/bin/python3 /root/app.py\nRestart=always\nUser=root\n\n[Install]\nWantedBy=multi-user.target\n"),
        ("Docker Compose", "services:\n  app:\n    image: python:3.12-slim\n    working_dir: /app\n    volumes:\n      - .:/app\n    command: python app.py\n    restart: unless-stopped\n"),
        ("C++ main", "#include <iostream>\n\nint main() {\n    std::cout << \"hello\\n\";\n    return 0;\n}\n"),
        ("C# Program", "using System;\n\nclass Program {\n    static void Main() {\n        Console.WriteLine(\"hello\");\n    }\n}\n"),
        ("Nginx сайт", "server {\n    listen 80;\n    server_name example.com;\n    location / {\n        proxy_pass http://127.0.0.1:8080;\n        proxy_set_header Host $host;\n    }\n}\n"),
        (".gitignore", "__pycache__/\n*.pyc\n.env\nvenv/\nbuild/\n*.log\n.DS_Store\n")
    ]
    var body: some View {
        List {
            Section("Сохранить на сервер") {
                TextField("Путь файла", text: $path).textInputAutocapitalization(.never)
                    .font(.system(.caption, design: .monospaced))
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.cyan) }
            }
            Section("Шаблоны") {
                ForEach(snippets, id: \.0) { snip in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(snip.0).bold()
                        Text(snip.1).font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary).lineLimit(4)
                        HStack {
                            Button("Копировать") { UIPasteboard.general.string = snip.1 }
                            Button("Сохранить по пути") {
                                Task {
                                    do {
                                        try await ssh.writeFile(path, text: snip.1)
                                        status = "Сохранено: \(path)"
                                    } catch { status = "Ошибка: \(error.localizedDescription)" }
                                }
                            }.disabled(!ssh.connected)
                        }.font(.caption).buttonStyle(.bordered)
                    }
                }
            }
        }
        .navigationTitle("Сниппеты")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct LogViewerView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var source = "journal"
    @State private var target = ""
    @State private var lines = 100
    @State private var out = ""
    @State private var analysis = ""
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Источник", selection: $source) {
                    Text("Journald").tag("journal")
                    Text("Служба").tag("service")
                    Text("Файл").tag("file")
                    Text("Docker").tag("docker")
                }
                if source != "journal" {
                    TextField(source == "file" ? "/var/log/app.log" : "Имя службы/контейнера", text: $target)
                        .textInputAutocapitalization(.never)
                }
                Stepper("Строк: \(lines)", value: $lines, in: 20...500, step: 20)
                HStack {
                    Button("Показать лог") { Task { await load() } }.buttonStyle(.borderedProminent)
                    Button("ИИ разбор") {
                        let r = ServerAI.analyzeLog(out)
                        analysis = "Ошибок \(r.errors), предупреждений \(r.warnings)\n"
                            + r.findings.map { "• \($0)" }.joined(separator: "\n")
                            + (r.fixes.isEmpty ? "" : "\n" + r.fixes.map { "🔧 \($0)" }.joined(separator: "\n"))
                    }.buttonStyle(.bordered).disabled(out.isEmpty)
                }
            }.frame(maxHeight: 280)
            if !analysis.isEmpty {
                Text(analysis).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            ScrollView {
                Text(out.isEmpty ? "Лог появится здесь" : out)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(10)
            }.background(Color.black.opacity(0.85))
        }
        .navigationTitle("Логи")
            .navigationBarTitleDisplayMode(.inline)
    }
    func load() async {
        let cmd: String
        switch source {
        case "service": cmd = "journalctl -u \(shellQuote(target)) -n \(lines) --no-pager"
        case "file": cmd = "tail -n \(lines) \(shellQuote(target))"
        case "docker": cmd = "docker logs --tail \(lines) \(shellQuote(target)) 2>&1"
        default: cmd = "journalctl -n \(lines) --no-pager"
        }
        out = await ssh.execSafe(cmd)
    }
}

struct CronView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var text = ""
    @State private var status = ""
    @State private var confirmSave = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Загрузить crontab") {
                    Task {
                        text = await ssh.execSafe("crontab -l 2>/dev/null || echo '# пусто'")
                        status = "Загружено"
                    }
                }.buttonStyle(.bordered)
                Button("Сохранить") { confirmSave = true }
                    .buttonStyle(.borderedProminent).disabled(text.isEmpty || !ssh.connected)
                Text(status).font(.caption).foregroundStyle(.cyan)
            }.padding(10)
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .background(Color.black.opacity(0.85))
            Text("Формат: минута час день месяц день_недели команда. Пример: */30 * * * * /root/job.sh")
                .font(.caption).foregroundStyle(.secondary).padding(8)
        }
        .navigationTitle("Cron")
            .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Перезаписать crontab на сервере?", isPresented: $confirmSave) {
            Button("Сохранить", role: .destructive) {
                Task {
                    let tmp = "/tmp/ultra-crontab.txt"
                    do {
                        try await ssh.writeFile(tmp, text: text)
                        let out = await ssh.execSafe("crontab \(shellQuote(tmp)) && echo OK")
                        status = out.contains("OK") ? "Crontab сохранён" : out
                    } catch { status = "Ошибка: \(error.localizedDescription)" }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}

struct NetworkToolsView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var host = "1.1.1.1"
    @State private var port = "443"
    @State private var out = ""
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Сеть с сервера").font(.headline).foregroundStyle(.white)
                        TextField("Хост или IP", text: $host).textInputAutocapitalization(.never).textFieldStyle(.roundedBorder)
                        TextField("Порт", text: $port).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                        HStack {
                            toolBtn("Пинг", "ping -c 4 -W 2 \(shellQuote(host))")
                            toolBtn("DNS", "getent hosts \(shellQuote(host)) || nslookup \(shellQuote(host))")
                            toolBtn("Порт", "timeout 3 bash -c \(shellQuote("cat < /dev/null > /dev/tcp/\(host)/\(port)")) && echo ОТКРЫТ || echo ЗАКРЫТ/нет ответа")
                        }
                        HStack {
                            toolBtn("HTTP заголовки", "curl -I -m 10 \(shellQuote(host.hasPrefix("http") ? host : "https://" + host))")
                            toolBtn("Маршрут", "ip route; ip -brief a")
                            toolBtn("Порты сервера", "ss -tulpn 2>/dev/null | head -40")
                        }
                    }
                }
                if !out.isEmpty {
                    Text(out).font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(10)
                        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                }
            }.padding()
        }
        .navigationTitle("Сеть")
            .navigationBarTitleDisplayMode(.inline)
    }
    func toolBtn(_ title: String, _ cmd: String) -> some View {
        Button(title) { Task { out = await ssh.execSafe(cmd) } }
            .buttonStyle(.bordered).font(.caption).disabled(!ssh.connected)
    }
}

struct BackupProfilesView: View {
    @EnvironmentObject var store: ProfileStore
    @State private var importText = ""
    @State private var status = ""
    var exportText: String {
        let data = (try? JSONEncoder().encode(store.profiles)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "[]"
    }
    var body: some View {
        Form {
            Section("Экспорт профилей") {
                Text("Пароли и ключи не экспортируются, только настройки серверов.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(exportText).font(.system(size: 10, design: .monospaced)).lineLimit(6)
                Button("Копировать экспорт") { UIPasteboard.general.string = exportText }
            }
            Section("Импорт") {
                TextEditor(text: $importText).frame(height: 120)
                    .font(.system(size: 10, design: .monospaced))
                Button("Импортировать профили") {
                    if let data = importText.data(using: .utf8),
                       let profiles = try? JSONDecoder().decode([ServerProfile].self, from: data) {
                        for p in profiles where !store.profiles.contains(where: { $0.host == p.host && $0.username == p.username }) {
                            store.profiles.append(p)
                        }
                        store.save()
                        status = "Импортировано, секреты введи заново в профилях"
                    } else {
                        status = "Не распознал JSON профилей"
                    }
                }
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.cyan) }
            }
        }
        .navigationTitle("Бэкап профилей")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct DockerActionsView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var containers: [String] = []
    @State private var out = ""
    @State private var confirm: (String, String)?
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Button("Обновить контейнеры") { Task { await load() } }.buttonStyle(.borderedProminent)
                ForEach(containers, id: \.self) { line in
                    let parts = line.split(separator: "|").map(String.init)
                    GlassCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(parts.first ?? line).bold().foregroundStyle(.white)
                            Text(parts.count > 1 ? parts[1] : "").font(.caption).foregroundStyle(.white.opacity(0.7))
                            if let name = parts.first {
                                HStack {
                                    Button("Логи") { Task { out = await ssh.execSafe("docker logs --tail 80 \(shellQuote(name)) 2>&1") } }
                                    Button("Restart") { confirm = ("restart", name) }
                                    Button("Stop") { confirm = ("stop", name) }
                                    Button("Start") { confirm = ("start", name) }
                                }.buttonStyle(.bordered).font(.caption)
                            }
                        }
                    }
                }
                if !out.isEmpty {
                    Text(out).font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(10)
                        .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                }
            }.padding()
        }
        .navigationTitle("Docker")
            .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("docker \(confirm?.0 ?? "") \(confirm?.1 ?? "")?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Выполнить", role: .destructive) {
                if let c = confirm {
                    Task {
                        out = await ssh.execSafe("docker \(c.0) \(shellQuote(c.1))")
                        await load()
                    }
                }
                confirm = nil
            }
            Button("Отмена", role: .cancel) { confirm = nil }
        }
    }
    func load() async {
        let raw = await ssh.execSafe("docker ps -a --format '{{.Names}}|{{.Status}}|{{.Image}}' 2>&1")
        containers = raw.components(separatedBy: "\n").filter { $0.contains("|") }
        if containers.isEmpty { out = raw }
    }
}
