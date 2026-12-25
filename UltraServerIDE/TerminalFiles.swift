import SwiftUI
import UniformTypeIdentifiers

struct TerminalView: View {
    var active: Bool = true
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var input = ""
    @State private var ctrl = false
    @State private var termSearch = ""
    @State private var showSearch = false
    @FocusState private var inputFocused: Bool
    @AppStorage("terminalFont") private var terminalFont = 12.0
    let quick = ["ls -la", "df -h", "free -h", "docker ps", "systemctl --failed", "journalctl -n 50 --no-pager", "git status", "htop"]
    var visibleText: String {
        stripANSI(ssh.terminalText).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                outputView
                if showSearch { searchBar }
                suggestionsBar
                quickBar
                keyBar
                inputBar
            }
            .navigationTitle("Терминал")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if active { activate() } }
            .onChange(of: active) { isActive in
                if isActive { activate() } else { inputFocused = false }
            }
        }
    }
    func activate() {
        if ssh.connected && !ssh.ptyReady { ssh.restartPTY() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if active { inputFocused = true }
        }
    }
    var statusBar: some View {
        HStack(spacing: 8) {
            Circle().fill(ssh.ptyReady ? .green : (ssh.connected ? .orange : .red)).frame(width: 9, height: 9)
            Text(ssh.connected ? ssh.terminalStatus : "Сервер не подключён")
                .font(.caption).lineLimit(1)
            Spacer()
            Button { showSearch.toggle() } label: { Image(systemName: "magnifyingglass") }
            Button("A-") { terminalFont = max(9, terminalFont - 1) }.font(.caption)
            Button("A+") { terminalFont = min(20, terminalFont + 1) }.font(.caption)
            Button { UIPasteboard.general.string = stripANSI(ssh.terminalText) } label: {
                Image(systemName: "doc.on.doc")
            }
            Button { ssh.restartPTY() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(!ssh.connected)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }
    var outputView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(visibleText.isEmpty
                     ? AttributedString(ssh.connected
                        ? "PTY подключается…\nЕсли prompt не появится, нажми Enter внизу или стрелку перезапуска сверху."
                        : "Подключи сервер во вкладке «Серверы», потом пиши команды здесь.")
                     : ansiAttributed(ssh.terminalText))
                    .font(.system(size: terminalFont, design: .monospaced))
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(10)
                    .id("bottom")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .contentShape(Rectangle())
            .onTapGesture { inputFocused = true }
            .onChange(of: ssh.terminalText) { _ in
                withAnimation(.none) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }
    var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.caption)
            TextField("Поиск по выводу", text: $termSearch).font(.caption)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !termSearch.isEmpty {
                Text("\(stripANSI(ssh.terminalText).lowercased().components(separatedBy: termSearch.lowercased()).count - 1)")
                    .font(.caption).foregroundStyle(.cyan)
            }
        }.padding(.horizontal, 10).padding(.vertical, 5)
    }
    @ViewBuilder var suggestionsBar: some View {
        if !input.isEmpty && !suggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestions, id: \.self) { sug in
                        Button(sug) { input = sug; inputFocused = true }
                            .buttonStyle(.bordered).font(.caption).tint(.cyan)
                            .lineLimit(1).fixedSize()
                    }
                }.padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
    }
    var quickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(quick, id: \.self) { q in
                    Button(q) { send(q + "\n"); inputFocused = true }
                        .buttonStyle(.bordered).font(.caption).lineLimit(1).fixedSize()
                }
                ForEach(store.history.prefix(8), id: \.self) { h in
                    Button(h) { input = h; inputFocused = true }
                        .buttonStyle(.bordered).font(.caption).lineLimit(1).fixedSize()
                }
            }.padding(.horizontal, 8).padding(.vertical, 5)
        }
    }
    var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("ESC") { ssh.sendBytes([27]) }
                key("TAB") { ssh.sendBytes([9]) }
                key(ctrl ? "CTRL✓" : "CTRL") { ctrl.toggle() }
                key("^C") { ssh.sendBytes([3]) }
                key("^D") { ssh.sendBytes([4]) }
                key("^L") { ssh.sendBytes([12]) }
                key("↑") { ssh.sendBytes([27, 91, 65]) }
                key("↓") { ssh.sendBytes([27, 91, 66]) }
                key("←") { ssh.sendBytes([27, 91, 68]) }
                key("→") { ssh.sendBytes([27, 91, 67]) }
                key("/") { input += "/" }
                key("-") { input += "-" }
                key("|") { input += "|" }
                key("~") { input += "~" }
                key("_") { input += "_" }
                key(":") { input += ":" }
                key(";") { input += ";" }
                key("'") { input += "'" }
                key("\"") { input += "\"" }
                key("(") { input += "(" }
                key(")") { input += ")" }
                key("[") { input += "[" }
                key("]") { input += "]" }
                key("{") { input += "{" }
                key("}") { input += "}" }
                key("ALT") { ssh.sendBytes([27]) }
            }.padding(.horizontal, 8).padding(.vertical, 5)
        }
        .background(.ultraThinMaterial)
    }
    var inputBar: some View {
        HStack(spacing: 8) {
            Text("$").font(.system(.body, design: .monospaced)).foregroundStyle(.green).bold()
            TextField(ssh.connected ? "Команда, Enter — выполнить" : "Сначала подключи сервер", text: $input)
                .font(.system(.body, design: .monospaced))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.send)
                .focused($inputFocused)
                .onSubmit { submit() }
                .padding(.horizontal, 10).padding(.vertical, 9)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Button { ssh.terminalText = "" } label: { Image(systemName: "trash") }
                .accessibilityLabel("Очистить вывод")
            Button { submit() } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                .disabled(input.isEmpty)
                .accessibilityLabel("Выполнить")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
    var suggestions: [String] {
        let all = quick + store.history + ["cd /root", "tail -f", "grep -rn", "python3 ", "systemctl status ", "journalctl -u ", "docker logs -f ", "git pull", "chmod +x ", "tar -czf ", "find . -name "]
        var seen = Set<String>()
        return all.filter { $0.lowercased().hasPrefix(input.lowercased()) && $0 != input && seen.insert($0).inserted }.prefix(8).map { $0 }
    }
    func key(_ t: String, _ act: @escaping () -> Void) -> some View {
        Button(t) { act(); inputFocused = true }
            .font(.caption.bold()).lineLimit(1).fixedSize()
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.cyan.opacity(0.35)))
            .foregroundStyle(.white)
    }
    func send(_ s: String) {
        store.addHistory(s.trimmingCharacters(in: .newlines))
        ssh.sendTerminal(s)
    }
    func submit() {
        if input.isEmpty {
            ssh.sendTerminal("\n")
            inputFocused = true
            return
        }
        if ctrl, let ch = input.first, ch.isLetter {
            ssh.sendBytes([UInt8(ch.uppercased().unicodeScalars.first!.value - 64)])
            ctrl = false; input = ""; inputFocused = true; return
        }
        send(input + "\n")
        input = ""
        inputFocused = true
    }
}

