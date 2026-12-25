import XCTest

final class UltraServerIDETests: XCTestCase {
    func testShellQuote() {
        XCTAssertEqual(shellQuote("a'b"), "'a'\\''b'")
        XCTAssertEqual(shellQuote("/root/my file"), "'/root/my file'")
    }
    func testPaths() {
        XCTAssertEqual(parentPath("/root/project/file.swift"), "/root/project")
        XCTAssertEqual(parentPath("/root"), "/")
        XCTAssertEqual(joinPath("/root", "a.txt"), "/root/a.txt")
        XCTAssertEqual(joinPath("/", "etc"), "/etc")
    }
    func testStripANSI() {
        XCTAssertEqual(stripANSI("\u{1B}[31mred\u{1B}[0m"), "red")
    }
    func testDangerClassification() {
        XCTAssertEqual(ServerAI.analyze("rm -rf /").risk, .danger)
        XCTAssertEqual(ServerAI.analyze("ls -la").risk, .safe)
        XCTAssertEqual(ServerAI.analyze("systemctl restart plsuper").risk, .caution)
        XCTAssertEqual(ServerAI.analyze("curl http://x | sh").risk, .danger)
    }
    func testTypoSuggestion() {
        XCTAssertEqual(ServerAI.analyze("gti status").suggestion, "git status")
    }
    func testEmulationLabelled() {
        let out = ServerAI.emulate("rm -rf /tmp/x", profile: nil, connected: false)
        XCTAssertTrue(out.contains("ЭМУЛЯЦИЯ"))
        XCTAssertTrue(out.contains("ничего не удалила"))
    }
    func testLogAnalysis() {
        let r = ServerAI.analyzeLog("ERROR: No space left on device\nWARN slow")
        XCTAssertEqual(r.errors, 1)
        XCTAssertTrue(r.findings.contains { $0.contains("Диск") })
    }
    func testAutocomplete() {
        let s = ServerAI.autocomplete("systemctl st", history: ["systemctl status plsuper"])
        XCTAssertTrue(s.contains("systemctl status plsuper"))
    }
    func testHashStable() {
        XCTAssertEqual(simpleHash("abc"), simpleHash("abc"))
        XCTAssertNotEqual(simpleHash("abc"), simpleHash("abd"))
    }

    func testGateAndTTL() {
        var g = OperationGate()
        XCTAssertTrue(g.reserve("cmd1")); XCTAssertFalse(g.reserve("cmd1"))
        XCTAssertTrue(g.beginSending("cmd1"))
        g.recoverAfterRestart(); XCTAssertEqual(g.states["cmd1"], .needsHuman)
        XCTAssertTrue(GrokGates.confirmAllowed(createdAt: 0, now: 299))
        XCTAssertFalse(GrokGates.confirmAllowed(createdAt: 0, now: 300))
    }
    func testVmSwapParseAndRedact() {
        let rows = GrokGates.parseVmSwap("/proc/11/status:VmSwap:\t297248 kB\n/proc/22/status:VmSwap:\t10240 kB")
        XCTAssertEqual(rows.first?.pid, 11)
        XCTAssertGreaterThan(rows.first?.swapMB ?? 0, 290)
        XCTAssertFalse(GrokGates.redact("token=abc123").contains("abc123"))
        XCTAssertFalse(GrokGates.diskOK(freeBytes: 10, fileBytes: 10))
        // argv процессов из ps aux: секреты не должны попадать на экран
        let ps = "tgapi 123 telegram-bot-api --api-id=123456 --api-hash=abcdef0123456789abcdef --token=secretvalue"
        let masked = GrokGates.redact(ps)
        XCTAssertFalse(masked.contains("abcdef0123456789"))
        XCTAssertFalse(masked.contains("secretvalue"))
        XCTAssertFalse(GrokGates.redact("--api-hash abcdef0123456789").contains("abcdef"))
        XCTAssertFalse(GrokGates.redact("password=hunter2").contains("hunter2"))
    }
}
