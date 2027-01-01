import Darwin
import Foundation

/// What Claude Code notes about one of its processes, in ~/.claude/sessions/<pid>.json. Pressing ← (or /background)
/// moves a conversation to a session of its own, run by Claude Code's supervisor outside any terminal: the terminal's
/// session ends there without an event, and only this note says which one goes on with it. It isn't a documented
/// file, so everything in it is optional: without it, each session simply shows as its hooks tell.
public struct ClaudeProcessNote: Decodable, Equatable, Sendable {
    /// The background session this process runs.
    public var job: String?
    /// The background session this terminal's conversation moved to.
    public var parkedJob: String?

    enum CodingKeys: String, CodingKey { case job = "jobId", parkedJob = "parkedJobId" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        job = c.lenient(String.self, .job)
        parkedJob = c.lenient(String.self, .parkedJob)
    }
}

/// A terminal with Claude Code open, to bring up for a background session that isn't tied to one.
public struct ClaudeTerminal: Equatable, Sendable {
    public var bundle: String
    public var tty: String
    /// It shows the agents view or an attached background session, not a conversation of its own.
    public var showsBackground: Bool
    public var lastInput: Double

    public init(bundle: String, tty: String, showsBackground: Bool, lastInput: Double) {
        self.bundle = bundle; self.tty = tty; self.showsBackground = showsBackground; self.lastInput = lastInput
    }

    /// The one where you are most likely to find a background session: where those show, then the last one used.
    public static func best(_ list: [ClaudeTerminal]) -> ClaudeTerminal? {
        list.max { ($0.showsBackground ? 1 : 0, $0.lastInput) < ($1.showsBackground ? 1 : 0, $1.lastInput) }
    }

    /// The terminals with Claude Code open right now. `app` tells the bundle identifier of an app's process.
    public static func open(paths: PsiuPaths = .current, app: (pid_t) -> String?) -> [ClaudeTerminal] {
        userProcesses().compactMap { pid in
            guard isClaude(pid), let info = ClaudeProcess.bsdInfo(pid), let tty = ttyPath(info),
                  let bundle = ancestors(pid).lazy.compactMap(app).first else { return nil }
            let note = readFile(ClaudeProcessNote.self, at: paths.claudeProcess(pid))
            return ClaudeTerminal(bundle: bundle, tty: tty, showsBackground: note == nil || note?.parkedJob != nil,
                                  lastInput: TerminalVisits.lastInput(tty) ?? 0)
        }
    }

    static func userProcesses() -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 32)
        let used = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(0, used)) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
    }

    /// Claude Code's executable is named `claude`, or after its version inside a `claude` folder.
    static func isClaudeExecutable(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.last == "claude" || parts.suffix(3).dropLast().elementsEqual(["claude", "versions"])
    }

    private static func isClaude(_ pid: pid_t) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 && isClaudeExecutable(String(decoding: buffer.prefix(Int(length)), as: UTF8.self))
    }

    private static func ttyPath(_ info: proc_bsdinfo) -> String? {
        guard info.e_tdev != 0, info.e_tdev != UInt32.max else { return nil }
        var name = [CChar](repeating: 0, count: 64)
        guard devname_r(dev_t(bitPattern: info.e_tdev), S_IFCHR, &name, Int32(name.count)) != nil else { return nil }
        let text = String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return text.hasPrefix("tty") ? "/dev/" + text : nil
    }

    /// The processes above this one, nearest first. The short info can be read even for `login`, which runs as root.
    static func ancestors(_ pid: pid_t) -> [pid_t] {
        var out: [pid_t] = [], current = pid
        for _ in 0..<16 {
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(current, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { break }
            current = pid_t(info.pbsi_ppid)
            guard current > 1 else { break }
            out.append(current)
        }
        return out
    }
}