struct FilesView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var path = "/root"
    @State private var files: [RemoteFile] = []
    @State private var error = ""
    @State private var search = ""
    @State private var showHidden = false
    @State private var newName = ""
    @State private var showNewFolder = false
    @State private var showNewFile = false
    @State private var renaming: RemoteFile?
    @State private var renameText = ""
    @State private var deleting: RemoteFile?
    @State private var editing: RemoteFile?
    @State private var shareURL: URL?
    @State private var showImporter = false
    @State private var loading = false
    @State private var sortMode = "name"
    @State private var copyTarget: RemoteFile?
    @State private var destText = ""
    @State private var chmodTarget: RemoteFile?
    @State private var chmodText = "644"
    @State private var infoFile: RemoteFile?
    @State private var deepSearch = false
    @State private var toolOutput = ""
    @State private var previewImage: UIImage?
    var shown: [RemoteFile] {
        let filtered = files.filter { (showHidden || !$0.name.hasPrefix(".")) &&
            (search.isEmpty || $0.name.lowercased().contains(search.lowercased())) }
        switch sortMode {
        case "size": return filtered.sorted { $0.size > $1.size }
        case "date": return filtered.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        default: return filtered
        }
    }
    var crumbs: [(String, String)] {
        var parts: [(String, String)] = [("/", "/")]
        var cur = ""
        for comp in path.split(separator: "/") {
            cur += "/" + comp
            parts.append((String(comp), cur))
        }
        return parts
    }
    var body: some View {
        NavigationStack { content }
    }
    var content: some View {
        mainContent
            .navigationTitle("Файлы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { fileMenu }
            .task {
                if ssh.connected {
                    path = ssh.profile?.startPath == "~" || ssh.profile?.startPath.isEmpty == true
                        ? await ssh.homePath() : (ssh.profile?.startPath ?? "/root")
                    await load()
                }
            }
            .modifier(FilesAlerts(
                showNewFolder: $showNewFolder, showNewFile: $showNewFile, newName: $newName,
                renaming: $renaming, renameText: $renameText, deleting: $deleting,
                copyTarget: $copyTarget, destText: $destText, chmodTarget: $chmodTarget,
                chmodText: $chmodText, infoFile: $infoFile, toolOutput: $toolOutput,
                previewImage: $previewImage, editing: $editing, shareURL: $shareURL,
                showImporter: $showImporter,
                onNewFolder: { name in Task { try? await ssh.mkdir(joinPath(path, name)); await load() } },
                onNewFile: { name in Task { try? await ssh.writeFile(joinPath(path, name), text: ""); await load() } },
                onRename: { f, name in Task { try? await ssh.rename(f.path, to: joinPath(parentPath(f.path), name)); await load() } },
                onDelete: { f in Task { try? await ssh.delete(f); await load() } },
                onCopy: { f, dest in Task { try? await ssh.copy(f.path, to: dest); await load() } },
                onMove: { f, dest in Task { try? await ssh.move(f.path, to: dest); await load() } },
                onChmod: { f, mode in Task { try? await ssh.chmod(f.path, mode: mode); await load() } },
                onImport: { urls in
                    Task {
                        for url in urls {
                            let ok = url.startAccessingSecurityScopedResource()
                            if let data = try? Data(contentsOf: url) {
                                try? await ssh.upload(data: data, name: url.lastPathComponent, toDir: path)
                            }
                            if ok { url.stopAccessingSecurityScopedResource() }
                        }
                        await load()
                    }
                }
            ))
    }
    var mainContent: some View {
            VStack(spacing: 0) {
                HStack {
                    Button { go(parentPath(path)) } label: { Image(systemName: "arrow.up") }
                    Button { Task { go(await ssh.homePath()) } } label: { Image(systemName: "house") }
                    Text(path).font(.system(.caption, design: .monospaced)).lineLimit(1)
                    Spacer()
                    if loading { ProgressView() }
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                }.padding(10)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(crumbs, id: \.1) { crumb in
                            Button(crumb.0) { go(crumb.1) }.font(.caption).buttonStyle(.bordered)
                            Text("/").foregroundStyle(.secondary).font(.caption)
                        }
                        Picker("Сортировка", selection: $sortMode) {
                            Text("Имя").tag("name"); Text("Размер").tag("size"); Text("Дата").tag("date")
                        }.pickerStyle(.menu).font(.caption)
                        Button(deepSearch ? "Глубокий поиск…" : "Найти везде") {
                            Task { await deepFind() }
                        }.font(.caption).buttonStyle(.bordered)
                    }.padding(.horizontal, 10).padding(.bottom, 4)
                }
                if !ssh.transferText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ssh.transferText).font(.caption)
                        ProgressView(value: ssh.transferProgress)
                    }.padding(.horizontal, 10)
                }
                if !error.isEmpty {
                    Text(error).foregroundStyle(.red).font(.caption).padding(8)
                }
                filesSearchBar
                List(shown) { f in fileRow(f) }
                .listStyle(.plain)
            }
    }
    var filesSearchBar: some View {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Поиск в папке", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 10).padding(.bottom, 6)
    }
    @ViewBuilder func fileRow(_ f: RemoteFile) -> some View {
                HStack {
                    Image(systemName: f.isDirectory ? "folder.fill" : icon(f.name))
                        .foregroundStyle(f.isDirectory ? .yellow : .cyan)
                    VStack(alignment: .leading) {
                        Text(f.name).lineLimit(1)
                        Text("\(f.sizeText) · \(f.permText)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !f.isDirectory {
                        Button("Код") { editing = f }.buttonStyle(.bordered).font(.caption)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if f.isDirectory { go(f.path) } else { editing = f } }
                .contextMenu {
                    if !f.isDirectory {
                        Button("Открыть в редакторе") { editing = f }
                        Button("Скачать") { Task { shareURL = try? await ssh.download(f) } }
                    }
                    Button("Копировать в…") { copyTarget = f; destText = f.path + ".copy" }
                    Button("Переместить в…") { copyTarget = f; destText = f.path }
                    Button("Права chmod") { chmodTarget = f; chmodText = f.permText }
                    Button("Информация") { infoFile = f }
                    if ["png","jpg","jpeg","gif","webp"].contains((f.name as NSString).pathExtension.lowercased()) {
                        Button("Превью картинки") {
                            Task {
                                if let url = try? await ssh.download(f),
                                   let data = try? Data(contentsOf: url) {
                                    previewImage = UIImage(data: data)
                                }
                            }
                        }
                    }
                    Button("SHA-256") {
                        Task { toolOutput = await ssh.execSafe("sha256sum \(shellQuote(f.path))") }
                    }
                    Button("Хвост файла") {
                        Task { toolOutput = await ssh.execSafe("tail -n 80 \(shellQuote(f.path))") }
                    }
                    Button("Запаковать tar.gz") {
                        Task {
                            toolOutput = await ssh.execSafe("tar -czf \(shellQuote(f.path + ".tar.gz")) -C \(shellQuote(parentPath(f.path))) \(shellQuote(f.name)) && ls -lh \(shellQuote(f.path + ".tar.gz"))")
                            await load()
                        }
                    }
                    if f.name.hasSuffix(".tar.gz") || f.name.hasSuffix(".tgz") || f.name.hasSuffix(".zip") {
                        Button("Распаковать") {
                            Task {
                                toolOutput = await ssh.execSafe(f.name.hasSuffix(".zip")
                                    ? "cd \(shellQuote(parentPath(f.path))) && unzip -o \(shellQuote(f.name)) | tail -20"
                                    : "tar -xzf \(shellQuote(f.path)) -C \(shellQuote(parentPath(f.path))) && echo OK")
                                await load()
                            }
                        }
                    }
                    Button("Переименовать") { renaming = f; renameText = f.name }
                    Button("Копировать путь") { UIPasteboard.general.string = f.path }
                    Button("В избранное") {
                        if !store.favorites.contains(f.path) { store.favorites.append(f.path); store.save() }
                    }
                    Button("Удалить", role: .destructive) { deleting = f }
                }
            
    }
    @ViewBuilder var fileMenu: some View {
        Menu {
            Button("Новая папка") { showNewFolder = true }
            Button("Новый файл") { showNewFile = true }
            Button("Загрузить с iPhone") { showImporter = true }
            Toggle("Скрытые файлы", isOn: $showHidden)
            ForEach(store.favorites, id: \.self) { fav in Button(fav) { go(fav) } }
            if !store.recentFiles.isEmpty {
                Section("Недавние файлы") {
                    ForEach(Array(store.recentFiles.prefix(10)), id: \.self) { recent in
                        Button(recent) {
                            editing = RemoteFile(name: (recent as NSString).lastPathComponent,
                                                 path: recent, isDirectory: false, size: 0, permissions: 0o644, modified: nil)
                        }
                    }
                }
            }
        } label: { Image(systemName: "plus.circle") }
    }
    func go(_ p: String) { path = p; Task { await load() } }
    func deepFind() async {
        guard ssh.connected, !search.isEmpty else { error = "Введи текст поиска сверху"; return }
        deepSearch = true
        let out = await ssh.execSafe("find \(shellQuote(path)) -maxdepth 6 -iname \(shellQuote("*" + search + "*")) 2>/dev/null | head -100")
        let found = out.components(separatedBy: "\n").filter { $0.hasPrefix("/") }
        files = found.map { full in
            RemoteFile(name: (full as NSString).lastPathComponent, path: full,
                       isDirectory: false, size: 0, permissions: 0o644, modified: nil)
        }
        error = found.isEmpty ? "Ничего не найдено глубже" : "Найдено везде: \(found.count)"
        deepSearch = false
    }
    func load() async {
        guard ssh.connected else { error = "Сначала подключи сервер"; return }
        loading = true; error = ""
        do { files = try await ssh.list(path) }
        catch { self.error = error.localizedDescription }
        loading = false
    }
    func icon(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "swift", "cpp", "c", "h", "cs", "js", "ts": return "curlybraces"
        case "json", "yml", "yaml", "toml", "ini", "conf": return "gearshape"
        case "zip", "tar", "gz", "xz": return "archivebox"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "mp4", "mkv", "mov": return "film"
        case "mp3", "wav", "ogg": return "music.note"
        case "md", "txt", "log": return "doc.text"
        case "sh": return "terminal"
        default: return "doc"
        }
    }
}

