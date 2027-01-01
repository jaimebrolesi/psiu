import Foundation
import Testing
@testable import PsiuCore

/// Event sequences recorded from Claude Code 2.1.358.
@Suite("Turns that end without Stop, and subagents after it")
struct TurnEndTests {
    func states(_ events: [[String: Any]]) -> [String?] {
        var rec: SessionRecord?
        return events.enumerated().map { i, e in
            var e = e
            e["session_id"] = "s1"
            if case .write(_, let r) = applyHookEvent(e, to: rec, now: 1000 + Double(i), terminal: noTerminal) { rec = r }
            return rec?.state
        }
    }

    @Test func escEndsTheTurnRightAway() {
        #expect(states([
            ["hook_event_name": "UserPromptSubmit", "prompt": "write an essay"],
            ["hook_event_name": "Interrupt", "source": "user", "reason": "stop"],
        ]) == ["running", "idle"])
    }

    @Test func escOnAPermissionOrAQuestionEndsTheWait() {
        #expect(states([
            ["hook_event_name": "UserPromptSubmit", "prompt": "ask me"],
            ["hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion"],
            ["hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion"],
            ["hook_event_name": "Interrupt", "source": "user", "reason": "permission_denied"],
        ]) == ["running", "running", "awaiting", "idle"])
    }

    @Test func aSubagentStillWaitingKeepsTheSessionYellow() {
        #expect(states([
            ["hook_event_name": "UserPromptSubmit", "prompt": "x"],
            ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "agent_id": "A"],
            ["hook_event_name": "Interrupt", "source": "user", "reason": "stop"],
        ]).last == "awaiting")
    }

    @Test func anAPIErrorEndsTheTurnAndSaysWhy() throws {
        var rec: SessionRecord?
        for e: [String: Any] in [
            ["hook_event_name": "UserPromptSubmit", "prompt": "x", "session_id": "s1"],
            ["hook_event_name": "StopFailure", "error": "unknown", "last_assistant_message": "API Error: 400 probe", "session_id": "s1"],
        ] {
            if case .write(_, let r) = applyHookEvent(e, to: rec, now: 1000, terminal: noTerminal) { rec = r }
        }
        #expect(rec?.state == "idle")
        #expect(rec?.summary == "API Error: 400 probe")
    }

    @Test func aSubagentWorkingAfterStopStaysInTheBackground() {
        #expect(states([
            ["hook_event_name": "UserPromptSubmit", "prompt": "launch one"],
            ["hook_event_name": "PreToolUse", "tool_name": "Agent"],
            ["hook_event_name": "PostToolUse", "tool_name": "Agent"],
            ["hook_event_name": "Stop", "background_tasks": [["type": "subagent", "status": "running"]]],
            ["hook_event_name": "PreToolUse", "tool_name": "Bash", "agent_id": "A"],
            ["hook_event_name": "PostToolUse", "tool_name": "Bash", "agent_id": "A"],
            ["hook_event_name": "SubagentStop", "agent_id": "A"],
            ["hook_event_name": "UserPromptSubmit", "prompt": "<task-notification>A finished"],
            ["hook_event_name": "Stop", "background_tasks": []],
        ]) == ["running", "running", "running", "background", "background", "background", "background", "running", "done"])
    }

    @Test func anotherSessionsNoticeIsNotAPermission() {
        #expect(states([
            ["hook_event_name": "UserPromptSubmit", "prompt": "x"],
            ["hook_event_name": "Stop"],
            ["hook_event_name": "Notification", "notification_type": "agent_needs_input", "message": "api needs your permission"],
        ]).last == "done")
    }
}

@Suite("Conversations moved to the background")
struct BackgroundSessionsTests {
    let home = TemporaryHome()
    var paths: PsiuPaths { home.paths }

