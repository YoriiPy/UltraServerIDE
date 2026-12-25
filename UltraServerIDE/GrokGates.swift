import Foundation
import CryptoKit

// Принципы аудита Grok 25.12.2026, перенесённые по смыслу в серверную IDE.
enum GateState: String, Codable { case reserved, sending, sent, failed, needsHuman }

struct OperationGate {
    private(set) var states: [String: GateState] = [:]
    mutating func reserve(_ key: String) -> Bool {
        guard states[key] == nil else { return false }
        states[key] = .reserved; return true
    }
    mutating func beginSending(_ key: String) -> Bool {
        guard states[key] == .reserved else { return false }
        states[key] = .sending; return true
    }
    mutating func finish(_ key: String, provedOK: Bool, definiteReject: Bool) {
        guard states[key] == .sending else { return }
        states[key] = provedOK ? .sent : (definiteReject ? .failed : .needsHuman)
    }
    mutating func recoverAfterRestart() {
        for (k, v) in states where v == .sending || v == .reserved { states[k] = .needsHuman }
    }
}

enum GrokGates {
    static func confirmAllowed(createdAt: Int64, now: Int64, ttl: Int64 = 300) -> Bool {
        now >= createdAt && now < createdAt + ttl
    }
    static func diskOK(freeBytes: Int64, fileBytes: Int64) -> Bool {
        freeBytes >= fileBytes * 2 + 1_073_741_824
    }
    static func canonicalHash(_ rows: [(id: String, status: String, amount: Int64)]) -> String {
        let text = rows.sorted { $0.id < $1.id }
            .map { "\($0.id)|\($0.status)|\($0.amount)\n" }.joined()
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    // Маскирует секреты в любом выводе: argv процессов (ps aux), логи, терминал.
    // Формы: --api-hash=VALUE, --api-hash VALUE, token=VALUE, Authorization: VALUE,
    // Bearer VALUE, plk_..., токен бота 123456:ABC..., длинные hex после api-id/hash.
    static func redact(_ text: String) -> String {
        var out = text
        let patterns: [(String, String)] = [
            (#"(?i)(--?(?:api[-_]?hash|api[-_]?id|api[-_]?key|access[-_]?token|auth[-_]?token|token|password|passwd|secret|private[-_]?key)\s*[=:]\s*)\S+"#, "$1***"),
            (#"(?i)(--?(?:api[-_]?hash|api[-_]?id|api[-_]?key|access[-_]?token|auth[-_]?token|token|password|passwd|secret)\s+)\S+"#, "$1***"),
            (#"(?i)\b(password|passwd|token|secret|api[-_]?hash|api[-_]?key)\s*[=:]\s*\S+"#, "$1=***"),
            (#"(?i)(Authorization:\s*(?:Bearer\s+)?)\S+"#, "$1***"),
            (#"(?i)(Cookie:\s*)\S+"#, "$1***"),
            (#"\bBearer\s+[A-Za-z0-9._~+/=-]{8,}"#, "Bearer ***"),
            (#"\bplk_[A-Za-z0-9._-]+"#, "plk_***"),
            (#"\b\d{6,}:[A-Za-z0-9_-]{30,}\b"#, "***bot-token***"),
            (#"(?i)(--?(?:hash|key)\s*[=:]\s*)[0-9a-f]{16,}"#, "$1***"),
        ]
        for (pattern, template) in patterns {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }
    // Кто реально сидит в swap: парсинг вывода
    // grep VmSwap /proc/*/status, строки вида "/proc/123/status:VmSwap: 297248 kB"
    static func parseVmSwap(_ text: String) -> [(pid: Int, swapMB: Double)] {
        var out: [(Int, Double)] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":")
            guard parts.count >= 3, parts[1].contains("VmSwap") else { continue }
            let pid = Int(parts[0].split(separator: "/").dropFirst().first ?? "") ?? 0
            let kb = Double(parts[2].split(separator: " ").first ?? "") ?? 0
            if pid > 0 && kb > 0 { out.append((pid, kb / 1024)) }
        }
        return out.sorted { $0.1 > $1.1 }
    }
    static let vmSwapCommand = "grep VmSwap /proc/[0-9]*/status 2>/dev/null | sort -t: -k3 -rn | head -20"
}