struct FilesAlerts: ViewModifier {
    @Binding var showNewFolder: Bool
    @Binding var showNewFile: Bool
    @Binding var newName: String
    @Binding var renaming: RemoteFile?
    @Binding var renameText: String
    @Binding var deleting: RemoteFile?
    @Binding var copyTarget: RemoteFile?
    @Binding var destText: String
    @Binding var chmodTarget: RemoteFile?
    @Binding var chmodText: String
    @Binding var infoFile: RemoteFile?
    @Binding var toolOutput: String
    @Binding var previewImage: UIImage?
    @Binding var editing: RemoteFile?
    @Binding var shareURL: URL?
    @Binding var showImporter: Bool
    var onNewFolder: (String) -> Void
    var onNewFile: (String) -> Void
    var onRename: (RemoteFile, String) -> Void
    var onDelete: (RemoteFile) -> Void
    var onCopy: (RemoteFile, String) -> Void
    var onMove: (RemoteFile, String) -> Void
    var onChmod: (RemoteFile, String) -> Void
    var onImport: ([URL]) -> Void
    func body(content: Content) -> some View {
        content
            .modifier(FilesAlertsA(showNewFolder: $showNewFolder, showNewFile: $showNewFile, newName: $newName,
                renaming: $renaming, renameText: $renameText, deleting: $deleting,
                copyTarget: $copyTarget, destText: $destText,
                onNewFolder: onNewFolder, onNewFile: onNewFile, onRename: onRename,
                onDelete: onDelete, onCopy: onCopy, onMove: onMove))
            .modifier(FilesAlertsB(chmodTarget: $chmodTarget, chmodText: $chmodText, infoFile: $infoFile,
                toolOutput: $toolOutput, previewImage: $previewImage, editing: $editing,
                shareURL: $shareURL, showImporter: $showImporter, onChmod: onChmod, onImport: onImport))
    }
}

