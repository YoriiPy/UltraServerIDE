import XCTest
@testable import UltraServerIDE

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
}
