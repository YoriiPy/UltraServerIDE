import Foundation
import Security
import LocalAuthentication

struct ServerProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var username: String
    var authKind: String = "password" // password | key
    var startPath: String = "~"
    var projectPath: String = ""
    var lastConnected: Date?
}

struct RemoteFile: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
    var size: UInt64
    var permissions: UInt32
    var modified: Date?
    var sizeText: String {
        if isDirectory { return "папка" }
        let f = ByteCountFormatter(); f.countStyle = .file
        return f.string(fromByteCount: Int64(size))
    }
    var permText: String { String(permissions & 0o777, radix: 8) }
}

enum Keychain {
    static func set(_ value: String, key: String) {
        let data = Data(value.utf8)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecAttrService as String: "com.gasan.ultraserveride"]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecAttrService as String: "com.gasan.ultraserveride",
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(_ key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecAttrService as String: "com.gasan.ultraserveride"]
        SecItemDelete(q as CFDictionary)
    }
    static func unlock() async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return true }
        return await withCheckedContinuation { cont in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Доступ к серверам") { ok, _ in
                cont.resume(returning: ok)
            }
        }
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    @Published var profiles: [ServerProfile] = []
    @Published var favorites: [String] = []
    @Published var history: [String] = []
    @Published var projects: [String] = []
    @Published var customCommands: [String] = []
    @Published var recentFiles: [String] = []
    private let defaults = UserDefaults.standard
    init() { load() }
    func load() {
        if let d = defaults.data(forKey: "profiles"),
           let v = try? JSONDecoder().decode([ServerProfile].self, from: d) { profiles = v }
        favorites = defaults.stringArray(forKey: "favorites") ?? []
        history = defaults.stringArray(forKey: "history") ?? []
        projects = defaults.stringArray(forKey: "projects") ?? []
        customCommands = defaults.stringArray(forKey: "customCommands") ?? []
        recentFiles = defaults.stringArray(forKey: "recentFiles") ?? []
    }
    func save() {
        if let d = try? JSONEncoder().encode(profiles) { defaults.set(d, forKey: "profiles") }
        defaults.set(favorites, forKey: "favorites")
        defaults.set(history, forKey: "history")
        defaults.set(projects, forKey: "projects")
        defaults.set(customCommands, forKey: "customCommands")
        defaults.set(recentFiles, forKey: "recentFiles")
    }
    func upsert(_ p: ServerProfile, secret: String) {
        if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p } else { profiles.append(p) }
        if !secret.isEmpty { Keychain.set(secret, key: p.id.uuidString) }
        save()
    }
    func delete(_ p: ServerProfile) {
        profiles.removeAll { $0.id == p.id }
        Keychain.delete(p.id.uuidString)
        save()
    }
    func addRecent(_ path: String) {
        recentFiles.removeAll { $0 == path }
        recentFiles.insert(path, at: 0)
        if recentFiles.count > 30 { recentFiles = Array(recentFiles.prefix(30)) }
        save()
    }
    func addHistory(_ cmd: String) {
        let c = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        history.removeAll { $0 == c }
        history.insert(c, at: 0)
        if history.count > 200 { history = Array(history.prefix(200)) }
        save()
    }
}

func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
func joinPath(_ base: String, _ name: String) -> String {
    if base == "/" { return "/" + name }
    return base.hasSuffix("/") ? base + name : base + "/" + name
}
func parentPath(_ p: String) -> String {
    var s = p
    if s.count > 1 && s.hasSuffix("/") { s.removeLast() }
    guard let i = s.lastIndex(of: "/"), i != s.startIndex else { return "/" }
    return String(s[..<i])
}
func stripANSI(_ s: String) -> String {
    var out = ""
    var i = s.startIndex
    while i < s.endIndex {
        if s[i] == "\u{1B}" {
            var j = s.index(after: i)
            if j < s.endIndex && s[j] == "[" {
                j = s.index(after: j)
                while j < s.endIndex && !(s[j].isLetter) { j = s.index(after: j) }
                if j < s.endIndex { j = s.index(after: j) }
                i = j; continue
            }
            if j < s.endIndex && s[j] == "]" {
                while j < s.endIndex && s[j] != "\u{07}" { j = s.index(after: j) }
                if j < s.endIndex { j = s.index(after: j) }
                i = j; continue
            }
        }
        if s[i] != "\r" { out.append(s[i]) }
        i = s.index(after: i)
    }
    return out
}