    init() throws {
        try FileManager.default.createDirectory(at: paths.claudeProcess(1).deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func event(_ id: String, _ name: String, pid: Int32, at now: Double, background: Bool = false, _ more: [String: Any] = [:]) throws {
        let input = more.merging(["session_id": id, "hook_event_name": name, "cwd": "/tmp/demo"]) { $1 }
        let terminal = background ? TerminalInfo(bundle: nil, termprog: nil, tty: "/dev/ttys900") : noTerminal()
        handleHookEvent(try JSONSerialization.data(withJSONObject: input), paths: paths, now: now, terminal: { terminal },
                        process: ClaudeProcess(pid: pid, start: 1), background: background)
    }

    func note(_ pid: Int32, _ json: String) throws { try Data(json.utf8).write(to: paths.claudeProcess(pid)) }

    func shown(at now: Double) -> [Session] { SessionRepository(paths: paths, isRunning: { _ in true }).sessions(now: now) }

    @Test func movedInTheMiddleOfATurnOnlyTheNewOneShowsStillWorking() throws {
        try event("old", "UserPromptSubmit", pid: 1, at: 100, ["prompt": "sleep"])
        try event("old", "PostToolUse", pid: 1, at: 110, ["tool_name": "Bash"])
        // Left, and the new one hasn't started: the old one still stands for it.
        try note(1, #"{"kind":"interactive","parkedJobId":"job"}"#)
        #expect(shown(at: 110.5).map(\.id) == ["old"])

        try event("new", "SessionStart", pid: 2, at: 111, background: true, ["source": "fork"])
        try note(2, #"{"kind":"bg","jobId":"job"}"#)
        var s = try #require(shown(at: 111).first)
        #expect(shown(at: 111).count == 1)
        #expect(s.id == "new")
        #expect(s.state == .running)
        #expect(s.since == 100)
        #expect(s.bundle == "com.apple.Terminal")
        #expect(s.windowTTY == "/dev/ttys001")
        #expect(s.tty == "/dev/ttys900")

        try event("new", "Stop", pid: 2, at: 113, background: true, ["last_assistant_message": "done"])
        s = try #require(shown(at: 113).first)
        #expect(s.state == .done)
        #expect(shown(at: 113).count == 1)
    }

    @Test func closingTheTerminalItWasInNeverBringsTheOldOneBack() throws {
        try event("old", "UserPromptSubmit", pid: 1, at: 100, ["prompt": "x"])
        try note(1, #"{"parkedJobId":"job"}"#)
        try event("new", "SessionStart", pid: 2, at: 101, background: true, ["source": "fork"])
        try note(2, #"{"jobId":"job"}"#)
        try event("new", "Stop", pid: 2, at: 102, background: true)
        let repo = SessionRepository(paths: paths, isRunning: { _ in true })
        #expect(repo.sessions(now: 102).map(\.id) == ["new"])
        // Its note goes first, then the process and its session.
        try FileManager.default.removeItem(at: paths.claudeProcess(1))
        #expect(repo.sessions(now: 103).map(\.id) == ["new"])
        try event("old", "SessionEnd", pid: 1, at: 104)
        let s = try #require(repo.sessions(now: 104).first)
        #expect(s.background)
        #expect(s.bundle == "com.apple.Terminal")   // the app stays known, the window doesn't
        #expect(s.windowTTY == nil)
    }

    @Test func interruptedRightAfterMovingIsIdle() throws {
        try event("old", "UserPromptSubmit", pid: 1, at: 100, ["prompt": "x"])
        try note(1, #"{"parkedJobId":"job"}"#)
        try event("new", "SessionStart", pid: 2, at: 101, background: true, ["source": "fork"])
        try note(2, #"{"jobId":"job"}"#)
        try event("new", "Interrupt", pid: 2, at: 102, background: true, ["source": "user"])
        #expect(shown(at: 102).map(\.state) == [.idle])
    }

    @Test func emptySessionsKeptReadyDontShow() throws {
        try event("spare", "SessionStart", pid: 3, at: 100, background: true, ["source": "startup"])
        try event("spare", "Notification", pid: 3, at: 160, background: true, ["notification_type": "idle_prompt"])
        #expect(shown(at: 160).isEmpty)
        try event("spare", "UserPromptSubmit", pid: 3, at: 170, background: true, ["prompt": "hi"])
        #expect(shown(at: 170).map(\.state) == [.running])
        // In a terminal, a new session shows at once, as always.
        try event("plain", "SessionStart", pid: 4, at: 171, ["source": "startup"])
        #expect(shown(at: 171).count == 2)
    }

    @Test func anEmptyConversationLeftForTheAgentsViewGoesAway() throws {
        try event("old", "SessionStart", pid: 1, at: 100, ["source": "startup"])
        try note(1, #"{"parkedJobId":"empty"}"#)
        #expect(shown(at: 120).isEmpty)
    }

    @Test func withoutClaudeCodesNotesEverySessionShows() throws {
        try event("old", "UserPromptSubmit", pid: 1, at: 100, ["prompt": "x"])
        try event("new", "SessionStart", pid: 2, at: 101, background: true, ["source": "fork"])
        try note(1, "not json")
        #expect(shown(at: 102).map(\.id).sorted() == ["new", "old"])
    }

    @Test func theTerminalShowingBackgroundSessionsComesFirst() {
        let chat = ClaudeTerminal(bundle: "chat", tty: "/dev/ttys001", showsBackground: false, lastInput: 50)
        let view = ClaudeTerminal(bundle: "view", tty: "/dev/ttys002", showsBackground: true, lastInput: 10)
        let newer = ClaudeTerminal(bundle: "newer", tty: "/dev/ttys003", showsBackground: true, lastInput: 20)
        #expect(ClaudeTerminal.best([chat, view, newer]) == newer)
        #expect(ClaudeTerminal.best([chat]) == chat)
        #expect(ClaudeTerminal.best([]) == nil)
    }

    @Test func recognizesClaudeCodesExecutable() {
        #expect(ClaudeTerminal.isClaudeExecutable("/opt/homebrew/bin/claude"))
        #expect(ClaudeTerminal.isClaudeExecutable("/home/me/.local/share/claude/versions/2.1.358"))
        #expect(!ClaudeTerminal.isClaudeExecutable("/Applications/Claude.app/Contents/MacOS/Claude"))
        #expect(!ClaudeTerminal.isClaudeExecutable("/usr/bin/vim"))
    }

    @Test func ancestorsGoUpToTheFirstProcess() {
        #expect(ClaudeTerminal.ancestors(getpid()).first == getppid())
        #expect(ClaudeTerminal.userProcesses().contains(getpid()))
    }
}

@Suite("Hook events that depend on Claude Code's version")
struct NewerHooksTests {
    func installed(_ p: PsiuPaths) -> Set<String> { Set((json(p.settings)["hooks"] as? [String: Any] ?? [:]).keys) }

    func statusLineSays(_ version: String, _ p: PsiuPaths) {
        _ = statusLine(input: Data(#"{"session_id":"a","version":"\#(version)"}"#.utf8), paths: p, now: 1)
    }

    @Test func onlyGoInOnceTheVersionHasThem() throws {
        let home = TemporaryHome(), p = home.paths
        try runInstall(paths: p, executable: psiuExecutable)
        #expect(installed(p).isDisjoint(with: ["Interrupt", "StopFailure"]))
        #expect(!isMissingHooks(paths: p, executable: psiuExecutable))

        statusLineSays("2.1.334", p)
        #expect(isMissingHooks(paths: p, executable: psiuExecutable))
        try runInstall(paths: p, executable: psiuExecutable)
        #expect(installed(p).contains("StopFailure"))
        #expect(!installed(p).contains("Interrupt"))

        statusLineSays("2.1.358", p)
        #expect(isMissingHooks(paths: p, executable: psiuExecutable))
        try runInstall(paths: p, executable: psiuExecutable)
        #expect(installed(p).contains("Interrupt"))
        #expect(!isMissingHooks(paths: p, executable: psiuExecutable))

        // A session from before the update still reports the old version.
        statusLineSays("2.1.99", p)
        #expect(claudeVersion(paths: p) == "2.1.358")

        try runUninstall(paths: p)
        #expect(installed(p).isEmpty)
    }
}
