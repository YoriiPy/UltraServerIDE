import SwiftUI
import Crypto

// Ed25519 key generation with OpenSSH private key encoding, on-device.
enum SSHKeyGen {
    static func sshString(_ data: Data) -> Data {
        var out = Data()
        var len = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(data)
        return out
    }
    static func generate(comment: String) -> (privateKey: String, publicKey: String) {
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation
        let seed = key.rawRepresentation
        let type = Data("ssh-ed25519".utf8)
        let publicBlob = sshString(type) + sshString(pub)
        let publicLine = "ssh-ed25519 \(publicBlob.base64EncodedString()) \(comment)"

        var privateBlock = Data()
        let check = UInt32.random(in: 0...UInt32.max).bigEndian
        withUnsafeBytes(of: check) { privateBlock.append(contentsOf: $0) }
        withUnsafeBytes(of: check) { privateBlock.append(contentsOf: $0) }
        privateBlock += sshString(type)
        privateBlock += sshString(pub)
        privateBlock += sshString(seed + pub)
        privateBlock += sshString(Data(comment.utf8))
        var pad: UInt8 = 1
        while privateBlock.count % 8 != 0 {
            privateBlock.append(pad)
            pad += 1
        }
        var blob = Data("openssh-key-v1\0".utf8)
        blob += sshString(Data("none".utf8))
        blob += sshString(Data("none".utf8))
        blob += sshString(Data())
        var one = UInt32(1).bigEndian
        withUnsafeBytes(of: &one) { blob.append(contentsOf: $0) }
        blob += sshString(publicBlob)
        blob += sshString(privateBlock)
        let b64 = blob.base64EncodedString()
        var lines: [String] = []
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let end = b64.index(idx, offsetBy: 70, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append(String(b64[idx..<end]))
            idx = end
        }
        let privatePEM = "-----BEGIN OPENSSH PRIVATE KEY-----\n"
            + lines.joined(separator: "\n")
            + "\n-----END OPENSSH PRIVATE KEY-----\n"
        return (privatePEM, publicLine)
    }
}

struct KeyGenView: View {
    @EnvironmentObject var store: ProfileStore
    @State private var comment = "ultra-server-ide"
    @State private var privateKey = ""
    @State private var publicKey = ""
    @State private var selectedProfile: UUID?
    @State private var status = ""
    var body: some View {
        Form {
            Section("Новый Ed25519 ключ") {
                TextField("Комментарий", text: $comment).textInputAutocapitalization(.never)
                Button("Сгенерировать на телефоне") {
                    let pair = SSHKeyGen.generate(comment: comment)
                    privateKey = pair.privateKey
                    publicKey = pair.publicKey
                    status = "Ключ создан локально, никуда не отправлялся"
                }.buttonStyle(.borderedProminent)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.cyan) }
            }
            if !publicKey.isEmpty {
                Section("Публичный ключ в authorized_keys сервера") {
                    Text(publicKey).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                    Button("Копировать публичный") { UIPasteboard.general.string = publicKey }
                    Text("На сервере: echo 'ключ' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Приватный ключ") {
                    Text("Сохрани в профиль ниже, в Keychain. Не отправляй никому.")
                        .font(.caption).foregroundStyle(.orange)
                    Picker("Профиль", selection: $selectedProfile) {
                        Text("Выбери сервер").tag(UUID?.none)
                        ForEach(store.profiles) { p in
                            Text(p.name).tag(UUID?.some(p.id))
                        }
                    }
                    Button("Сохранить в профиль и включить вход по ключу") {
                        if let id = selectedProfile,
                           var p = store.profiles.first(where: { $0.id == id }) {
                            p.authKind = "key"
                            store.upsert(p, secret: privateKey)
                            status = "Сохранено в Keychain профиля \(p.name)"
                        }
                    }.disabled(selectedProfile == nil)
                    Button("Копировать приватный") { UIPasteboard.general.string = privateKey }
                }
            }
        }
        .navigationTitle("SSH ключ")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct SSHConfigImportView: View {
    @EnvironmentObject var store: ProfileStore
    @State private var text = ""
    @State private var status = ""
    var body: some View {
        Form {
            Section("Вставь ~/.ssh/config") {
                TextEditor(text: $text).frame(height: 180)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Импортировать Host блоки") {
                    let imported = Self.parse(text)
                    var added = 0
                    for p in imported where !store.profiles.contains(where: { $0.host == p.host && $0.username == p.username }) {
                        store.profiles.append(p); added += 1
                    }
                    store.save()
                    status = "Добавлено серверов: \(added). Пароль/ключ введи в профиле."
                }.buttonStyle(.borderedProminent)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.cyan) }
            }
        }
        .navigationTitle("Импорт SSH config")
            .navigationBarTitleDisplayMode(.inline)
    }
    static func parse(_ text: String) -> [ServerProfile] {
        var result: [ServerProfile] = []
        var name = "", host = "", user = "root", port = 22
        func flush() {
            if !host.isEmpty {
                result.append(ServerProfile(name: name.isEmpty ? host : name, host: host,
                                            port: port, username: user))
            }
            name = ""; host = ""; user = "root"; port = 22
        }
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "host":
                flush()
                name = parts[1]
            case "hostname": host = parts[1]
            case "user": user = parts[1]
            case "port": port = Int(parts[1]) ?? 22
            default: break
            }
        }
        flush()
        return result
    }
}
