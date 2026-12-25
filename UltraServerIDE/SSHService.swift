import Foundation
import Citadel
import NIOCore
import NIOSSH
import Crypto

struct HostKeyChangedError: Error {}

// TOFU host-key pinning: first connect remembers the key, later mismatch fails.
final class TOFUHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let pinKey: String
    init(host: String, port: Int) { pinKey = "hostkey:\(host):\(port)" }
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fingerprint = String(describing: hostKey)
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: pinKey) {
            if saved == fingerprint {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyChangedError())
            }
        } else {
            defaults.set(fingerprint, forKey: pinKey)
            validationCompletePromise.succeed(())
        }
    }
    static func resetAllPins() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("hostkey:") {
            defaults.removeObject(forKey: key)
        }
    }
}

@MainActor
final class SSHService: ObservableObject {
    @Published var connected = false
    @Published var connecting = false
    @Published var status = "Не подключено"
    @Published var profile: ServerProfile?
    @Published var latencyMs: Int?
    @Published var terminalText = ""
    @Published var ptyReady = false
    @Published var terminalStatus = "PTY не запущен"
    @Published var transferText = ""
    @Published var transferProgress: Double = 0

    private var client: SSHClient?
    private var sftp: SFTPClient?
    private var ptyTask: Task<Void, Never>?
    private var ptyWriter: (@Sendable (ByteBuffer) async throws -> Void)?
    private var pendingInput: [String] = []

    func connect(_ p: ServerProfile) async {
        disconnect()
        connecting = true
        status = "Подключение к \(p.host)…"
        let secret = Keychain.get(p.id.uuidString) ?? ""
        let start = Date()
        do {
            let method: SSHAuthenticationMethod
            if p.authKind == "key" {
                if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: secret) {
                    method = .ed25519(username: p.username, privateKey: key)
                } else if let key = try? Insecure.RSA.PrivateKey(sshRsa: secret) {
                    method = .rsa(username: p.username, privateKey: key)
                } else {
                    throw NSError(domain: "UltraServer", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Ключ не распознан. Поддерживаются OpenSSH Ed25519 и RSA без passphrase."])
                }
            } else {
                method = .passwordBased(username: p.username, password: secret)
            }
            var settings = SSHClientSettings(
                host: p.host,
                port: p.port,
                authenticationMethod: { method },
                hostKeyValidator: .custom(TOFUHostKeyValidator(host: p.host, port: p.port))
            )
            settings.connectTimeout = .seconds(15)
            let c = try await SSHClient.connect(to: settings)
            client = c
            sftp = try? await c.openSFTP()
            profile = p
            connected = true
            latencyMs = Int(Date().timeIntervalSince(start) * 1000)
            status = "Подключено · \(p.username)@\(p.host)"
            terminalText = "[подключение PTY…]\n"
            terminalStatus = "PTY подключается…"
            startPTY()
        } catch {
            status = error is HostKeyChangedError ? "⚠️ Host key изменился! Возможна подмена сервера. Сброс пинов в Настройках, если сервер правда новый." : "Ошибка: \(error.localizedDescription)"
            connected = false
        }
        connecting = false
    }

    func disconnect() {
        ptyTask?.cancel(); ptyTask = nil
        ptyWriter = nil; ptyReady = false; pendingInput = []
        terminalStatus = "PTY не запущен"
        let c = client; let s = sftp
        client = nil; sftp = nil
        connected = false
        status = "Не подключено"
        Task {
            try? await s?.close()
            try? await c?.close()
        }
    }