struct FilesAlertsA: ViewModifier {
    @Binding var showNewFolder: Bool
    @Binding var showNewFile: Bool
    @Binding var newName: String
    @Binding var renaming: RemoteFile?
    @Binding var renameText: String
    @Binding var deleting: RemoteFile?
    @Binding var copyTarget: RemoteFile?
    @Binding var destText: String
    var onNewFolder: (String) -> Void
    var onNewFile: (String) -> Void
    var onRename: (RemoteFile, String) -> Void
    var onDelete: (RemoteFile) -> Void
    var onCopy: (RemoteFile, String) -> Void
    var onMove: (RemoteFile, String) -> Void
    func body(content: Content) -> some View {
        content
            .alert("Новая папка", isPresented: $showNewFolder) {
                TextField("Имя", text: $newName)
                Button("Создать") { onNewFolder(newName); newName = "" }
                Button("Отмена", role: .cancel) {}
            }
            .alert("Новый файл", isPresented: $showNewFile) {
                TextField("Имя", text: $newName)
                Button("Создать") { onNewFile(newName); newName = "" }
                Button("Отмена", role: .cancel) {}
            }
            .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Имя", text: $renameText)
                Button("Готово") {
                    if let f = renaming { onRename(f, renameText) }
                    renaming = nil
                }
                Button("Отмена", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Удалить \(deleting?.name ?? "")?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Удалить навсегда", role: .destructive) {
                    if let f = deleting { onDelete(f) }
                    deleting = nil
                }
                Button("Отмена", role: .cancel) { deleting = nil }
            }
            .alert("Копировать / переместить", isPresented: Binding(get: { copyTarget != nil }, set: { if !$0 { copyTarget = nil } })) {
                TextField("Путь назначения", text: $destText).textInputAutocapitalization(.never)
                Button("Копировать") {
                    if let f = copyTarget { onCopy(f, destText) }
                    copyTarget = nil
                }
                Button("Переместить") {
                    if let f = copyTarget { onMove(f, destText) }
                    copyTarget = nil
                }
                Button("Отмена", role: .cancel) { copyTarget = nil }
            }
    }
}

