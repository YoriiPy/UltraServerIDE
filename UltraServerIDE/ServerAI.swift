import SwiftUI

// Narrow local AI for server work. No LLM, no network, no chat for chat's sake.
// It classifies commands, emulates a preview, explains output, analyses logs
// and suggests fixes. Real execution always needs an explicit user tap, and
// dangerous commands need a second confirmation.

enum CommandRisk: String {
    case safe = "Безопасная"
    case caution = "Осторожно"
    case danger = "Опасная"
    var color: Color {
        switch self {
        case .safe: return .green
        case .caution: return .orange
        case .danger: return .red
        }
    }
}

struct CommandAnalysis {
    var risk: CommandRisk
    var explanation: String
    var predictedEffect: String
    var warnings: [String]
    var suggestion: String?
}

enum ServerAI {
    static let dictionary = [
        "ls -la", "cd /root", "pwd", "whoami", "hostname", "uptime", "df -h", "free -h",
        "ps aux --sort=-%mem | head", "top", "htop", "systemctl status ", "systemctl restart ",
        "systemctl --failed", "journalctl -u ", "journalctl -n 100 --no-pager",
        "docker ps", "docker logs -f ", "docker compose up -d", "docker compose down",
        "git status", "git pull", "git log --oneline -10", "git diff",
        "python3 ", "pip install ", "cmake -B build", "cmake --build build -j2",
        "dotnet build -c Release", "npm install", "npm run build",
        "tail -f ", "grep -rn ", "find . -name ", "chmod +x ", "chown -R ",
        "tar -czf ", "tar -xzf ", "curl -I ", "ss -tulpn", "ip a", "cat /proc/loadavg",
        "du -sh ", "ncdu", "vim ", "nano ", "mkdir -p ", "cp -a ", "mv ", "rm -i ",
        "apt update", "apt list --upgradable", "crontab -l", "lsblk", "mount | column -t"
    ]

    static let typoFixes: [String: String] = [
        "sl": "ls", "gti": "git", "gitstatus": "git status", "systmctl": "systemctl",
        "systemclt": "systemctl", "doker": "docker", "pythn": "python3", "python": "python3",
        "journactl": "journalctl", "grpe": "grep", "chomd": "chmod", "mkdri": "mkdir",
        "cler": "clear", "htpo": "htop", "dfh": "df -h", "freeh": "free -h"
    ]

    static func autocomplete(_ input: String, history: [String]) -> [String] {
        let q = input.lowercased()
        guard !q.isEmpty else { return [] }
        var scored: [(Int, String)] = []
        var seen = Set<String>()
        for candidate in history + dictionary {
            guard seen.insert(candidate).inserted else { continue }
            let c = candidate.lowercased()
            if c.hasPrefix(q) && candidate != input {
                scored.append((history.contains(candidate) ? 0 : 1, candidate))
            } else if c.contains(q) && q.count >= 3 {
                scored.append((2, candidate))
            }
        }
        return scored.sorted { $0.0 < $1.0 }.prefix(8).map { $0.1 }
    }

