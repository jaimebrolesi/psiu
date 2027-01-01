import AppKit
import PsiuCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let paths = PsiuPaths.current
    let store = Store()
    var panels: [CGDirectDisplayID: (panel: NotchPanel, host: Host, geo: PanelGeometry)] = [:]
    private var refreshLoop: Task<Void, Never>?
    var clickMonitor: Any?
    var hiddenScreens = Set<String>()
    /// Opening springs with a small bounce; closing settles without one; hovering answers right away.
    let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8)
    let closeAnimation = Animation.spring(response: 0.38, dampingFraction: 0.92)
    let hoverAnimation = Animation.interactiveSpring(response: 0.38, dampingFraction: 0.8)

    /// Why nobody can see the robot right now (screens asleep, screen locked, another user active).
    private var hiddenReasons = Set<String>()

    private func setHidden(_ reason: String, _ hidden: Bool) {
        if hidden { hiddenReasons.insert(reason) } else { hiddenReasons.remove(reason) }
        let asleep = !hiddenReasons.isEmpty
        if store.displayAsleep != asleep { store.displayAsleep = asleep }
    }

    /// While nobody can see the robot, it stops redrawing.
    private func watchDisplayVisibility() {
        let ws = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, String, Bool)] = [
            (NSWorkspace.screensDidSleepNotification, "sleep", true), (NSWorkspace.screensDidWakeNotification, "sleep", false),
            (NSWorkspace.sessionDidResignActiveNotification, "session", true), (NSWorkspace.sessionDidBecomeActiveNotification, "session", false),
        ]
        for (name, reason, hidden) in events {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setHidden(reason, hidden) }
            }
        }
        for (name, hidden) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setHidden("lock", hidden) }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        paths.ensureDirectories()
        watchDisplayVisibility()
        let prefs = readFile(Prefs.self, at: paths.prefs) ?? Prefs()
        store.muted = prefs.muted ?? false
        hiddenScreens = Set(prefs.hiddenScreens ?? [])

        syncPanels()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncPanels() }
        }
        // A click in any other app collapses the panel.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeAll() }
        }
        store.watchHeadphones()
        store.reload()
        // Every half second: read what the hooks wrote, then adjust the notch.
        refreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.store.reload()
                self.refitOpenPanels()
                self.checkDemo()
                self.checkNewerHooks()
            }
        }
        Task { [weak self] in self?.checkInstallation() }
    }

    // MARK: Demo (used by record-demo.sh)

    var openedByDemo = false

    func checkDemo() {
        let requested = FileManager.default.fileExists(atPath: paths.demoPanel.path)
        if requested && !openedByDemo {
            let mainID = NSScreen.screens.first.map { displayID($0) }
            if let id = mainID.flatMap({ panels[$0] != nil ? $0 : nil }) ?? panels.keys.first {
                if panels[id]?.geo.isOpen == false { toggleDetail(id) }
                openedByDemo = true
            }
        } else if !requested && openedByDemo {
            closeAll()
            openedByDemo = false
        }
    }

    // MARK: Installation

    func showAlert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Int {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        for b in buttons { a.addButton(withTitle: b) }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    private var hookCount: Int?

    /// Claude Code was updated and has events it didn't have before: add them quietly.
    func checkNewerHooks() {
        let count = hookEventsToInstall(paths: paths).count
        defer { hookCount = count }
        guard let before = hookCount, count > before, isPsiuConnected(), isMissingHooks() else { return }
        _ = installOrAlert()
    }

    func checkInstallation() {
        if executablePath.hasPrefix("/Volumes/") || executablePath.contains("/AppTranslocation/") {
            _ = showAlert(tr("Arraste o Psiu para Aplicativos", "Drag Psiu to Applications"),
                      tr("Ele está rodando de dentro do instalador. Arraste o Psiu para a pasta Aplicativos e abra de lá.",
                         "It's running from inside the installer. Drag Psiu to the Applications folder and open it from there."))
            NSApp.terminate(nil)
            return
        }
        if isPsiuConnected() {
            // Installs from older versions lack newer hook events: add them quietly (the original backup is kept).
            if isMissingHooks() { _ = installOrAlert() }
            return
        }
        var text = tr("O Psiu grava os hooks e a status line em ~/.claude/settings.json, guardando um backup do original, e passa a abrir quando você entra no Mac. Nada sai do seu computador.",
                       "Psiu adds its hooks and status line to ~/.claude/settings.json, keeping a backup of the original, and opens when you log in to your Mac. Nothing leaves your computer.")
        if hasFarol() { text += tr("\n\nO Farol, a versão anterior, será desligado e substituído. O placar e as preferências vêm junto.",
                                  "\n\nFarol, the previous version, will be turned off and replaced. Your scoreboard and preferences come along.") }
        guard showAlert(tr("Ligar o Psiu ao Claude Code?", "Connect Psiu to Claude Code?"), text,
                    buttons: [tr("Ligar", "Connect"), tr("Agora não", "Not now")]) == 0 else { return }
        migrateFromFarol()
        guard installOrAlert() else { return }
        var doneMessage = tr("Reinicie as sessões do Claude Code que estiverem abertas.", "Restart any Claude Code sessions that are open.")
        do {
            try SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .requiresApproval {
                doneMessage += tr("\n\nPara ele abrir no login, autorize o Psiu em Ajustes do Sistema → Geral → Itens de Início.",
                          "\n\nTo open it at login, allow Psiu in System Settings → General → Login Items.")
            }
        } catch {
            doneMessage += tr("\n\nNão consegui registrar a abertura no login: ", "\n\nCouldn't register open at login: ") + error.localizedDescription
        }
        _ = showAlert(tr("Psiu ligado", "Psiu is connected"), doneMessage)
    }

    /// Connects Psiu to Claude Code; if settings.json isn't valid JSON, says so instead of quitting.
    func installOrAlert() -> Bool {
        do { try runInstall(); return true } catch { showSettingsError(); return false }
    }

    func showSettingsError() {
        _ = showAlert(tr("O settings.json do Claude Code está com erro", "Claude Code's settings.json has an error"),
                      tr("O ~/.claude/settings.json não é um JSON válido, então não mudei nada. Corrija o arquivo e tente de novo.",
                         "~/.claude/settings.json is not valid JSON, so nothing was changed. Fix the file and try again."))
    }

    func uninstall() {
        let r = showAlert(tr("Desinstalar o Psiu?", "Uninstall Psiu?"),
                      tr("Removo os hooks e a status line do Claude Code (a sua status line anterior volta) e tiro o Psiu do login. Depois, é só arrastar o Psiu de Aplicativos para o Lixo.",
                         "I'll remove the hooks and status line from Claude Code (your previous status line comes back) and take Psiu out of your login items. Then just drag Psiu from Applications to the Trash."),
                      buttons: [tr("Desinstalar", "Uninstall"), tr("Cancelar", "Cancel")])
        guard r == 0 else { return }
        do { try runUninstall() } catch { showSettingsError(); return }
        try? SMAppService.mainApp.unregister()
        try? FileManager.default.removeItem(at: paths.base)
        try? FileManager.default.removeItem(at: paths.farol)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        NSApp.terminate(nil)
    }

    // MARK: Screens

    var screenNames: [String] { NSScreen.screens.map(\.localizedName) }

    func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    func notchWidth(_ screen: NSScreen) -> CGFloat {
        guard screen.safeAreaInsets.top > 0,
              let e = screen.auxiliaryTopLeftArea, let d = screen.auxiliaryTopRightArea else { return 0 }
        return max(0, screen.frame.width - e.width - d.width)
    }

    /// On screens without a notch, Psiu mimics the MacBook's notch (or 185 points if no MacBook screen is on).
    var defaultNotchWidth: CGFloat {
        NSScreen.screens.map { notchWidth($0) }.first(where: { $0 > 0 }) ?? 185
    }

    func isScreenVisible(_ name: String) -> Bool { !hiddenScreens.contains(name) }

    func toggleScreen(_ name: String) {
        if isScreenVisible(name) {
            let remaining = screenNames.filter { isScreenVisible($0) && $0 != name }
            guard !remaining.isEmpty else { return }   // never hides from every screen
            hiddenScreens.insert(name)
        } else {
            hiddenScreens.remove(name)
        }
        savePrefs()
        syncPanels()
    }

    func savePrefs() {
        writeFile(Prefs(muted: store.muted, hiddenScreens: Array(hiddenScreens)), to: paths.prefs)
    }

    func makePanel(_ id: CGDirectDisplayID) -> (panel: NotchPanel, host: Host, geo: PanelGeometry) {
        let p = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 24),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovable = false
        p.hidesOnDeactivate = false
        let geo = PanelGeometry()
        let h = Host(rootView: PillView(store: store, app: self, displayID: id, geo: geo))
        p.contentView = h
        return (p, h, geo)
    }

    func syncPanels() {
        var presentIDs = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            let id = displayID(screen)
            guard isScreenVisible(screen.localizedName) else { continue }
            presentIDs.insert(id)
            let entry = panels[id] ?? makePanel(id)
            panels[id] = entry
            place(entry, on: screen)
            entry.panel.orderFrontRegardless()
        }
        for (id, entry) in Array(panels) where !presentIDs.contains(id) {
            entry.panel.orderOut(nil)
            panels[id] = nil
        }
    }

    func place(_ entry: (panel: NotchPanel, host: Host, geo: PanelGeometry), on screen: NSScreen) {
        let f = screen.frame
        let notch = notchWidth(screen)
        let menuBarHeight = f.maxY - screen.visibleFrame.maxY
        entry.geo.screenFrame = f
        entry.geo.h = notch > 0 ? screen.safeAreaInsets.top : (menuBarHeight >= 20 ? menuBarHeight : 24)
        entry.geo.w = (notch > 0 ? notch : defaultNotchWidth) + 2 * PanelGeometry.ear   // ears that barely reach the menu bar icons
        applyFrame(entry)
    }

    /// Closed, the window is the size of the notch; open, the size of the panel. Always at the top, centered.
    func applyFrame(_ entry: (panel: NotchPanel, host: Host, geo: PanelGeometry)) {
        let g = entry.geo
        setWindow(entry, g.windowSize(open: g.isOpen, swollen: g.swollen))
    }

    func setWindow(_ entry: (panel: NotchPanel, host: Host, geo: PanelGeometry), _ size: CGSize) {
        let f = entry.geo.screenFrame
        entry.panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
        // Lay the content out at the new size now, so the animation that follows doesn't drag it across the window.
        entry.host.layoutSubtreeIfNeeded()
    }

    /// The mouse over the closed notch swells it a little; leaving, it shrinks back and then frees the menu bar.
    func hover(_ id: CGDirectDisplayID, _ inside: Bool) {
        guard let entry = panels[id], entry.geo.hovering != inside else { return }
        if inside && !entry.geo.isOpen { setWindow(entry, entry.geo.windowSize(open: false, swollen: true)) }
        withAnimation(hoverAnimation) { entry.geo.hovering = inside }
        guard !inside else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, let entry = self.panels[id], !entry.geo.hovering, !entry.geo.isOpen else { return }
            self.applyFrame(entry)
        }
    }

    func toggleDetail(_ id: CGDirectDisplayID) {
        guard let entry = panels[id] else { return }
        if entry.geo.isOpen { closePanel(id); return }
        closeAll()
        store.acknowledge()
        entry.geo.W = max(entry.geo.w, 680)   // wide: limits, sessions and today side by side
        entry.geo.H = openHeight(entry.geo)
        // First the window grows (transparent), then the notch stretches inside it.
        setWindow(entry, entry.geo.windowSize(open: true, swollen: false))
        withAnimation(openAnimation) { entry.geo.isOpen = true }
    }

    /// Height of the open panel: the top strip plus the detail, measured at the panel's width.
    func openHeight(_ geo: PanelGeometry) -> CGFloat {
        let detail = DetailView(store: store).environment(\.colorScheme, .dark).padding(.horizontal, 6)
        let size = NSHostingController(rootView: detail).sizeThatFits(in: CGSize(width: geo.W, height: .greatestFiniteMagnitude))
        return max(geo.h, PanelGeometry.openStripHeight) + ceil(size.height)
    }

    /// While open, the panel follows its content (a session arrives, a summary gets longer).
    func refitOpenPanels() {
        for (id, entry) in panels where entry.geo.isOpen {
            let target = openHeight(entry.geo)
            guard abs(target - entry.geo.H) >= 1 else { continue }
            if target > entry.geo.H {
                // Growing: first the window (transparent), then the notch stretches inside it.
                let size = entry.geo.windowSize(open: true, swollen: false)
                setWindow(entry, CGSize(width: size.width, height: size.height - entry.geo.H + target))
                withAnimation(openAnimation) { entry.geo.H = target }
            } else {
                // Shrinking: the notch first, then the window.
                withAnimation(closeAnimation) { entry.geo.H = target }
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, let entry = self.panels[id], entry.geo.isOpen else { return }
                    self.applyFrame(entry)
                }
            }
        }
    }

    func closePanel(_ id: CGDirectDisplayID) {
        guard let entry = panels[id], entry.geo.isOpen else { return }
        withAnimation(closeAnimation) { entry.geo.isOpen = false }
        // After the notch collapses, the window goes back to the notch size and frees the menu bar.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, let entry = self.panels[id], !entry.geo.isOpen else { return }
            self.applyFrame(entry)
        }
    }

    func closeAll() {
        for id in panels.keys { closePanel(id) }
    }

    // MARK: Open the session's terminal

    func openTerminal(_ s: Session) {
        closeAll()
        var bundle = s.bundle ?? ""
        let prog = s.termprog ?? ""
        var window = s.windowTTY ?? s.tty
        if bundle.isEmpty && prog.isEmpty || s.background && s.windowTTY == nil,
           let terminal = terminalForBackground(), terminal.showsBackground || bundle.isEmpty {
            bundle = terminal.bundle
            window = terminal.tty
        }
        if let tty = window, !tty.isEmpty {
            if bundle == "com.apple.Terminal" || prog == "Apple_Terminal" {
                if runAppleScript(scriptTerminal(tty)) { return }
            }
            if bundle == "com.googlecode.iterm2" || prog == "iTerm.app" {
                if runAppleScript(scriptITerm(tty)) { return }
            }
        }
        // Others (VS Code, Cursor, Ghostty, Warp...): bring the app to the front.
        if !bundle.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// A background session belongs to no terminal: the best one is where Claude Code is open.
    func terminalForBackground() -> ClaudeTerminal? {
        let open = ClaudeTerminal.open(paths: paths) { pid in
            NSRunningApplication(processIdentifier: pid).flatMap { $0.activationPolicy == .regular ? $0.bundleIdentifier : nil }
        }
        // Inside tmux, for instance, no app is above Claude Code, but its hooks told which one it is.
        return ClaudeTerminal.best(open) ?? ClaudeTerminal.best(store.sessions.compactMap { s in
            guard let bundle = s.bundle, !bundle.isEmpty, let tty = s.windowTTY ?? s.tty else { return nil }
            return ClaudeTerminal(bundle: bundle, tty: tty, showsBackground: s.windowTTY != nil, lastInput: TerminalVisits.lastInput(tty) ?? 0)
        })
    }

    func runAppleScript(_ script: String) -> Bool {
        var errorInfo: NSDictionary?
        let r = NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
        return errorInfo == nil && r?.booleanValue == true
    }

    func scriptTerminal(_ tty: String) -> String {
        """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
    }

    func scriptITerm(_ tty: String) -> String {
        """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                            select w
                            select t
                            select s
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return false
        """
    }
}
