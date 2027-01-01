import Foundation

/// Reads the sessions and plan limits that the hooks and the status line write, every half second.
/// Files that didn't change since the last pass aren't read again.
public final class SessionRepository {
    public let paths: PsiuPaths
    private let isRunning: (ClaudeProcess) -> Bool
    private var cache: [String: (date: Date, value: Any)] = [:]
    private var filesSeen = Set<String>()
    private var notes: [String: ClaudeProcessNote] = [:]                     // by session: see `note`
    private var apps: [String: (bundle: String?, termprog: String?)] = [:]   // by background session: the app it was left in

    public init(paths: PsiuPaths, isRunning: @escaping (ClaudeProcess) -> Bool = { $0.isRunning }) {
        self.paths = paths
        self.isRunning = isRunning
    }

    private func cached<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        let path = url.path
        filesSeen.insert(path)
        // FileManager instead of URL resource values: URLs cache those, and some of these URLs live long.
        guard let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else {
            cache[path] = nil
            return nil
        }
        if let c = cache[path], c.date == date, let value = c.value as? T { return value }
        guard let value = readFile(T.self, at: url) else { cache[path] = nil; return nil }
        cache[path] = (date, value)
        return value
    }

    /// The open sessions, newest first. Sessions whose Claude Code process is gone, or that were abandoned for
    /// more than 12 h (older versions didn't record the process), are deleted.
    public func sessions(now: Double) -> [Session] {
        var list: [Session] = []
        var records: [(session: Session, record: SessionRecord, note: ClaudeProcessNote?)] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: paths.sessions, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" && !url.lastPathComponent.hasSuffix(".metrics.json") {
            guard let r = cached(SessionRecord.self, url) else { continue }
            let id = url.deletingPathExtension().lastPathComponent
            let metricsURL = paths.metrics(id)
            let updated = r.updated ?? 0
            let process = r.pid.map { ClaudeProcess(pid: $0, start: r.pidStart ?? 0) }
            if now - updated > 12 * 3600 || process.map({ !isRunning($0) }) == true {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: metricsURL)
                continue
            }
            var s = Session(id: id,
                            project: r.project ?? tr("sessão", "session"),
                            state: SessionState(rawValue: r.state ?? "") ?? .idle,
                            since: r.since ?? updated,
                            updated: updated,
                            bg: r.bg,
                            summary: r.summary,
                            tty: r.tty,
                            bundle: r.bundle,
                            termprog: r.termprog,
                            compactions: r.compactions ?? 0)
            // You denied the main agent's permission with Esc: Claude Code sends no event, but it writes the
            // transcript, which it doesn't do while the dialog is open unless something ends in the background.
            // Only the file's date is looked at.
            if s.state == .awaiting, r.waiting == [""], r.backgroundWork != true, let t = r.transcript,
               let written = modificationDate(t), written > s.since + 2 {
                s.state = .idle
                s.since = written
            }
            if let m = cached(SessionMetrics.self, metricsURL) {
                s.ctx = m.ctx
                s.model = m.model
                if r.project == nil, let p = m.project { s.project = p }
            }
            records.append((s, r, r.pid.flatMap { note(of: id, pid: $0) }))
        }
        // A conversation moved to the background goes on in another session, and the one it left gets no event
        // anymore: only the new one shows, with the terminal it was in.
        let jobs = Set(records.compactMap(\.note?.job))
        notes = notes.filter { id, _ in records.contains { $0.session.id == id } }
        apps = apps.filter { job, _ in jobs.contains(job) }
        var left: [String: (session: Session, record: SessionRecord)] = [:]
        for (s, r, note) in records { if let job = note?.parkedJob { left[job] = (s, r) } }
        for (session, record, note) in records {
            var s = session
            // Until the new one's first event, a moment later, the old one still stands for it.
            if let job = note?.parkedJob, jobs.contains(job) || now - s.updated > 10 { continue }
            s.background = note?.job != nil
            if let job = note?.job, left[job] == nil, s.bundle == nil, let app = apps[job] {   // that terminal closed
                (s.bundle, s.termprog) = app
            }
            if let job = note?.job, let old = left[job] {
                s.bundle = old.session.bundle
                s.termprog = old.session.termprog
                s.windowTTY = old.session.tty
                apps[job] = (s.bundle, s.termprog)
                if record.forked == true, old.record.state == "running" {   // moved in the middle of a turn
                    s.state = .running
                    s.since = old.session.since
                    s.summary = old.session.summary
                }
            }
            list.append(s)
        }
        list.sort { $0.since > $1.since }
        return list
    }

    /// Claude Code deletes its note a moment before it exits: until then, the last one still holds.
    private func note(of id: String, pid: Int32) -> ClaudeProcessNote? {
        if let note = cached(ClaudeProcessNote.self, paths.claudeProcess(pid)) { notes[id] = note }
        return notes[id]
    }

    private func modificationDate(_ path: String) -> Double? {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date)?.timeIntervalSince1970
    }

    public func limits() -> LimitsFile? { cached(LimitsFile.self, paths.limits) }

    /// Forgets files that weren't read in this pass (sessions that ended).
    public func endPass() {
        cache = cache.filter { filesSeen.contains($0.key) }
        filesSeen = []
    }
}