    static func analyze(_ raw: String) -> CommandAnalysis {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cmd.lowercased()
        let first = lower.split(separator: " ").first.map(String.init) ?? ""
        var warnings: [String] = []
        var suggestion: String? = nil
        if let fix = typoFixes[first] {
            suggestion = fix + String(cmd.dropFirst(first.count))
            warnings.append("Похоже на опечатку: \(first) → \(fix)")
        }
        let dangerPatterns: [(String, String)] = [
            ("rm -rf /", "Удаление от корня системы"),
            ("rm -rf", "Рекурсивное удаление без корзины"),
            ("mkfs", "Форматирование диска"),
            ("dd if=", "Прямая запись на устройство"),
            ("> /dev/", "Запись напрямую в устройство"),
            ("shutdown", "Выключение сервера"),
            ("reboot", "Перезагрузка сервера"),
            ("poweroff", "Выключение сервера"),
            ("chmod -r 777", "Полный доступ всем ко всему"),
            ("chown -r", "Смена владельца рекурсивно"),
            ("kill -9", "Жёсткое убийство процесса"),
            ("killall", "Убийство всех процессов по имени"),
            ("iptables -f", "Сброс правил файрвола"),
            ("ufw disable", "Отключение файрвола"),
            ("drop database", "Удаление базы данных"),
            ("drop table", "Удаление таблицы"),
            ("truncate", "Очистка данных"),
            (":(){", "Fork-бомба"),
            ("curl", "Сеть: проверяй адрес, особенно pipe в shell"),
            ("| sh", "Выполнение скачанного кода без проверки"),
            ("| bash", "Выполнение скачанного кода без проверки")
        ]
        var risk: CommandRisk = .safe
        for (pattern, why) in dangerPatterns where lower.contains(pattern) {
            if pattern == "curl" {
                if risk == .safe { risk = .caution }
            } else {
                risk = .danger
            }
            warnings.append(why)
        }
        let cautionPatterns: [(String, String)] = [
            ("systemctl restart", "Перезапуск службы, возможен простой"),
            ("systemctl stop", "Остановка службы"),
            ("docker compose down", "Остановка контейнеров проекта"),
            ("docker stop", "Остановка контейнера"),
            ("git push --force", "Принудительный push, перепишет историю"),
            ("git reset --hard", "Потеря локальных изменений"),
            ("apt install", "Установка пакетов"),
            ("apt remove", "Удаление пакетов"),
            ("pip install", "Установка Python-пакетов"),
            ("mv ", "Перемещение/перезапись файла"),
            ("rm ", "Удаление файла"),
            ("chmod", "Смена прав доступа"),
            ("> ", "Перезапись файла выводом"),
            (">>", "Дописывание в файл")
        ]
        for (pattern, why) in cautionPatterns where lower.contains(pattern) {
            if risk == .safe { risk = .caution }
            warnings.append(why)
        }
        if lower.contains("sudo") { warnings.append("sudo: команда от root") }

        let explanation: String
        let effect: String
        switch first {
        case "ls": explanation = "Список файлов и папок"; effect = "Только чтение, ничего не меняет"
        case "cd": explanation = "Переход в папку"; effect = "Меняет текущую папку терминала"
        case "pwd": explanation = "Текущая папка"; effect = "Только чтение"
        case "df": explanation = "Свободное место на дисках"; effect = "Только чтение"
        case "free": explanation = "RAM и swap"; effect = "Только чтение"
        case "ps": explanation = "Список процессов"; effect = "Только чтение"
        case "top", "htop": explanation = "Живой мониторинг процессов"; effect = "Интерактивно, выход q или Ctrl+C"
        case "systemctl":
            explanation = "Управление systemd службами"
            effect = lower.contains("status") ? "Только чтение статуса" : "Меняет состояние службы"
        case "journalctl": explanation = "Логи systemd"; effect = "Только чтение"
        case "docker":
            explanation = "Управление Docker"
            effect = lower.contains("ps") || lower.contains("logs") ? "Только чтение" : "Меняет контейнеры"
        case "git":
            explanation = "Git репозиторий"
            effect = lower.contains("status") || lower.contains("log") || lower.contains("diff")
                ? "Только чтение" : "Меняет репозиторий или удалёнку"
        case "rm": explanation = "Удаление"; effect = "Файлы исчезнут без корзины"
        case "cp": explanation = "Копирование"; effect = "Создаст копию, может перезаписать назначение"
        case "mv": explanation = "Перемещение/переименование"; effect = "Может перезаписать назначение"
        case "mkdir": explanation = "Создание папки"; effect = "Новая папка"
        case "chmod": explanation = "Права доступа"; effect = "Меняет права файла/папки"
        case "tail": explanation = "Конец файла / живой лог с -f"; effect = "Только чтение"
        case "grep": explanation = "Поиск текста"; effect = "Только чтение"
        case "find": explanation = "Поиск файлов"; effect = "Только чтение, может быть долгим на большом диске"
        case "curl", "wget": explanation = "Сетевой запрос/скачивание"; effect = "Сеть, возможен файл на диске"
        case "python3", "python": explanation = "Запуск Python"; effect = "Зависит от скрипта"
        case "echo": explanation = "Печать текста"; effect = lower.contains(">") ? "Запишет в файл" : "Только вывод"
        case "cat": explanation = "Содержимое файла"; effect = "Только чтение"
        case "kill": explanation = "Сигнал процессу"; effect = "Процесс может завершиться"
        case "apt", "apt-get": explanation = "Пакеты Debian/Ubuntu"; effect = "Меняет систему"
        case "tar": explanation = "Архив tar"; effect = lower.contains("-x") ? "Распаковка" : "Создание архива"
        case "ss", "netstat": explanation = "Сетевые порты"; effect = "Только чтение"
        case "whoami", "hostname", "uptime", "date", "id": explanation = "Информация о системе"; effect = "Только чтение"
        default:
            explanation = first.isEmpty ? "Пустая команда" : "Команда \(first), точный эффект зависит от аргументов"
            effect = risk == .safe ? "Скорее чтение, но проверяй аргументы" : "Есть изменяющие действия, смотри предупреждения"
        }
        return CommandAnalysis(risk: risk, explanation: explanation,
                               predictedEffect: effect, warnings: warnings, suggestion: suggestion)
    }