struct FilesAlertsB: ViewModifier {
    @Binding var chmodTarget: RemoteFile?
    @Binding var chmodText: String
    @Binding var infoFile: RemoteFile?
    @Binding var toolOutput: String
    @Binding var previewImage: UIImage?
    @Binding var editing: RemoteFile?
    @Binding var shareURL: URL?
    @Binding var showImporter: Bool
    var onChmod: (RemoteFile, String) -> Void
    var onImport: ([URL]) -> Void
    func body(content: Content) -> some View {
        content
            .alert("chmod", isPresented: Binding(get: { chmodTarget != nil }, set: { if !$0 { chmodTarget = nil } })) {
                TextField("644 / 755 / 600", text: $chmodText).keyboardType(.numberPad)
                Button("Применить") {
                    if let f = chmodTarget { onChmod(f, chmodText) }
                    chmodTarget = nil
                }
                Button("Отмена", role: .cancel) { chmodTarget = nil }
            }
            .alert(infoFile?.name ?? "Файл", isPresented: Binding(get: { infoFile != nil }, set: { if !$0 { infoFile = nil } })) {
                Button("Готово", role: .cancel) { infoFile = nil }
            } message: {
                if let f = infoFile {
                    Text("\(f.path)\nРазмер: \(f.sizeText)\nПрава: \(f.permText)\nИзменён: \(f.modified?.formatted() ?? "—")")
                }
            }
            .alert("Результат", isPresented: Binding(get: { !toolOutput.isEmpty }, set: { if !$0 { toolOutput = "" } })) {
                Button("Копировать") { UIPasteboard.general.string = toolOutput }
                Button("Готово", role: .cancel) { toolOutput = "" }
            } message: { Text(String(toolOutput.prefix(1500))) }
            .sheet(isPresented: Binding(get: { previewImage != nil }, set: { if !$0 { previewImage = nil } })) {
                if let img = previewImage {
                    Image(uiImage: img).resizable().scaledToFit().padding()
                }
            }
            .sheet(item: $editing) { f in EditorView(file: f) }
            .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
                ShareSheet(url: item.url)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { onImport(urls) }
            }
    }
}

