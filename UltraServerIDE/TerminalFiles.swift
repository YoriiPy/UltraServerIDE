import SwiftUI
import UniformTypeIdentifiers

struct TerminalView: View {
    @EnvironmentObject var ssh: SSHService
    @EnvironmentObject var store: ProfileStore
    @State private var input = ""
    @State private var ctrl = false
    let quick = ["ls -la", "htop", "df -h", "free -h", "docker ps", "systemctl --failed", "journalctl -n 50 --no-pager", "git status"]
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(ssh.terminalText.isEmpty ? "Подключи сервер и пиши команды. PTY живой: htop, vim и долгие процессы работают." : ssh.terminalText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.green.opacity(0.95))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(10)
                            .id("bottom")
                    }
                    .background(Color.black.opacity(0.85))
                    .onChange(of: ssh.terminalText) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quick, id: \.self) { q in
                            Button(q) { send(q + "\n") }.buttonStyle(.bordered).font(.caption)
                        }
                        ForEach(store.history.prefix(10), id: \.self) { h in
                            Button(h) { input = h }.buttonStyle(.bordered).font(.caption)
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 6)
                }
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
                }.padding(.horizontal, 8)
                HStack {
                    TextField("Команда", text: $input)
                        .font(.system(.body, design: .monospaced))
                        .autocapitalization(.none).autocorrectionDisabled()
                        .onSubmit { submit() }
                    Button("Очистить") { ssh.terminalText = "" }.font(.caption)
                    Button { submit() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                }.padding(10)
            }
            .navigationTitle("Терминал")
        }
    }
    func key(_ t: String, _ act: @escaping () -> Void) -> some View {
        Button(t, action: act).buttonStyle(.bordered).font(.caption.bold())
    }
    func send(_ s: String) {
        store.addHistory(s.trimmingCharacters(in: .newlines))
        ssh.sendTerminal(s)
    }
    func submit() {
        guard !input.isEmpty else { return }
        if ctrl, let ch = input.first, ch.isLetter {
            ssh.sendBytes([UInt8(ch.uppercased().unicodeScalars.first!.value - 64)])
            ctrl = false; input = ""; return
        }
        send(input + "\n")
        input = ""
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
    var shown: [RemoteFile] {
        files.filter { (showHidden || !$0.name.hasPrefix(".")) &&
            (search.isEmpty || $0.name.lowercased().contains(search.lowercased())) }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Button { go(parentPath(path)) } label: { Image(systemName: "arrow.up") }
                    Button { Task { go(await ssh.homePath()) } } label: { Image(systemName: "house") }
                    Text(path).font(.system(.caption, design: .monospaced)).lineLimit(1)
                    Spacer()
                    if loading { ProgressView() }
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                }.padding(10)
                if !ssh.transferText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ssh.transferText).font(.caption)
                        ProgressView(value: ssh.transferProgress)
                    }.padding(.horizontal, 10)
                }
                if !error.isEmpty {
                    Text(error).foregroundStyle(.red).font(.caption).padding(8)
                }
                List(shown) { f in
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
                        Button("Переименовать") { renaming = f; renameText = f.name }
                        Button("Копировать путь") { UIPasteboard.general.string = f.path }
                        Button("В избранное") {
                            if !store.favorites.contains(f.path) { store.favorites.append(f.path); store.save() }
                        }
                        Button("Удалить", role: .destructive) { deleting = f }
                    }
                }
                .searchable(text: $search, prompt: "Поиск в папке")
            }
            .navigationTitle("Файлы")
            .toolbar {
                Menu {
                    Button("Новая папка") { showNewFolder = true }
                    Button("Новый файл") { showNewFile = true }
                    Button("Загрузить с iPhone") { showImporter = true }
                    Toggle("Скрытые файлы", isOn: $showHidden)
                    ForEach(store.favorites, id: \.self) { fav in
                        Button(fav) { go(fav) }
                    }
                } label: { Image(systemName: "plus.circle") }
            }
            .task {
                if ssh.connected {
                    path = ssh.profile?.startPath == "~" || ssh.profile?.startPath.isEmpty == true
                        ? await ssh.homePath() : (ssh.profile?.startPath ?? "/root")
                    await load()
                }
            }
            .alert("Новая папка", isPresented: $showNewFolder) {
                TextField("Имя", text: $newName)
                Button("Создать") { Task { try? await ssh.mkdir(joinPath(path, newName)); newName = ""; await load() } }
                Button("Отмена", role: .cancel) {}
            }
            .alert("Новый файл", isPresented: $showNewFile) {
                TextField("Имя", text: $newName)
                Button("Создать") { Task { try? await ssh.writeFile(joinPath(path, newName), text: ""); newName = ""; await load() } }
                Button("Отмена", role: .cancel) {}
            }
            .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Имя", text: $renameText)
                Button("Готово") {
                    if let f = renaming {
                        Task { try? await ssh.rename(f.path, to: joinPath(parentPath(f.path), renameText)); await load() }
                    }
                    renaming = nil
                }
                Button("Отмена", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Удалить \(deleting?.name ?? "")?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Удалить навсегда", role: .destructive) {
                    if let f = deleting { Task { try? await ssh.delete(f); await load() } }
                    deleting = nil
                }
                Button("Отмена", role: .cancel) { deleting = nil }
            }
            .sheet(item: $editing) { f in EditorView(file: f) }
            .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
                ShareSheet(url: item.url)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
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
            }
        }
    }
    func go(_ p: String) { path = p; Task { await load() } }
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
                    TextField("Найти в файле", text: $search).autocapitalization(.none)
                    if !search.isEmpty {
                        Text("\(text.lowercased().components(separatedBy: search.lowercased()).count - 1)")
                            .font(.caption).foregroundStyle(.cyan)
                    }
                }.padding(.horizontal, 10)
                ZStack(alignment: .topLeading) {
                    Text(highlighted)
                        .font(.system(size: fontSize, design: .monospaced))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TextEditor(text: $text)
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(.clear)
                        .scrollContentBackground(.hidden)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        .padding(4)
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
                    status = file.path
                } catch { status = "Ошибка: \(error.localizedDescription)" }
            }
        }
    }
    func save() async {
        status = "Сохранение…"
        do {
            try await ssh.writeFile(file.path, text: text)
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
        return result
    }
}