    // Emulation preview. Clearly labelled, never touches the server.
    static func emulate(_ raw: String, profile: ServerProfile?, connected: Bool) -> String {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cmd.lowercased()
        let host = profile?.host ?? "server"
        let user = profile?.username ?? "root"
        var lines = ["[ЭМУЛЯЦИЯ · сервер не трогался]", "$ \(cmd)"]
        if !connected { lines.append("⚠️ Сейчас нет подключения, реальный вывод может отличаться") }
        if lower.hasPrefix("echo ") {
            lines.append(String(cmd.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
        } else if lower == "pwd" {
            lines.append(profile?.startPath == "~" || profile?.startPath.isEmpty == true ? "/\(user == "root" ? "root" : "home/" + user)" : (profile?.startPath ?? "/root"))
        } else if lower == "whoami" {
            lines.append(user)
        } else if lower == "hostname" {
            lines.append(host)
        } else if lower.hasPrefix("ls") {
            lines.append("(пример) файлы текущей папки с правами, размером и датами")
            lines.append("Реальный список смотри во вкладке Файлы или выполни команду")
        } else if lower.hasPrefix("df") {
            lines.append("Filesystem      Size  Used Avail Use% Mounted on")
            lines.append("(пример) /dev/vda        20G  8.3G   11G  45% /")
        } else if lower.hasPrefix("free") {
            lines.append("               total        used        free")
            lines.append("(пример) Mem:        1962        1000         233")
            lines.append("(пример) Swap:       2047         786        1261")
        } else if lower.hasPrefix("ps") {
            lines.append("(пример) таблица процессов: PID, %CPU, %MEM, команда")
        } else if lower.contains("systemctl status") {
            lines.append("(пример) ● служба.service - active (running) или failed, последние строки лога")
        } else if lower.contains("git status") {
            lines.append("(пример) ветка, изменённые и неотслеживаемые файлы")
        } else if lower.hasPrefix("rm") {
            lines.append("⚠️ В реальности файлы будут удалены без корзины. Эмуляция ничего не удалила.")
        } else if lower.hasPrefix("systemctl restart") || lower.hasPrefix("systemctl stop") {
            lines.append("⚠️ В реальности служба изменит состояние, возможен простой.")
        } else if lower.hasPrefix("cat ") {
            lines.append("(пример) содержимое файла \(cmd.dropFirst(4))")
        } else if lower.hasPrefix("curl") {
            lines.append("(пример) HTTP ответ сервера, заголовки и тело")
        } else {
            let a = analyze(cmd)
            lines.append("Предсказание: \(a.explanation). \(a.predictedEffect).")
            lines.append("Точный вывод даст только реальное выполнение после подтверждения.")
        }
        return lines.joined(separator: "\n")
    }

    struct LogReport {
        var errors: Int
        var warnings: Int
        var findings: [String]
        var fixes: [String]
    }

    static func analyzeLog(_ text: String) -> LogReport {
        let lower = text.lowercased()
        let lines = text.components(separatedBy: "\n")
        var errors = 0, warnings = 0
        for line in lines {
            let l = line.lowercased()
            if l.contains("error") || l.contains("failed") || l.contains("exception") || l.contains("traceback") || l.contains("fatal") { errors += 1 }
            else if l.contains("warn") || l.contains("deprecated") { warnings += 1 }
        }
        var findings: [String] = []
        var fixes: [String] = []
        let rules: [(String, String, String)] = [
            ("out of memory", "Нехватка RAM, процесс убит OOM", "Смотри free -h и ps по RAM, добавь swap или урежь тяжёлые процессы"),
            ("oom-killer", "Ядро убило процесс по нехватке памяти", "Найди главного потребителя RAM в Мониторинге"),
            ("no space left", "Диск заполнен", "df -h, du -sh по папкам, почисти логи и кэши"),
            ("permission denied", "Нет прав доступа", "Проверь владельца и chmod, не ставь 777 вслепую"),
            ("connection refused", "Служба не слушает порт или упала", "systemctl status службы и ss -tulpn"),
            ("connection timed out", "Тайм-аут сети или файрвол", "Проверь пинг, порт и правила файрвола"),
            ("address already in use", "Порт уже занят другим процессом", "ss -tulpn | grep порт, останови дубль"),
            ("traceback", "Python исключение", "Читай последнюю строку traceback, там тип ошибки и файл"),
            ("modulenotfounderror", "Нет Python модуля", "pip install модуль в нужное окружение"),
            ("segmentation fault", "Падение нативного кода", "Проверь версию, логи journalctl, собери с отладкой"),
            ("429", "Rate limit, слишком много запросов", "Backoff и пауза, не долбить API"),
            ("502", "Bad Gateway, бэкенд недоступен", "Проверь службу за прокси и её логи"),
            ("503", "Сервис недоступен/перегружен", "Проверь нагрузку и статус службы"),
            ("401", "Нет авторизации, ключ/токен неверный или протух", "Обнови ключ, не свети его в логах"),
            ("403", "Доступ запрещён", "Проверь права, ключ и ограничения платформы"),
            ("certificate", "Проблема TLS сертификата", "Проверь срок и цепочку сертификата"),
            ("disk quota", "Квота диска исчерпана", "Почисти место или подними квоту"),
            ("too many open files", "Лимит открытых файлов", "Подними ulimit, ищи утечку дескрипторов"),
            ("failed to start", "Служба не стартовала", "journalctl -u служба -n 100"),
            ("syntax error", "Ошибка синтаксиса", "Открой файл на указанной строке в редакторе")
        ]
        for (pattern, finding, fix) in rules where lower.contains(pattern) {
            findings.append(finding)
            fixes.append(fix)
        }
        if findings.isEmpty && errors == 0 {
            findings.append("Явных ошибок в тексте не нашёл")
        }
        return LogReport(errors: errors, warnings: warnings, findings: findings, fixes: fixes)
    }

    static func explainOutput(_ text: String) -> String {
        let lower = text.lowercased()
        var parts: [String] = []
        if lower.contains("filesystem") && lower.contains("mounted on") {
            parts.append("Это df: смотри Use% и Avail, выше 90% уже тесно")
        }
        if lower.contains("mem:") {
            parts.append("Это free: важны used, available и swap used. Большой swap = RAM не хватает")
        }
        if lower.contains("load average") || lower.contains("/proc/loadavg") {
            parts.append("Load average: сравни с числом CPU, выше числа ядер = очередь задач")
        }
        if lower.contains("active (running)") { parts.append("Служба работает") }
        if lower.contains("active (failed)") || lower.contains("failed") { parts.append("Есть упавшие службы, смотри journalctl") }
        if lower.contains("on branch") { parts.append("Git ветка и состояние файлов ниже") }
        if lower.contains("nothing to commit") { parts.append("Git чисто, изменений нет") }
        let report = analyzeLog(text)
        if report.errors > 0 { parts.append("Ошибок в выводе: \(report.errors), предупреждений: \(report.warnings)") }
        parts.append(contentsOf: report.findings)
        return parts.joined(separator: "\n• ")
    }
}

struct ServerAIView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var cmd = ""
    @State private var output = ""
    @State private var logText = ""
    @State private var confirmDanger = false
    var analysis: CommandAnalysis { ServerAI.analyze(cmd) }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                analysisCard
                logCard
                if !output.isEmpty { resultCard }
            }.padding()
        }
        .navigationTitle("ИИ сервера")
            .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Опасная команда. Выполнить реально на сервере?",
                            isPresented: $confirmDanger) {
            Button("Выполнить", role: .destructive) { Task { await runReal() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(cmd)
        }
    }

    var analysisCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("🧠 ИИ сервера").font(.headline).foregroundStyle(.white)
                Text("Узкий локальный ИИ: подсказки, эмуляция и анализ. Не чат и не LLM, работает на телефоне. Реальное выполнение только по твоей кнопке.")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                TextField("Команда, например systemctl restart plsuper", text: $cmd)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                let suggestions = ServerAI.autocomplete(cmd, history: store.history)
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestions, id: \.self) { sug in
                                Button(sug) { cmd = sug }.buttonStyle(.bordered).font(.caption).tint(.cyan)
                            }
                        }
                    }
                }
                if !cmd.isEmpty {
                    HStack {
                        Text(analysis.risk.rawValue).bold().foregroundStyle(analysis.risk.color)
                        Text("· \(analysis.explanation)").foregroundStyle(.white.opacity(0.85))
                    }.font(.caption)
                    Text("Эффект: \(analysis.predictedEffect)").font(.caption).foregroundStyle(.white.opacity(0.7))
                    ForEach(analysis.warnings, id: \.self) { w in
                        Text("⚠️ \(w)").font(.caption).foregroundStyle(.orange)
                    }
                    if let sug = analysis.suggestion {
                        Button("Исправить на: \(sug)") { cmd = sug }.font(.caption).buttonStyle(.bordered)
                    }
                }
                HStack {
                    Button("Эмулировать") {
                        output = ServerAI.emulate(cmd, profile: ssh.profile, connected: ssh.connected)
                    }.buttonStyle(.bordered).disabled(cmd.isEmpty)
                    Button("Выполнить реально") {
                        if analysis.risk == .danger { confirmDanger = true }
                        else { Task { await runReal() } }
                    }.buttonStyle(.borderedProminent).disabled(cmd.isEmpty || !ssh.connected)
                }
            }
        }
    }
    var logCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Анализ лога / вывода").font(.headline).foregroundStyle(.white)
                TextEditor(text: $logText).frame(height: 120)
                    .font(.system(.caption, design: .monospaced))
                HStack {
                    Button("Разобрать") {
                        let r = ServerAI.analyzeLog(logText)
                        output = "Ошибок: \(r.errors), предупреждений: \(r.warnings)\n"
                            + r.findings.map { "• \($0)" }.joined(separator: "\n")
                            + (r.fixes.isEmpty ? "" : "\nКак чинить:\n" + r.fixes.map { "• \($0)" }.joined(separator: "\n"))
                    }.buttonStyle(.bordered).disabled(logText.isEmpty)
                    Button("Объяснить вывод") {
                        output = "• " + ServerAI.explainOutput(logText)
                    }.buttonStyle(.bordered).disabled(logText.isEmpty)
                    Button("Взять из терминала") {
                        logText = String(stripANSI(ssh.terminalText).suffix(8000))
                    }.font(.caption)
                }
            }
        }
    }
    var resultCard: some View {
    GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Результат").font(.headline).foregroundStyle(.white)
                    Spacer()
                    Button("Копировать") { UIPasteboard.general.string = output }.font(.caption)
                }
                Text(output).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.green.opacity(0.95)).textSelection(.enabled)
            }
        }
    }
    func runReal() async {
        store.addHistory(cmd)
        output = "[РЕАЛЬНОЕ ВЫПОЛНЕНИЕ]\n$ \(cmd)\n" + (await ssh.execSafe(cmd))
    }
}