struct ShareItem: Identifiable { var id: String { url.path }; var url: URL }
struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct EditorView: View {
    @EnvironmentObject var ssh: SSHService
    @Environment(\.dismiss) var dismiss
    var file: RemoteFile
    @State private var text = ""
    @State private var original = ""
    @State private var status = "Загрузка…"
    @State private var search = ""
    @State private var fontSize: Double = 13
    @State private var replaceText = ""
    @State private var loadedHash = 0
    @State private var conflictWarned = false
    @State private var makeBackup = true
    @EnvironmentObject var store: ProfileStore
    var dirty: Bool { text != original }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(status).font(.caption).foregroundStyle(dirty ? .orange : .secondary)
                    Spacer()
                    Text("\(text.components(separatedBy: "\n").count) строк").font(.caption)
                    Button("-") { fontSize = max(10, fontSize - 1) }
                    Button("+") { fontSize = min(22, fontSize + 1) }
                }.padding(8)
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Найти в файле", text: $search).textInputAutocapitalization(.never)
                    if !search.isEmpty {
                        Text("\(text.lowercased().components(separatedBy: search.lowercased()).count - 1)")
                            .font(.caption).foregroundStyle(.cyan)
                    }
                }.padding(.horizontal, 10)
                HStack {
                    Image(systemName: "arrow.2.squarepath")
                    TextField("Заменить на", text: $replaceText).textInputAutocapitalization(.never)
                    Button("Заменить всё") {
                        if !search.isEmpty {
                            text = text.replacingOccurrences(of: search, with: replaceText)
                            status = "Заменено, не сохранено"
                        }
                    }.font(.caption).disabled(search.isEmpty)
                    Toggle("Бэкап .bak", isOn: $makeBackup).font(.caption).fixedSize()
                    Button("JSON") {
                        if let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data),
                           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                           let str = String(data: pretty, encoding: .utf8) {
                            text = str; status = "JSON отформатирован"
                        } else { status = "Не валидный JSON" }
                    }.font(.caption)
                    Button("Trim") {
                        text = text.components(separatedBy: "\n").map {
                            $0.replacingOccurrences(of: "[ \t]+$", with: "", options: .regularExpression)
                        }.joined(separator: "\n")
                        status = "Пробелы в концах строк убраны"
                    }.font(.caption)
                }.padding(.horizontal, 10)
                HStack(spacing: 8) {
                    Button("Сортировать строки") {
                        text = text.components(separatedBy: "\n").sorted().joined(separator: "\n")
                        status = "Строки отсортированы, не сохранено"
                    }.font(.caption)
                    Button("Убрать дубли строк") {
                        var seen = Set<String>()
                        text = text.components(separatedBy: "\n").filter { seen.insert($0).inserted }.joined(separator: "\n")
                        status = "Дубли убраны, не сохранено"
                    }.font(.caption)
                    Button("Копировать всё") { UIPasteboard.general.string = text }.font(.caption)
                    Spacer()
                    Text("\(text.utf8.count) байт").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 10).padding(.bottom, 4)
                HStack(alignment: .top, spacing: 0) {
                    Text((1...max(text.components(separatedBy: "\n").count, 1)).map(String.init).joined(separator: "\n"))
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(.gray)
                        .multilineTextAlignment(.trailing)
                        .padding(.top, 12).padding(.leading, 6)
                        .frame(width: 42, alignment: .trailing)
                    ZStack(alignment: .topLeading) {
                    Text(highlighted)
                        .font(.system(size: fontSize, design: .monospaced))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TextEditor(text: $text)
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(.clear)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(4)
                    }
                }
                .background(Color.black.opacity(0.85))
            }
            .navigationTitle(file.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(dirty ? "Сохранить*" : "Сохранить") { Task { await save() } }
                        .disabled(!dirty)
                }
            }
            .task {
                do {
                    text = try await ssh.readFile(file.path)
                    original = text
                    loadedHash = simpleHash(text)
                    store.addRecent(file.path)
                    status = file.path
                } catch { status = "Ошибка: \(error.localizedDescription)" }
            }
        }
    }
    func save() async {
        status = "Сохранение…"
        do {
            // Conflict check: file changed on server since load
            if !conflictWarned, let remote = try? await ssh.readFile(file.path),
               simpleHash(remote) != loadedHash {
                conflictWarned = true
                status = "⚠️ Файл изменился на сервере! Нажми Сохранить ещё раз, чтобы перезаписать"
                return
            }
            if makeBackup {
                _ = await ssh.execSafe("cp -a \(shellQuote(file.path)) \(shellQuote(file.path + ".bak")) 2>/dev/null; true")
            }
            try await ssh.writeFile(file.path, text: text)
            loadedHash = simpleHash(text)
            conflictWarned = false
            original = text
            status = "Сохранено на сервер"
        } catch { status = "Ошибка: \(error.localizedDescription)" }
    }
    var highlighted: AttributedString {
        var result = AttributedString(text.isEmpty ? " " : text)
        result.foregroundColor = .white
        let keywords = ["func","class","struct","import","return","if","else","for","while","def","print",
                        "public","private","static","void","int","string","var","let","const","async","await",
                        "try","catch","throw","new","using","namespace","include","SELECT","FROM","WHERE"]
        for kw in keywords {
            var searchRange = result.startIndex..<result.endIndex
            while let r = result[searchRange].range(of: kw) {
                result[r].foregroundColor = .cyan
                searchRange = r.upperBound..<result.endIndex
            }
        }
        highlightExtra(&result, text: text)
        return result
    }
}