    func reconnect() async {
        guard let p = profile else { status = "Нет профиля для переподключения"; return }
        await connect(p)
    }
    func ping() async {
        guard connected else { return }
        let start = Date()
        _ = await execSafe("true")
        latencyMs = Int(Date().timeIntervalSince(start) * 1000)
    }
    func copy(_ from: String, to: String) async throws {
        _ = try await exec("cp -a \(shellQuote(from)) \(shellQuote(to))")
    }
    func move(_ from: String, to: String) async throws {
        _ = try await exec("mv \(shellQuote(from)) \(shellQuote(to))")
    }
    func chmod(_ path: String, mode: String) async throws {
        _ = try await exec("chmod \(shellQuote(mode)) \(shellQuote(path))")
    }
    func exec(_ command: String) async throws -> String {
        guard let client else { throw NSError(domain: "UltraServer", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Нет подключения"]) }
        let buf = try await client.executeCommand(command, mergeStreams: true)
        return GrokGates.redact(stripANSI(String(buffer: buf)))
    }
    func execSafe(_ command: String) async -> String {
        do { return try await exec(command) }
        catch { return "Ошибка: \(error.localizedDescription)" }
    }

    // MARK: PTY terminal
    private func startPTY() {
        guard let client else { return }
        ptyTask?.cancel()
        ptyTask = Task { [weak self] in
            do {
                try await client.withPTY(
                    SSHChannelRequestEvent.PseudoTerminalRequest(
                        wantReply: true, term: "xterm-256color",
                        terminalCharacterWidth: 100, terminalRowHeight: 40,
                        terminalPixelWidth: 0, terminalPixelHeight: 0,
                        terminalModes: .init([.ECHO: 1]))
                ) { inbound, outbound in
                    await MainActor.run {
                        guard let self else { return }
                        self.ptyWriter = { buf in try await outbound.write(buf) }
                        self.ptyReady = true
                        self.terminalStatus = "PTY живой"
                        let queued = self.pendingInput; self.pendingInput = []
                        // Пустой Enter будит prompt, очередь команд уходит следом.
                        self.sendTerminal("\n")
                        for q in queued { self.sendTerminal(q) }
                        self.startPTYWatchdog()
                    }
                    for try await chunk in inbound {
                        let buffer: ByteBuffer
                        switch chunk {
                        case .stdout(let b): buffer = b
                        case .stderr(let b): buffer = b
                        }
                        let text = String(buffer: buffer)
                        await MainActor.run {
                            guard let self else { return }
                            self.terminalText += GrokGates.redact(text)
                            if self.terminalText.count > 120_000 {
                                self.terminalText = String(self.terminalText.suffix(80_000))
                            }
                        }
                    }
                }
            } catch {
                await MainActor.run { self?.terminalText += "\n[терминал закрыт: \(error.localizedDescription)]\n" }
            }
            await MainActor.run { self?.ptyWriter = nil; self?.ptyReady = false; self?.terminalStatus = "PTY закрыт" }
        }
    }
    // Если prompt не пришёл за 2.5 с — видимая проверка echo/pwd, чтобы экран не был чёрным.
    private func startPTYWatchdog() {
        let before = terminalText.count
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await MainActor.run {
                guard let self, self.ptyReady else { return }
                let visible = stripANSI(self.terminalText)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if visible.count <= 20 || self.terminalText.count <= before + 2 {
                    self.terminalStatus = "PTY живой, prompt молчал — проверка echo"
                    self.sendTerminal("echo ULTRA-READY; pwd; whoami\n")
                }
            }
        }
    }
    func restartPTY() {
        guard connected else { terminalText += "\n[сначала подключи сервер]\n"; return }
        ptyTask?.cancel(); ptyWriter = nil; ptyReady = false
        terminalText += "\n[перезапуск PTY…]\n"
        terminalStatus = "PTY подключается…"
        startPTY()
    }
    func sendTerminal(_ text: String) {
        guard let w = ptyWriter else {
            if connected { pendingInput.append(text); terminalStatus = "PTY подключается, команда в очереди" }
            else { terminalText += "\n[нет подключения]\n" }
            return
        }
        Task { try? await w(ByteBuffer(string: text)) }
    }
    func sendBytes(_ bytes: [UInt8]) {
        guard let w = ptyWriter else {
            if connected { pendingInput.append(String(bytes: bytes, encoding: .utf8) ?? "") }
            return
        }
        Task { try? await w(ByteBuffer(bytes: bytes)) }
    }

    // MARK: SFTP files
    func homePath() async -> String {
        if let sftp, let p = try? await sftp.getRealPath(atPath: ".") { return p }
        let out = await execSafe("pwd")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func list(_ path: String) async throws -> [RemoteFile] {
        guard let sftp else { throw NSError(domain: "UltraServer", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "SFTP недоступен"]) }
        let groups = try await sftp.listDirectory(atPath: path)
        var files: [RemoteFile] = []
        for g in groups {
            for c in g.components {
                if c.filename == "." || c.filename == ".." { continue }
                let perm = c.attributes.permissions ?? 0
                let isDir = (perm & 0o170000) == 0o040000
                files.append(RemoteFile(
                    name: c.filename,
                    path: joinPath(path, c.filename),
                    isDirectory: isDir,
                    size: c.attributes.size ?? 0,
                    permissions: perm,
                    modified: c.attributes.accessModificationTime?.modificationTime))
            }
        }
        return files.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.lowercased() < $1.name.lowercased()
        }
    }
    func readFile(_ path: String) async throws -> String {
        guard let sftp else { throw NSError(domain: "UltraServer", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "SFTP недоступен"]) }
        let buf = try await sftp.withFile(filePath: path, flags: .read) { try await $0.readAll() }
        return String(buffer: buf)
    }
    func writeFile(_ path: String, text: String) async throws {
        // Atomic: write temp then rename over SSH exec
        let tmp = path + ".ultra-tmp"
        guard let sftp else { throw NSError(domain: "UltraServer", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "SFTP недоступен"]) }
        try await sftp.withFile(filePath: tmp, flags: [.write, .forceCreate]) { file in
            try await file.write(ByteBuffer(string: text), at: 0)
        }
        _ = try await exec("mv -f \(shellQuote(tmp)) \(shellQuote(path))")
    }
    func mkdir(_ path: String) async throws {
        guard let sftp else { return }
        try await sftp.createDirectory(atPath: path)
    }
    func rename(_ from: String, to: String) async throws {
        guard let sftp else { return }
        try await sftp.rename(at: from, to: to)
    }
    func delete(_ file: RemoteFile) async throws {
        _ = try await exec(file.isDirectory
            ? "rm -rf \(shellQuote(file.path))"
            : "rm -f \(shellQuote(file.path))")
    }
    func download(_ file: RemoteFile) async throws -> URL {
        guard let sftp else { throw NSError(domain: "UltraServer", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "SFTP недоступен"]) }
        transferText = "Скачивание \(file.name)…"; transferProgress = 0
        let started = Date()
        let data: Data = try await sftp.withFile(filePath: file.path, flags: .read) { handle in
            var collected = Data()
            var offset: UInt64 = 0
            let chunk: UInt32 = 256 * 1024
            while true {
                let buf = try await handle.read(from: offset, length: chunk)
                let bytes = Data(buf.readableBytesView)
                if bytes.isEmpty { break }
                collected.append(bytes)
                offset += UInt64(bytes.count)
                let total = max(Double(file.size), Double(collected.count), 1)
                let elapsed = max(Date().timeIntervalSince(started), 0.01)
                let speed = Double(collected.count) / elapsed / 1_048_576
                await MainActor.run {
                    self.transferProgress = min(Double(collected.count) / total, 1)
                    self.transferText = "Скачивание \(file.name) · \(String(format: "%.1f", speed)) МБ/с"
                }
                if bytes.count < Int(chunk) { break }
            }
            return collected
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name)
        try data.write(to: url)
        transferProgress = 1
        transferText = "Скачано \(file.name) · \(data.count) байт"
        return url
    }
    func upload(data: Data, name: String, toDir: String) async throws {
        guard let sftp else { throw NSError(domain: "UltraServer", code: 3,
            userInfo: [NSLocalizedDescriptionKey: "SFTP недоступен"]) }
        transferText = "Загрузка \(name)…"; transferProgress = 0
        let uploadStarted = Date()
        let path = joinPath(toDir, name)
        let chunk = 256 * 1024
        try await sftp.withFile(filePath: path, flags: [.write, .forceCreate]) { file in
            var offset = 0
            while offset < data.count {
                let end = min(offset + chunk, data.count)
                try await file.write(ByteBuffer(bytes: [UInt8](data[offset..<end])), at: UInt64(offset))
                offset = end
                let p = Double(offset) / Double(max(data.count, 1))
                let elapsed = max(Date().timeIntervalSince(uploadStarted), 0.01)
                let speed = Double(offset) / elapsed / 1_048_576
                await MainActor.run {
                    self.transferProgress = p
                    self.transferText = "Загрузка \(name) · \(String(format: "%.1f", speed)) МБ/с"
                }
            }
        }
        transferProgress = 1
        transferText = "Загружено \(name)"
    }
}