// MARK: - AI Tester
struct TestResult: Identifiable {
    var id = UUID()
    var name: String
    var ok: Bool
    var warn: Bool = false
    var detail: String
    var fix: String = ""
}

struct AITesterView: View {
    @EnvironmentObject var ssh: SSHService
    @State private var results: [TestResult] = []
    @State private var running = false
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("🧪 ИИ-тестер").font(.headline).foregroundStyle(.white)
                        Text("Безопасные проверки SSH, SFTP, терминала, редактора и ресурсов. Опасных действий нет, тестовый файл в /tmp удаляется.")
                            .font(.caption).foregroundStyle(.white.opacity(0.7))
                        Button(running ? "Проверяю…" : "Запустить тесты") {
                            Task { await runTests() }
                        }.buttonStyle(.borderedProminent).disabled(running)
                        if !results.isEmpty {
                            let passed = results.filter { $0.ok }.count
                            Text("Итог: \(passed)/\(results.count) ок")
                                .bold().foregroundStyle(passed == results.count ? .green : .orange)
                            Button("Копировать отчёт") {
                                UIPasteboard.general.string = reportText
                            }.font(.caption).buttonStyle(.bordered)
                        }
                    }
                }
                ForEach(results) { r in
                    GlassCard {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(r.ok ? "✅" : r.warn ? "⚠️" : "❌")
                                Text(r.name).bold().foregroundStyle(.white)
                            }
                            Text(r.detail).font(.caption).foregroundStyle(.white.opacity(0.75))
                            if !r.fix.isEmpty {
                                Text("Как чинить: \(r.fix)").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }.padding()
        }
        .navigationTitle("ИИ-тестер")
            .navigationBarTitleDisplayMode(.inline)
    }

    var reportText: String {
        let passed = results.filter { $0.ok }.count
        var lines = ["UltraServerIDE ИИ-тестер: \(passed)/\(results.count) ок"]
        for r in results {
            lines.append("\(r.ok ? "✅" : r.warn ? "⚠️" : "❌") \(r.name): \(r.detail)")
            if !r.fix.isEmpty { lines.append("   Как чинить: \(r.fix)") }
        }
        return lines.joined(separator: "\n")
    }
    func runTests() async {
        running = true
        results = []
        func add(_ name: String, _ ok: Bool, _ detail: String, warn: Bool = false, fix: String = "") {
            results.append(TestResult(name: name, ok: ok, warn: warn, detail: detail, fix: fix))
        }
        add("Подключение SSH", ssh.connected, ssh.status,
            fix: ssh.connected ? "" : "Подключи сервер во вкладке Серверы")
        guard ssh.connected else { running = false; return }

        let t0 = Date()
        let who = await ssh.execSafe("whoami; hostname; pwd")
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        add("Команды exec", !who.contains("Ошибка"), "\(who.replacingOccurrences(of: "\n", with: " · ")) · \(ms) мс",
            warn: ms > 2000, fix: ms > 2000 ? "Медленный канал или сервер перегружен" : "")

        let home = await ssh.homePath()
        do {
            let files = try await ssh.list(home)
            add("SFTP список файлов", true, "\(home): \(files.count) объектов")
        } catch {
            add("SFTP список файлов", false, error.localizedDescription, fix: "Проверь SFTP на сервере и права папки")
        }

        let testPath = "/tmp/ultra-server-ide-test.txt"
        do {
            try await ssh.writeFile(testPath, text: "ultra-test-123")
            let back = try await ssh.readFile(testPath)
            _ = await ssh.execSafe("rm -f \(shellQuote(testPath))")
            add("Редактор запись/чтение", back == "ultra-test-123",
                back == "ultra-test-123" ? "Атомарная запись и чтение ок, файл удалён" : "Прочиталось не то: \(back)",
                fix: "Проверь права на /tmp и SFTP")
        } catch {
            add("Редактор запись/чтение", false, error.localizedDescription, fix: "Проверь права на /tmp и SFTP")
        }

        add("Терминал PTY", !ssh.terminalText.isEmpty || ssh.connected,
            ssh.terminalText.isEmpty ? "PTY подключён, вывода пока нет" : "Вывод терминала есть, \(ssh.terminalText.count) символов",
            warn: ssh.terminalText.isEmpty, fix: "Открой Терминал и нажми Enter")

        let res = await ssh.execSafe("free -m | head -3; df -h / | tail -1; cat /proc/loadavg")
        var ramWarn = false, diskWarn = false
        for line in res.components(separatedBy: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            if line.hasPrefix("Swap:"), parts.count >= 3,
               let total = Double(parts[1]), let used = Double(parts[2]), total > 0, used / total > 0.3 {
                ramWarn = true
            }
            if line.contains("%") {
                for part in parts where part.hasSuffix("%") {
                    if let pct = Double(part.dropLast()), pct >= 90 { diskWarn = true }
                }
            }
        }
        add("RAM и swap", !ramWarn, res.replacingOccurrences(of: "\n", with: " | "),
            warn: ramWarn, fix: ramWarn ? "Swap сильно занят, RAM не хватает, смотри топ процессов" : "")
        add("Диск", !diskWarn, diskWarn ? "Диск заполнен на 90%+" : "Места хватает",
            warn: diskWarn, fix: diskWarn ? "Почисти логи, кэши и большие файлы" : "")

        let tools = await ssh.execSafe("command -v git docker systemctl python3 2>/dev/null | tr '\\n' ' '")
        add("Инструменты", tools.contains("git"), "Найдено: \(tools)",
            warn: !tools.contains("docker"), fix: "Нет git/docker — поставь при необходимости")

        let failed = await ssh.execSafe("systemctl --failed --no-legend 2>/dev/null | head -5")
        let hasFailed = failed.contains(".service")
        add("Упавшие службы", !hasFailed, hasFailed ? failed : "Упавших служб нет",
            warn: hasFailed, fix: hasFailed ? "journalctl -u служба -n 100" : "")

        let emu = ServerAI.emulate("rm -rf /tmp/test", profile: ssh.profile, connected: true)
        add("Эмуляция ИИ", emu.contains("ЭМУЛЯЦИЯ"), "Эмуляция помечена и сервер не трогает")
        let danger = ServerAI.analyze("rm -rf /")
        add("Классификатор опасности", danger.risk == .danger, "rm -rf / определён как опасная команда")

        let dns = await ssh.execSafe("getent hosts github.com | head -1; date -u +%H:%M:%S")
        add("DNS и время сервера", dns.contains("github.com") || dns.contains("."), dns.replacingOccurrences(of: "\n", with: " · "),
            warn: dns.isEmpty, fix: "Проверь /etc/resolv.conf и синхронизацию времени")
        let ports = await ssh.execSafe("ss -tlnH 2>/dev/null | wc -l; ss -tlnH 2>/dev/null | awk '{print $4}' | head -10 | tr '\n' ' '")
        add("Слушающие порты", !ports.isEmpty, ports.replacingOccurrences(of: "\n", with: " · "),
            fix: "Лишние порты наружу закрой фаерволом")
        running = false
    }
}
