// Chat Rapid: fereastră tip Spotlight pentru modelul local, deschisă cu ⌥Space.
// Compilat de install-quick.sh. Interfața e în index.html (WKWebView).
import Cocoa
import WebKit
import Carbon.HIToolbox
import ApplicationServices
import AVFoundation
import PDFKit
import SQLite3
import UserNotifications

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate,
    WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, UNUserNotificationCenterDelegate {

    var panel: Panel!
    var web: WKWebView!
    var statusItem: NSStatusItem!
    var hotKeyRef: EventHotKeyRef?
    var pinned = false
    var streamer: Streamer!
    var hotKeyOK = true
    var askItem = NSMenuItem()
    var selItem = NSMenuItem()
    var docsItem = NSMenuItem()
    var wholeMacItem = NSMenuItem()
    var docs: DocIndex!
    var voice: Voice!
    var targetApp: NSRunningApplication?   // aplicația din față la ⌥Space: aici se pune răspunsul
    var working = false                    // un răspuns e în lucru (iconiță diferită)
    lazy var notes: UNUserNotificationCenter? = Bundle.main.bundleIdentifier == nil ? nil : {
        let c = UNUserNotificationCenter.current(); c.delegate = self; return c
    }()
    let support: URL = {
        let u = ProcessInfo.processInfo.environment["CHATRAPID_SUPPORT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Chat Rapid", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    var grabSelection: Bool {
        get { UserDefaults.standard.object(forKey: "grabSelection") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "grabSelection") }
    }

    func menuWillOpen(_ menu: NSMenu) {
        memLine.title = String(format: "   Memorie rezervată (model + sistem): %.1f GB", wiredGB())
        paintMenu(); refreshModels()
    }
    // mărimea și poziția alese de utilizator (trage de sus / din colțul dreapta-jos)
    var width: CGFloat = CGFloat(UserDefaults.standard.object(forKey: "panelWidth") as? Double ?? 760)
    var userMaxH: CGFloat? = (UserDefaults.standard.object(forKey: "panelMaxH") as? Double).map { CGFloat($0) }
    var savedTopLeft: NSPoint? {
        get { guard let a = UserDefaults.standard.array(forKey: "panelTopLeft") as? [Double], a.count == 2 else { return nil }
              return NSPoint(x: a[0], y: a[1]) }
        set { UserDefaults.standard.set(newValue.map { [Double($0.x), Double($0.y)] }, forKey: "panelTopLeft") }
    }
    var movingProgrammatically = false
    let root = Bundle.main.object(forInfoDictionaryKey: "LLMRoot") as? String
        ?? ProcessInfo.processInfo.environment["LLMROOT"] ?? ""

    func applicationDidFinishLaunching(_ note: Notification) {
        docs = DocIndex(db: support.appendingPathComponent("docs.sqlite"))
        voice = Voice(root: root)
        _ = notes
        buildMenu()
        buildPanel()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        buildStatusItem()
        registerHotKey()
        docs.scan(force: true)
        // pune aplicația (cu semnătura curentă) în lista Accessibility și cere aprobarea
        if grabSelection && !AXIsProcessTrusted() { askAccessibility() }
    }

    // ⌘C/⌘V/⌘A/⌘Z funcționează doar dacă există un meniu Edit.
    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Ascunde", action: #selector(hidePanel), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Ieșire", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func buildPanel() {
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: width, height: 120),
                      styleMask: [.borderless, .fullSizeContentView],
                      backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        // rămâne pe desktopul (Space) unde a fost deschis; la swipe nu te urmează și nu dispare
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.delegate = self

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.appearance = NSAppearance(named: .vibrantDark)
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 18
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.5
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        panel.contentView = blur

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "app")
        web = WKWebView(frame: blur.bounds, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self
        web.uiDelegate = self
        blur.addSubview(web)
        streamer = Streamer(web: web)

        // bandă invizibilă sus pentru mutat fereastra (dublu-click = înapoi la mijloc)
        let strip = DragStrip(frame: NSRect(x: 0, y: blur.bounds.height - 14, width: blur.bounds.width, height: 14))
        strip.autoresizingMask = [.width, .minYMargin]
        strip.onDouble = { [weak self] in self?.resetPlacement() }
        blur.addSubview(strip)
        // colț dreapta-jos pentru lățime / înălțime maximă
        let grip = ResizeGrip(frame: NSRect(x: blur.bounds.width - 18, y: 0, width: 18, height: 18))
        grip.autoresizingMask = [.minXMargin, .maxYMargin]
        grip.onResize = { [weak self] start, dw, dh in self?.userResize(start: start, dw: dw, dh: dh) }
        grip.onEnd = { [weak self] in self?.saveSize() }
        blur.addSubview(grip)

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    // MARK: iconița din bara de sus (dreapta), ca la Docker

    let api = "http://127.0.0.1:8080"
    var models: [String: String] = [:]   // id → loaded / loading / sleeping / unloaded
    var serverUp = false
    var busyAction: String?               // mesaj afișat cât timp se încarcă/oprește ceva
    var statusLine = NSMenuItem(title: "…", action: nil, keyEquivalent: "")
    var memLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    var item9 = NSMenuItem(), item27 = NSMenuItem(), itemUnload = NSMenuItem(), itemServer = NSMenuItem()

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let m = NSMenu()
        m.autoenablesItems = false
        statusLine.isEnabled = false
        memLine.isEnabled = false
        m.addItem(statusLine)
        m.addItem(memLine)
        m.addItem(.separator())
        func add(_ title: String, _ sel: Selector, _ key: String = "") -> NSMenuItem {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            it.target = self
            m.addItem(it)
            return it
        }
        askItem = add("Întreabă rapid  (⌥Space)", #selector(showPanel))
        _ = add("Decupează din ecran în chat  (Tab+⌥+Space)", #selector(snipToChat))
        _ = add("Deschide chatul complet", #selector(openFullChat))
        m.addItem(.separator())
        item9 = add("Pornește modelul rapid (9B)", #selector(load9))
        item27 = add("Pornește modelul deștept (27B)", #selector(load27))
        itemUnload = add("Oprește modelul (eliberează memoria)", #selector(unloadAll))
        m.addItem(.separator())
        itemServer = add("Oprește tot (server + interfață)", #selector(toggleServer))
        m.addItem(.separator())
        selItem = add("Preia textul selectat la ⌥Space", #selector(toggleGrab))
        docsItem = add("Documente…", #selector(openDocsFolder))
        _ = add("Alege folderul cu documente…", #selector(chooseDocsFolder))
        wholeMacItem = add("Documente: caută și în tot Mac-ul", #selector(toggleWholeMac))
        _ = add("Readu fereastra la mijloc (mărime inițială)", #selector(resetPlacement))
        m.addItem(.separator())
        let quit = NSMenuItem(title: "Ieșire din Chat Rapid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        m.addItem(quit)
        m.delegate = self
        statusItem.menu = m
        paintMenu()
        refreshModels()
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.refreshModels() }
    }

    func refreshModels() {
        var req = URLRequest(url: URL(string: api + "/v1/models")!)
        req.timeoutInterval = 2
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            var map: [String: String] = [:]
            var up = false
            if let data = data,
               let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = j["data"] as? [[String: Any]] {
                up = true
                for m in arr {
                    guard let id = m["id"] as? String else { continue }
                    map[id] = (m["status"] as? [String: Any])?["value"] as? String ?? "loaded"
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.serverUp = up
                self.models = map
                if let b = self.busyAction, self.actionDone(b) { self.busyAction = nil }
                self.paintMenu()
            }
        }.resume()
    }

    func actionDone(_ action: String) -> Bool {
        switch action {
        case "load:qwen-9b": return models["qwen-9b"] == "loaded"
        case "load:qwen-27b": return models["qwen-27b"] == "loaded"
        case "unload": return !models.values.contains { $0 == "loaded" || $0 == "loading" }
        case "start": return serverUp
        case "stop": return !serverUp
        default: return true
        }
    }

    var loadedModel: String? { models.first { $0.value == "loaded" }?.key }

    func wiredGB() -> Double {
        // memorie „wired” = practic modelul de pe GPU
        let p = Process(); let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/vm_stat"); p.standardOutput = pipe
        guard (try? p.run()) != nil else { return 0 }
        p.waitUntilExit()
        let s = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in s.split(separator: "\n") where line.hasPrefix("Pages wired down") {
            let n = Double(line.filter(\.isNumber)) ?? 0
            return n * 16384 / 1_073_741_824
        }
        return 0
    }

    func setBusy(_ action: String) {
        busyAction = action
        paintMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            if self?.busyAction == action { self?.busyAction = nil; self?.paintMenu() }
        }
    }

    func paintMenu() {
        let name = ["qwen-9b": "Rapid (9B)", "qwen-27b": "Deștept (27B)"]
        var symbol = "sparkles"
        if let b = busyAction {
            statusLine.title = b == "stop" ? "◌ Opresc…" : b == "start" ? "◌ Pornesc serverul…" : b == "unload" ? "◌ Eliberez memoria…" : "◌ Încarc modelul…"
            symbol = "hourglass"
        } else if !serverUp {
            statusLine.title = "○ Oprit"
            symbol = "moon.zzz"
        } else if let m = loadedModel {
            statusLine.title = "● Pornit: \(name[m] ?? m)"
            symbol = working ? "ellipsis.bubble" : "sparkles"
        } else if models.values.contains("loading") {
            statusLine.title = "◌ Se încarcă modelul…"
            symbol = "hourglass"
        } else {
            let sleeping = models.first { $0.value == "sleeping" }?.key
            statusLine.title = sleeping != nil ? "○ \(name[sleeping!] ?? "") în repaus (memorie liberă)" : "○ Niciun model în memorie"
            symbol = "moon.zzz"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Chat Rapid")
        statusItem.button?.image?.isTemplate = true

        let busy = busyAction != nil
        item9.state = models["qwen-9b"] == "loaded" ? .on : .off
        item27.state = models["qwen-27b"] == "loaded" ? .on : .off
        item9.isEnabled = !busy && models["qwen-9b"] != "loaded" && (models["qwen-9b"] != nil || !serverUp)
        item27.isEnabled = !busy && models["qwen-27b"] != "loaded" && (models["qwen-27b"] != nil || !serverUp)
        itemUnload.isEnabled = !busy && serverUp && models.values.contains { $0 == "loaded" || $0 == "loading" }
        itemServer.title = serverUp ? "Oprește tot (server + interfață)" : "Pornește serverul (fără model)"
        itemServer.isEnabled = !busy

        let trusted = AXIsProcessTrusted()
        selItem.state = grabSelection && trusted ? .on : .off
        selItem.title = grabSelection && !trusted ? "Preia textul selectat la ⌥Space (cere permisiune…)"
                                                  : "Preia textul selectat la ⌥Space"
        let st = docs.status()
        wholeMacItem.state = DocIndex.wholeMac ? .on : .off
        docsItem.title = "Deschide folderul cu documente (\(st["files"] as? Int ?? 0) fișiere)"
    }

    @objc func toggleGrab() {
        if grabSelection && !AXIsProcessTrusted() {
            askAccessibility()
        } else {
            grabSelection.toggle()
            if grabSelection && !AXIsProcessTrusted() { askAccessibility() }
        }
        paintMenu()
    }

    func askAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    @objc func toggleWholeMac() { DocIndex.wholeMac.toggle(); paintMenu() }

    @objc func openDocsFolder() {
        NSWorkspace.shared.open(docs.folder)
    }

    @objc func chooseDocsFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Folosește folderul"
        p.message = "Alege folderul cu documentele despre care vrei să întrebi (PDF, Word, text, Markdown)"
        p.directoryURL = docs.folder
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { docs.setFolder(u); paintMenu() }
    }

    func post(_ path: String, _ model: String) {
        var req = URLRequest(url: URL(string: api + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model])
        req.timeoutInterval = 120
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.refreshModels() }
        }.resume()
    }

    func load(_ model: String) {
        setBusy("load:" + model)
        if serverUp {
            post("/models/load", model)   // celălalt model iese singur din memorie
        } else {
            runScript("start-chat.sh --no-open", env: model == "qwen-9b" ? "MODEL=9b" : "")
        }
        web.evaluateJavaScript("window.setModel && setModel('\(model)')")
    }

    @objc func load9() { load("qwen-9b") }
    @objc func load27() { load("qwen-27b") }

    @objc func unloadAll() {
        setBusy("unload")
        for (id, st) in models where st == "loaded" || st == "loading" { post("/models/unload", id) }
    }

    @objc func toggleServer() {
        if serverUp {
            setBusy("stop")
            runScript("stop-chat.sh")
        } else {
            setBusy("start")
            runScript("start-chat.sh --no-open", env: "NO_PRELOAD=1")
        }
        paintMenu()
    }

    func runScript(_ cmd: String, env: String = "") {
        guard !root.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "cd \"$0\" && \(env) ./\(cmd) >> logs/quickchat.log 2>&1", root]
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.refreshModels() } }
        try? p.run()
    }

    func registerHotKey() {
        // ⌥Space apăsat scurt = deschide/ascunde; ținut apăsat = dictare, iar la eliberare se trimite
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            let me = Unmanaged<AppDelegate>.fromOpaque(userData!).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if hk.id == 2 {      // ⌥⇧Space: decupează din ecran direct în chat
                if pressed { DispatchQueue.main.async { me.snipToChat() } }
                return noErr
            }
            if hk.id == 3 {      // ⌥Tab ținut: împreună cu Space = decupare
                DispatchQueue.main.async { pressed ? me.tabPressed() : (me.tabDown = false) }
                return noErr
            }
            DispatchQueue.main.async { pressed ? me.hotPressed() : me.hotReleased() }
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x51434854), id: 1)  // 'QCHT'
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            hotKeyOK = false
            askItem.title = "Întreabă rapid  (⌥Space e folosit de altă aplicație)"
            NSLog("Chat Rapid: nu pot înregistra ⌥Space (\(status))")
        }
        let id2 = EventHotKeyID(signature: OSType(0x51434854), id: 2)
        if RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | shiftKey), id2,
                               GetApplicationEventTarget(), 0, &snipKeyRef) != noErr {
            NSLog("Chat Rapid: nu pot înregistra ⌥⇧Space")
        }
        // Tab + ⌥ + Space (în orice ordine): ⌥Tab e prins ca hotkey, deci nu ajunge în aplicație ca Tab
        let id3 = EventHotKeyID(signature: OSType(0x51434854), id: 3)
        if RegisterEventHotKey(UInt32(kVK_Tab), UInt32(optionKey), id3,
                               GetApplicationEventTarget(), 0, &tabKeyRef) != noErr {
            NSLog("Chat Rapid: nu pot înregistra ⌥Tab")
        }
    }

    // Tab+⌥+Space sau ⌥⇧Space: selecție de ecran (ca ⌘⇧4) → imaginea apare atașată în panou, gata de întrebat
    var snipKeyRef: EventHotKeyRef?, tabKeyRef: EventHotKeyRef?
    var tabDown = false, tabAt = Date.distantPast, spaceUsedForSnip = false

    func tabPressed() {
        if tabDown { return }          // repetarea tastei
        tabDown = true; tabAt = Date()
        if keyDown {                   // Space era deja ținut (⌥Space a deschis panoul) → transformăm în decupare
            holdTimer?.cancel(); holdTimer = nil
            holding = false; hideOnRelease = false; spaceUsedForSnip = true
            snipToChat()
        }
    }
    var snipping = false
    @objc func snipToChat() {
        if snipping { return }
        snipping = true
        if !(panel.isVisible && panel.isKeyWindow),
           let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            targetApp = front
            callJS("setTarget", front.localizedName ?? "")
        }
        screenshot { [weak self] d in
            guard let self = self else { return }
            self.snipping = false
            if let d = d { self.callJS("addImage", d) }
        }
    }

    // MARK: fereastra

    var holdTimer: DispatchWorkItem?
    var holding = false, hideOnRelease = false, keyDown = false

    func hotPressed() {
        if keyDown { return }          // repetarea tastei
        keyDown = true
        if tabDown && Date().timeIntervalSince(tabAt) < 5 {   // Tab + ⌥ + Space
            spaceUsedForSnip = true
            snipToChat()
            return
        }
        holding = false
        hideOnRelease = panel.isVisible && panel.isKeyWindow
        if !hideOnRelease { toggle() }
        let t = DispatchWorkItem { [weak self] in
            guard let self = self, self.keyDown else { return }
            self.holding = true
            self.hideOnRelease = false
            if !self.panel.isVisible || !self.panel.isKeyWindow { self.showPanel() }
            self.callJS("voiceHold")
        }
        holdTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: t)
    }

    func hotReleased() {
        keyDown = false
        if spaceUsedForSnip { spaceUsedForSnip = false; holdTimer?.cancel(); holdTimer = nil; return }
        holdTimer?.cancel(); holdTimer = nil
        if holding { holding = false; callJS("voiceRelease"); return }
        if hideOnRelease { hideOnRelease = false; hidePanel() }
    }

    func toggle() {
        if panel.isVisible && panel.isKeyWindow { hidePanel(); return }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            targetApp = front
            callJS("setTarget", front.localizedName ?? "")
        }
        captureSelection { [weak self] text, app in
            guard let self = self else { return }
            self.showPanel()
            if let text = text { self.callJS("setContext", text, app ?? "") }
        }
    }

    func callJS(_ fn: String, _ args: Any...) {
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let a = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.\(fn) && \(fn)(...\(a))")
    }

    // Textul selectat în aplicația din față: întâi prin Accessibility, altfel cu un ⌘C simulat
    // (clipboardul de dinainte e pus la loc). Necesită permisiunea Accessibility.
    func captureSelection(done: @escaping (String?, String?) -> Void) {
        guard grabSelection, AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else { done(nil, nil); return }
        let appName = front.localizedName
        let finish: (String?) -> Void = { s in
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            done(t.isEmpty ? nil : String(t.prefix(40000)), appName)
        }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let el = focused, CFGetTypeID(el) == AXUIElementGetTypeID() {
            var sel: CFTypeRef?
            let r = AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, &sel)
            if r == .success, let s = sel as? String {
                finish(s)       // "" = nimic selectat, nu mai încercăm ⌘C
                return
            }
        }
        // aplicația nu expune selecția (Chrome, Electron…): ⌘C
        let pb = NSPasteboard.general
        let saved = Self.saveClipboard()
        let before = pb.changeCount
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
            e?.flags = .maskCommand
            e?.postToPid(front.processIdentifier)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard pb.changeCount != before else { finish(nil); return }
            let s = pb.string(forType: .string)
            Self.restoreClipboard(saved)
            finish(s)
        }
    }

    typealias Clip = [[NSPasteboard.PasteboardType: Data]]
    static func saveClipboard() -> Clip {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
    }
    static func restoreClipboard(_ saved: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        guard !saved.isEmpty else { return }
        pb.writeObjects(saved.map { dict -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, v) in dict { it.setData(v, forType: t) }
            return it
        })
    }

    // Pune textul în aplicația de dinainte: o activează și lipește cu ⌘V (înlocuiește selecția,
    // dacă mai e selectat ceva). Clipboardul vechi e pus la loc. Fără Accessibility doar copiază.
    func insert(_ text: String, done: @escaping (String) -> Void) {
        guard let app = targetApp, !app.isTerminated else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            done("copied"); return
        }
        guard AXIsProcessTrusted() else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            done("noaccess"); return
        }
        let saved = Self.saveClipboard()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        panel.orderOut(nil)
        NSApp.hide(nil)
        app.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.postToPid(app.processIdentifier)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                Self.restoreClipboard(saved)
                done("pasted")
            }
        }
    }

    // notificare când un răspuns se termină cu panoul ascuns; click → redeschide panoul
    func notify(title: String, body: String) {
        guard let c = notes else { return }
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = title; n.body = body; n.sound = .default
            c.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.showPanel() }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    @objc func showPanel() {
        // deschis pe alt desktop → îl aducem pe cel curent (altfel macOS ar sări înapoi acolo)
        if panel.isVisible && !panel.isOnActiveSpace { panel.orderOut(nil) }
        if !panel.isVisible {
            let h = panel.frame.height
            var origin: NSPoint
            if let tl = savedTopLeft,
               NSScreen.screens.contains(where: { NSPointInRect(NSPoint(x: tl.x + 40, y: tl.y - 10), $0.visibleFrame) }) {
                origin = NSPoint(x: tl.x, y: tl.y - h)
            } else {
                let screen = NSScreen.screens.first { NSPointInRect(NSEvent.mouseLocation, $0.frame) }
                    ?? NSScreen.main!
                let vf = screen.visibleFrame
                let top = vf.maxY - vf.height * 0.18
                origin = NSPoint(x: vf.midX - width / 2, y: top - h)
            }
            movingProgrammatically = true
            panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: h)), display: true)
            movingProgrammatically = false
            anchorTopLeft = NSPoint(x: origin.x, y: origin.y + h)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(web)
        web.evaluateJavaScript("window.onShow && onShow()")
        docs.scan(force: false)
    }

    // butonul „adaugă”: alegi imagini sau documente; imaginile vin ca data URL, documentele ca text
    func pickFiles(done: @escaping ([[String: String]]) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = false; p.canChooseFiles = true
        p.message = "Alege imagini sau documente (PDF, Word, text…) pentru conversație"
        p.prompt = "Adaugă"
        picking = true
        NSApp.activate(ignoringOtherApps: true)
        p.begin { resp in
            self.picking = false
            self.panel.makeKeyAndOrderFront(nil)
            guard resp == .OK else { done([]); return }
            let urls = p.urls
            DispatchQueue.global(qos: .userInitiated).async {
                let imgExt: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp"]
                var out: [[String: String]] = []
                for u in urls.prefix(8) {
                    let name = u.lastPathComponent
                    if imgExt.contains(u.pathExtension.lowercased()) {
                        // re-encodăm ca JPEG (HEIC/TIFF nu se văd în WebView), max 1600 px
                        guard let img = NSImage(contentsOf: u), let tiff = img.tiffRepresentation,
                              let rep = NSBitmapImageRep(data: tiff) else { out.append(["name": name]); continue }
                        let sc = min(1, 1600 / CGFloat(max(rep.pixelsWide, rep.pixelsHigh, 1)))
                        var r = rep
                        if sc < 1, let small = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(CGFloat(rep.pixelsWide) * sc),
                            pixelsHigh: Int(CGFloat(rep.pixelsHigh) * sc), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                            NSGraphicsContext.saveGraphicsState()
                            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: small)
                            img.draw(in: NSRect(x: 0, y: 0, width: small.pixelsWide, height: small.pixelsHigh))
                            NSGraphicsContext.restoreGraphicsState()
                            r = small
                        }
                        if let jpg = r.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
                            out.append(["name": name, "image": "data:image/jpeg;base64," + jpg.base64EncodedString()])
                        } else { out.append(["name": name]) }
                    } else {
                        let t = DocIndex.extract(u, maxPages: 300).map(\.text).joined(separator: "\n\n")
                        out.append(["name": name, "text": String(t.prefix(400_000))])
                    }
                }
                DispatchQueue.main.async { done(out) }
            }
        }
    }

    @objc func hidePanel() {
        panel.orderOut(nil)
        NSApp.hide(nil)  // întoarce focusul la aplicația de dinainte
    }

    @objc func openFullChat() {
        NSWorkspace.shared.open(URL(string: "http://localhost:3000")!)
    }

    var picking = false
    func windowDidResignKey(_ notification: Notification) {
        if pinned || picking { return }
        // Dacă focusul s-a pierdut printr-un swipe pe alt desktop, panoul rămâne pe desktopul lui
        // (îl găsești acolo când revii). Dacă ai dat click în altă aplicație pe același desktop, se ascunde.
        // Click în afara panoului (buton de mouse apăsat acum) → dispare instant; swipe-ul nu apasă butoane.
        if NSEvent.pressedMouseButtons != 0 && panel.isOnActiveSpace { panel.orderOut(nil); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard self.panel.isVisible, !self.panel.isKeyWindow, self.panel.isOnActiveSpace else { return }
            self.panel.orderOut(nil)
        }
    }

    var lastWanted: CGFloat = 120
    func resize(to h: CGFloat) {
        lastWanted = h
        let screen = panel.screen ?? NSScreen.main!
        let maxH = min(screen.visibleFrame.height * 0.8, userMaxH ?? .greatestFiniteMagnitude)
        let newH = min(max(h, 60), maxH)
        var f = panel.frame
        let top = f.maxY
        f.size.height = newH
        f.origin.y = top - newH
        movingProgrammatically = true
        panel.setFrame(f, display: true, animate: false)
        movingProgrammatically = false
    }

    // Unde trebuie să stea panoul cât e vizibil. La schimbarea de Space (swipe cu degetele)
    // macOS mută uneori fereastra în colțul stânga-jos; o readucem aici.
    var anchorTopLeft: NSPoint?
    func windowDidMove(_ notification: Notification) {
        if movingProgrammatically { return }
        let tl = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        if NSEvent.pressedMouseButtons & 1 != 0 {      // mutat de utilizator (drag)
            anchorTopLeft = tl
            savedTopLeft = tl
        } else if panel.isVisible {                     // mutat de sistem → înapoi
            DispatchQueue.main.async { self.restoreAnchor() }
        }
    }

    func restoreAnchor() {
        guard panel.isVisible, let a = anchorTopLeft else { return }
        let f = panel.frame
        if abs(f.minX - a.x) < 1 && abs(f.maxY - a.y) < 1 { return }
        movingProgrammatically = true
        panel.setFrame(NSRect(x: a.x, y: a.y - f.height, width: f.width, height: f.height), display: true)
        movingProgrammatically = false
    }

    @objc func spaceChanged() {
        if !panel.isOnActiveSpace { return }
        restoreAnchor()
        // după animația de swipe sistemul mai poate muta fereastra o dată
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.restoreAnchor() }
    }

    func userResize(start: NSRect, dw: CGFloat, dh: CGFloat) {
        width = min(max(start.width + dw, 440), 1600)
        userMaxH = max(start.height + dh, 150)
        var f = panel.frame
        f.size.width = width
        movingProgrammatically = true
        panel.setFrame(f, display: true, animate: false)
        movingProgrammatically = false
        resize(to: lastWanted)
    }

    func saveSize() {
        UserDefaults.standard.set(Double(width), forKey: "panelWidth")
        if let m = userMaxH { UserDefaults.standard.set(Double(m), forKey: "panelMaxH") }
    }

    @objc func resetPlacement() {
        savedTopLeft = nil; anchorTopLeft = nil
        width = 760; userMaxH = nil
        UserDefaults.standard.removeObject(forKey: "panelWidth")
        UserDefaults.standard.removeObject(forKey: "panelMaxH")
        if panel.isVisible { panel.orderOut(nil); showPanel() }
    }

    // MARK: punte JS ↔ Swift

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else {
            replyHandler(nil, "bad message"); return
        }
        switch cmd {
        case "resize":
            if let h = body["h"] as? Double { resize(to: CGFloat(h)) }
            replyHandler(true, nil)
        case "hide":
            hidePanel(); replyHandler(true, nil)
        case "pin":
            pinned = body["on"] as? Bool ?? false; replyHandler(pinned, nil)
        case "open":
            if let s = body["url"] as? String, let u = URL(string: s) { NSWorkspace.shared.open(u) }
            replyHandler(true, nil)
        case "search":
            if body["cat"] as? String == "images" {
                searchImages(body["q"] as? String ?? "", max: body["n"] as? Int ?? 8) { replyHandler($0, nil) }
            } else { search(body["q"] as? String ?? "") { replyHandler($0, nil) } }
        case "stream":
            streamer.start(id: body["id"] as? String ?? "", url: body["url"] as? String ?? "",
                           body: body["body"] as? String ?? "")
            replyHandler(true, nil)
        case "streamCancel":
            streamer.cancel(id: body["id"] as? String ?? ""); replyHandler(true, nil)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(body["text"] as? String ?? "", forType: .string)
            replyHandler(true, nil)
        case "insert":
            insert(body["text"] as? String ?? "") { replyHandler($0, nil) }
        case "busy":
            working = body["on"] as? Bool ?? false
            if statusItem != nil { paintMenu() }
            replyHandler(true, nil)
        case "notify":
            if !panel.isVisible { notify(title: body["title"] as? String ?? "Chat Rapid", body: body["body"] as? String ?? "") }
            replyHandler(panel.isVisible, nil)
        case "startBackend":
            startBackend(); replyHandler(true, nil)
        case "clipboard":
            replyHandler(readClipboard(), nil)
        case "screenshot":
            screenshot { replyHandler($0, nil) }
        case "pickFiles":
            pickFiles { replyHandler($0, nil) }
        case "pdfText":
            let d = Data(base64Encoded: body["data"] as? String ?? "") ?? Data()
            replyHandler(PDFDocument(data: d)?.string ?? "", nil)
        case "fetchPage":
            fetchPage(body["url"] as? String ?? "") { replyHandler($0, nil) }
        case "histList":
            replyHandler(History.list(in: support), nil)
        case "histLoad":
            replyHandler(History.load(body["id"] as? String ?? "", in: support), nil)
        case "histSave":
            History.save(id: body["id"] as? String ?? "", data: body["data"] as? String ?? "",
                         meta: body["meta"] as? [String: Any] ?? [:], in: support)
            replyHandler(true, nil)
        case "histDelete":
            History.delete(body["id"] as? String ?? "", in: support); replyHandler(true, nil)
        case "docsSearch":
            docs.search(body["q"] as? String ?? "", fallback: body["raw"] as? String ?? "") { replyHandler($0, nil) }
        case "docsStatus":
            replyHandler(docs.status(), nil)
        case "docsOpen":
            openDocsFolder(); replyHandler(true, nil)
        case "micStart":
            voice.start { replyHandler($0, nil) }
        case "micStop":
            voice.stop { replyHandler($0, nil) }
        case "micCancel":
            voice.cancel(); replyHandler(true, nil)
        default:
            replyHandler(nil, "unknown command")
        }
    }

    func search(_ q: String, done: @escaping ([[String: String]]) -> Void) {
        var c = URLComponents(string: "http://127.0.0.1:8081/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "format", value: "json")]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var out: [[String: String]] = []
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = json["results"] as? [[String: Any]] {
                var seen = Set<String>()
                for r in results {
                    guard let url = r["url"] as? String, !seen.contains(url) else { continue }
                    seen.insert(url)
                    out.append(["title": r["title"] as? String ?? url,
                                "url": url,
                                "content": r["content"] as? String ?? ""])
                    if out.count == 6 { break }
                }
            }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }

    // imagini prin SearXNG (categoria images): miniatură + imaginea mare + pagina sursă
    func searchImages(_ q: String, max: Int = 8, done: @escaping ([[String: String]]) -> Void) {
        var c = URLComponents(string: "http://127.0.0.1:8081/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "format", value: "json"),
                        URLQueryItem(name: "categories", value: "images"), URLQueryItem(name: "safesearch", value: "1")]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var out: [[String: String]] = []
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = json["results"] as? [[String: Any]] {
                var seen = Set<String>()
                for r in results {
                    let img = r["img_src"] as? String ?? ""
                    var thumb = r["thumbnail_src"] as? String ?? ""
                    if thumb.hasPrefix("//") { thumb = "https:" + thumb }
                    guard img.hasPrefix("http") || thumb.hasPrefix("http"), !seen.contains(img) else { continue }
                    if img.lowercased().contains(".svg") && thumb.isEmpty { continue }
                    seen.insert(img)
                    out.append(["img": img, "thumb": thumb.hasPrefix("http") ? thumb : img,
                                "url": r["url"] as? String ?? img, "title": r["title"] as? String ?? ""])
                    if out.count >= max { break }
                }
            }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }

    func startBackend() {
        if busyAction != nil || serverUp { return }
        setBusy("start")
        runScript("start-chat.sh --no-open", env: "NO_PRELOAD=1")
    }

    // linkurile se deschid în browser, nu în panou
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let u = action.request.url {
            NSWorkspace.shared.open(u); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { NSWorkspace.shared.open(u) }
        return nil
    }
}

// MARK: clipboard, captură de ecran, pagini web

extension AppDelegate {
    func readClipboard() -> [String: Any] {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let u = urls.first {
            let ext = u.pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "gif", "heic", "tiff", "webp", "bmp"].contains(ext),
               let img = NSImage(contentsOf: u), let png = pngData(img) {
                return ["image": "data:image/png;base64," + png.base64EncodedString()]
            }
            if let t = DocIndex.extract(u).map({ $0.text }).joined(separator: "\n\n") as String?, !t.isEmpty {
                return ["text": String(t.prefix(40000)), "name": u.lastPathComponent]
            }
        }
        if pb.types?.contains(where: { $0 == .png || $0 == .tiff }) == true,
           let img = NSImage(pasteboard: pb), let png = pngData(img) {
            return ["image": "data:image/png;base64," + png.base64EncodedString()]
        }
        if let s = pb.string(forType: .string), !s.isEmpty { return ["text": String(s.prefix(40000))] }
        return [:]
    }

    func pngData(_ img: NSImage) -> Data? {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func screenshot(done: @escaping (String?) -> Void) {
        let path = NSTemporaryDirectory() + "chatrapid-\(UUID().uuidString).png"
        let wasPinned = pinned, wasVisible = panel.isVisible
        pinned = true                // să nu se închidă panoul cât facem captura
        panel.orderOut(nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", path]
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pinned = wasPinned
                let d = FileManager.default.contents(atPath: path)
                if d != nil || wasVisible { self.showPanel() }
                try? FileManager.default.removeItem(atPath: path)
                done(d.map { "data:image/png;base64," + $0.base64EncodedString() })
            }
        }
        do { try p.run() } catch { pinned = wasPinned; showPanel(); done(nil) }
    }

    // descarcă o pagină pentru modul „Internet profund” (textul îl extrage pagina, cu DOMParser)
    func fetchPage(_ s: String, done: @escaping ([String: Any]) -> Void) {
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") else { done(["error": "URL invalid"]); return }
        var req = URLRequest(url: u)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("ro,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            var out: [String: Any] = [:]
            if let data = data, data.count <= 3_000_000, let http = resp as? HTTPURLResponse, http.statusCode < 400 {
                let type = (http.mimeType ?? "").lowercased()
                if type.contains("pdf") {
                    out["text"] = String((PDFDocument(data: data)?.string ?? "").prefix(20000))
                } else if type.contains("html") || type.hasPrefix("text/") || type.isEmpty {
                    var enc = String.Encoding.utf8
                    if let n = http.textEncodingName {
                        let cf = CFStringConvertIANACharSetNameToEncoding(n as CFString)
                        if cf != kCFStringEncodingInvalidId { enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)) }
                    }
                    let html = String(data: data, encoding: enc) ?? String(decoding: data, as: UTF8.self)
                    out[type.contains("html") || type.isEmpty ? "html" : "text"] = html
                } else { out["error"] = "tip nesuportat: \(type)" }
            } else {
                out["error"] = err?.localizedDescription ?? "pagina nu s-a putut citi"
            }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }
}

// MARK: istoricul conversațiilor (~/Library/Application Support/Chat Rapid/history)

enum History {
    static func dir(_ base: URL) -> URL {
        let d = base.appendingPathComponent("history", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func safe(_ id: String) -> String? {
        let ok = id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        return ok && !id.isEmpty && id.count < 64 ? id : nil
    }
    static func indexURL(_ base: URL) -> URL { dir(base).appendingPathComponent("index.json") }
    static func readIndex(_ base: URL) -> [[String: Any]] {
        guard let d = try? Data(contentsOf: indexURL(base)),
              let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return a
    }
    static func writeIndex(_ a: [[String: Any]], _ base: URL) {
        if let d = try? JSONSerialization.data(withJSONObject: a) { try? d.write(to: indexURL(base), options: .atomic) }
    }
    static func list(in base: URL) -> [[String: Any]] {
        readIndex(base).sorted { ($0["updated"] as? Double ?? 0) > ($1["updated"] as? Double ?? 0) }
    }
    static func load(_ id: String, in base: URL) -> String? {
        guard let id = safe(id) else { return nil }
        return try? String(contentsOf: dir(base).appendingPathComponent(id + ".json"), encoding: .utf8)
    }
    static func save(id: String, data: String, meta: [String: Any], in base: URL) {
        guard let id = safe(id) else { return }
        try? data.write(to: dir(base).appendingPathComponent(id + ".json"), atomically: true, encoding: .utf8)
        var idx = readIndex(base).filter { $0["id"] as? String != id }
        var m = meta; m["id"] = id
        idx.append(m)
        idx.sort { ($0["updated"] as? Double ?? 0) > ($1["updated"] as? Double ?? 0) }
        for old in idx.dropFirst(150) {
            if let oid = old["id"] as? String { try? FileManager.default.removeItem(at: dir(base).appendingPathComponent(oid + ".json")) }
        }
        writeIndex(Array(idx.prefix(150)), base)
    }
    static func delete(_ id: String, in base: URL) {
        guard let id = safe(id) else { return }
        try? FileManager.default.removeItem(at: dir(base).appendingPathComponent(id + ".json"))
        writeIndex(readIndex(base).filter { $0["id"] as? String != id }, base)
    }
}

// MARK: documentele tale: index full-text local (SQLite FTS5), fără model de embedding

final class DocIndex {
    private var db: OpaquePointer?
    private let q = DispatchQueue(label: "chatrapid.docs")
    private(set) var folder: URL
    private var scanning = false
    private var lastScan = Date.distantPast
    private var counts = (files: 0, chunks: 0)
    static let exts: Set<String> = ["pdf", "txt", "md", "markdown", "rtf", "docx", "doc", "odt", "html", "htm", "csv", "tex", "org"]
    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(db path: URL) {
        let saved = UserDefaults.standard.string(forKey: "docsFolder")
        folder = saved.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Chat Rapid Docs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        q.sync {
            if sqlite3_open(path.path, &db) != SQLITE_OK { db = nil; return }
            exec("PRAGMA journal_mode=WAL")
            exec("CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, mtime REAL, size INTEGER)")
            exec("CREATE VIRTUAL TABLE IF NOT EXISTS chunks USING fts5(path UNINDEXED, page UNINDEXED, text, tokenize='unicode61 remove_diacritics 2')")
            countRows()
        }
    }

    func setFolder(_ u: URL) {
        UserDefaults.standard.set(u.path, forKey: "docsFolder")
        q.async {
            self.folder = u
            self.exec("DELETE FROM chunks"); self.exec("DELETE FROM files")
            self.countRows()
        }
        scan(force: true)
    }

    func status() -> [String: Any] {
        q.sync {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return ["folder": folder.path.replacingOccurrences(of: home, with: "~"),
                    "files": counts.files, "chunks": counts.chunks, "indexing": scanning, "mac": DocIndex.wholeMac]
        }
    }

    @discardableResult private func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func countRows() {
        func one(_ sql: String) -> Int {
            var st: OpaquePointer?; defer { sqlite3_finalize(st) }
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, sqlite3_step(st) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(st, 0))
        }
        counts = (one("SELECT count(*) FROM files"), one("SELECT count(*) FROM chunks"))
    }

    // reindexează doar ce s-a schimbat (după data modificării și mărime)
    func scan(force: Bool) {
        q.async {
            guard self.db != nil, !self.scanning, force || Date().timeIntervalSince(self.lastScan) > 30 else { return }
            self.scanning = true
            defer { self.scanning = false; self.lastScan = Date(); self.countRows() }
            let fm = FileManager.default
            var present: [String: (Double, Int)] = [:]
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
            if let en = fm.enumerator(at: self.folder, includingPropertiesForKeys: keys,
                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                for case let u as URL in en {
                    guard DocIndex.exts.contains(u.pathExtension.lowercased()),
                          let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                          let size = v.fileSize, size < 80_000_000 else { continue }
                    present[u.path] = (v.contentModificationDate?.timeIntervalSince1970 ?? 0, size)
                    if present.count >= 5000 { break }
                }
            }
            var known: [String: (Double, Int)] = [:]
            var st: OpaquePointer?
            if sqlite3_prepare_v2(self.db, "SELECT path, mtime, size FROM files", -1, &st, nil) == SQLITE_OK {
                while sqlite3_step(st) == SQLITE_ROW {
                    known[String(cString: sqlite3_column_text(st, 0))] = (sqlite3_column_double(st, 1), Int(sqlite3_column_int64(st, 2)))
                }
            }
            sqlite3_finalize(st)
            for path in known.keys where present[path] == nil { self.remove(path) }
            for (path, meta) in present {
                if let k = known[path], k.0 == meta.0, k.1 == meta.1 { continue }
                let parts = DocIndex.extract(URL(fileURLWithPath: path))
                self.exec("BEGIN")
                self.remove(path)
                var ins: OpaquePointer?
                sqlite3_prepare_v2(self.db, "INSERT INTO chunks(path, page, text) VALUES(?,?,?)", -1, &ins, nil)
                var n = 0
                for part in parts {
                    for chunk in DocIndex.chunks(part.text) {
                        sqlite3_bind_text(ins, 1, path, -1, self.TRANSIENT)
                        sqlite3_bind_int(ins, 2, Int32(part.page))
                        sqlite3_bind_text(ins, 3, chunk, -1, self.TRANSIENT)
                        sqlite3_step(ins); sqlite3_reset(ins)
                        n += 1
                        if n >= 4000 { break }
                    }
                }
                sqlite3_finalize(ins)
                var up: OpaquePointer?
                sqlite3_prepare_v2(self.db, "INSERT OR REPLACE INTO files(path, mtime, size) VALUES(?,?,?)", -1, &up, nil)
                sqlite3_bind_text(up, 1, path, -1, self.TRANSIENT)
                sqlite3_bind_double(up, 2, meta.0)
                sqlite3_bind_int64(up, 3, Int64(meta.1))
                sqlite3_step(up); sqlite3_finalize(up)
                self.exec("COMMIT")
            }
        }
    }

    private func remove(_ path: String) {
        for sql in ["DELETE FROM chunks WHERE path = ?", "DELETE FROM files WHERE path = ?"] {
            var st: OpaquePointer?
            sqlite3_prepare_v2(db, sql, -1, &st, nil)
            sqlite3_bind_text(st, 1, path, -1, TRANSIENT)
            sqlite3_step(st); sqlite3_finalize(st)
        }
    }

    // textul unui fișier, pe pagini (PDF) sau dintr-o bucată
    static func extract(_ u: URL, maxPages: Int = 2000) -> [(page: Int, text: String)] {
        let ext = u.pathExtension.lowercased()
        switch ext {
        case "pdf":
            guard let pdf = PDFDocument(url: u) else { return [] }
            return (0..<min(pdf.pageCount, maxPages)).compactMap { i in
                guard let s = pdf.page(at: i)?.string, !s.isEmpty else { return nil }
                return (i + 1, s)
            }
        case "rtf", "docx", "doc", "odt":
            let type: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : ext == "docx" ? .officeOpenXML : ext == "doc" ? .docFormat : .openDocument
            guard let a = try? NSAttributedString(url: u, options: [.documentType: type], documentAttributes: nil) else { return [] }
            return [(0, a.string)]
        case "html", "htm":
            guard let d = try? Data(contentsOf: u) else { return [] }
            var s = String(decoding: d, as: UTF8.self)
            for pat in ["(?is)<(script|style)[^>]*>.*?</\\1>", "(?s)<[^>]+>"] {
                s = s.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
            }
            s = s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            return [(0, s)]
        default:
            guard let d = try? Data(contentsOf: u) else { return [] }
            return [(0, String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? "")]
        }
    }

    // bucăți de ~1500 de caractere, tăiate la paragrafe
    static func chunks(_ text: String) -> [String] {
        var out: [String] = [], cur = ""
        let paras = text.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for p in paras {
            var p = Substring(p)
            while p.count > 1500 {
                if !cur.isEmpty { out.append(cur); cur = "" }
                out.append(String(p.prefix(1500))); p = p.dropFirst(1500)
            }
            if cur.count + p.count > 1500 { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n") + p
        }
        if cur.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 { out.append(cur) }
        return out
    }

    // cuvinte cheie → interogare FTS5: fiecare cuvânt OR, cu prefix pentru flexiuni (casa/casei/caselor)
    static func ftsQuery(_ s: String) -> String {
        let stop: Set<String> = ["care", "este", "sunt", "pentru", "despre", "the", "and", "what", "with", "din", "the", "unde", "cand", "când", "cum", "ce", "mai", "sau"]
        var seen = Set<String>(), terms: [String] = []
        let words = s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        for w in words where (w.count >= 3 || w.allSatisfy(\.isNumber)) && !stop.contains(w) && !seen.contains(w) {
            seen.insert(w)
            terms.append(w.count >= 6 ? "\"\(w.prefix(max(4, w.count - 2)))\"*" : "\"\(w)\"")
            if terms.count >= 12 { break }
        }
        return terms.joined(separator: " OR ")
    }

    func search(_ query: String, fallback: String, done: @escaping ([[String: Any]]) -> Void) {
        q.async {
            var out: [[String: Any]] = []
            for text in [query, fallback] where out.isEmpty {
                let fts = DocIndex.ftsQuery(text)
                guard !fts.isEmpty, self.db != nil else { continue }
                var st: OpaquePointer?
                let sql = "SELECT path, page, text FROM chunks WHERE chunks MATCH ? ORDER BY bm25(chunks) LIMIT 6"
                guard sqlite3_prepare_v2(self.db, sql, -1, &st, nil) == SQLITE_OK else { continue }
                sqlite3_bind_text(st, 1, fts, -1, self.TRANSIENT)
                while sqlite3_step(st) == SQLITE_ROW {
                    let path = String(cString: sqlite3_column_text(st, 0))
                    let page = Int(sqlite3_column_int(st, 1))
                    let name = (path as NSString).lastPathComponent
                    out.append(["title": page > 0 ? "\(name) · pag. \(page)" : name,
                                "url": URL(fileURLWithPath: path).absoluteString,
                                "content": String(cString: sqlite3_column_text(st, 2)),
                                "kind": "doc"])
                }
                sqlite3_finalize(st)
            }
            if DocIndex.wholeMac {
                let mac = self.searchMac(query.isEmpty ? fallback : query)
                out = Array(out.prefix(mac.isEmpty ? 6 : 3)) + mac
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    // MARK: tot Mac-ul, prin indexul Spotlight (mdfind); citim doar fișierele găsite
    static var wholeMac: Bool {
        get { UserDefaults.standard.object(forKey: "docsWholeMac") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "docsWholeMac") }
    }
    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }

    static func terms(_ s: String) -> [String] {
        let stop: Set<String> = ["care", "este", "sunt", "pentru", "despre", "and", "what", "with", "din", "the", "unde", "cand",
                                 "cum", "mai", "sau", "documente", "documentele", "fisier", "fisierul", "fisierele", "mele", "meu", "mea",
                                 "spune", "gaseste", "cauta", "vreau", "ceva", "toate", "unei", "unui", "lui", "fost", "avea", "are"]
        var seen = Set<String>(), out: [String] = []
        for w in fold(s).split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        where (w.count >= 3 || (w.count >= 2 && w.allSatisfy(\.isNumber))) && !stop.contains(w) && !seen.contains(w) {
            seen.insert(w); out.append(w)
            if out.count >= 6 { break }
        }
        return out
    }

    private func mdfind(_ query: String) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", FileManager.default.homeDirectoryForCurrentUser.path, query]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(3000).map(String.init)
    }

    func searchMac(_ text: String) -> [[String: Any]] {
        let ts = DocIndex.terms(text)
        guard !ts.isEmpty else { return [] }
        let stem = { (w: String) in w.count >= 8 ? String(w.prefix(w.count - 2)) : w.count >= 6 ? String(w.dropLast()) : w }
        let clause = { (w: String) in "(kMDItemTextContent == \"\(stem(w))*\"cdw || kMDItemFSName == \"*\(stem(w))*\"cd)" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let skip = ["/Library/", "/.Trash/", "/node_modules/", "/.git/", "/site-packages/", "/.venv/", "/venv/", "/Pods/",
                    "/DerivedData/", "/.cache/", "/build/", "/dist/", "/contrib/", "/vendor/", "/third_party/",
                    "/libs/", "/lib/", "/include/", "/deps/", "/external/", "/.app/", ".app/", "/target/", "/out/", folder.path + "/", home + "/Documents/local-llm/"]
        let ok = { (path: String) -> Bool in
            DocIndex.exts.contains((path as NSString).pathExtension.lowercased())
                && !skip.contains { path.contains($0) } && !path.split(separator: "/").contains { $0.hasPrefix(".") }
                && !["license", "licence", "readme", "changelog", "copying", "notice", "authors", "contributing", "patents"]
                    .contains { DocIndex.fold((path as NSString).lastPathComponent).hasPrefix($0) }
        }
        // întâi toate cuvintele (AND); dacă iese prea puțin, cele mai lungi 3 (OR)
        var paths = mdfind(ts.map(clause).joined(separator: " && ")).filter(ok)
        if paths.count < 3 {
            let longest = ts.sorted { $0.count > $1.count }.prefix(3)
            paths += mdfind(longest.map(clause).joined(separator: " || ")).filter { ok($0) && !paths.contains($0) }
        }
        guard !paths.isEmpty else { return [] }
        // ordinea: câte cuvinte apar în nume, apoi cele modificate recent
        let fm = FileManager.default
        func mtime(_ p: String) -> Double { ((try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0 }
        func size(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.size] as? Int) ?? 0 }
        let ranked = paths.prefix(300).map { p -> (String, Int, Double) in
            let n = DocIndex.fold((p as NSString).lastPathComponent)
            // documentele „adevărate” (PDF, Word…) înaintea fișierelor text/cod
            let real = ["pdf", "docx", "doc", "rtf", "odt"].contains((p as NSString).pathExtension.lowercased()) ? 1 : 0
            return (p, ts.filter { n.contains(stem($0)) }.count * 2 + real, mtime(p))
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 > $1.2 }
        // citim maximum 10 fișiere, ~5 secunde; păstrăm cea mai bună bucată din fiecare
        let t0 = Date()
        var hits: [(score: Int, item: [String: Any])] = []
        for (path, nameHits, _) in ranked.prefix(10) where size(path) < 40_000_000 {
            if Date().timeIntervalSince(t0) > 5 { break }
            let u = URL(fileURLWithPath: path)
            var best: (Int, Int, String) = (0, 0, "")
            for part in DocIndex.extract(u, maxPages: 150) {
                for chunk in DocIndex.chunks(part.text) {
                    let f = DocIndex.fold(chunk)
                    var distinct = 0, total = 0
                    for t in ts {
                        let n = f.components(separatedBy: stem(t)).count - 1
                        if n > 0 { distinct += 1; total += min(n, 5) }
                    }
                    let sc = distinct * 10 + total
                    if sc > best.0 { best = (sc, part.page, chunk) }
                }
            }
            guard best.0 > 0 || nameHits > 0 else { continue }
            let name = u.lastPathComponent
            let dir = (u.deletingLastPathComponent().path).replacingOccurrences(of: home, with: "~")
            hits.append((best.0 + nameHits * 8, ["title": best.1 > 0 ? "\(name) · pag. \(best.1)" : name, "url": u.absoluteString,
                                                   "content": best.2.isEmpty ? "(fișier găsit după nume: \(name))" : best.2,
                                                   "kind": "doc", "dir": dir]))
        }
        return hits.sorted { $0.score > $1.score }.prefix(4).map(\.item)
    }
}

// MARK: dictare: Whisper local (mlx-whisper, src/transcribe.py) pornit la nevoie

final class Voice: NSObject {
    let root: String
    var recorder: AVAudioRecorder?
    var file: URL?
    let port = 8082
    var python: String { root + "/runtime/whisper-venv/bin/python" }

    init(root: String) { self.root = root }

    var installed: Bool {
        FileManager.default.isExecutableFile(atPath: python)
            && FileManager.default.fileExists(atPath: root + "/src/transcribe.py")
    }

    func start(reply: @escaping ([String: Any]) -> Void) {
        guard installed else {
            reply(["error": "Dictarea nu e instalată. Rulează în Terminal: ./install-quick.sh --voice"]); return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    if ok { self.start(reply: reply) }
                    else { reply(["error": "Fără acces la microfon."]) }
                }
            }
            return
        default:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            reply(["error": "Microfonul e blocat pentru Chat Rapid: permite-l în System Settings › Privacy › Microphone."]); return
        }
        ensureServer()
        let u = URL(fileURLWithPath: NSTemporaryDirectory() + "chatrapid-voice.wav")
        try? FileManager.default.removeItem(at: u)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let r = try AVAudioRecorder(url: u, settings: settings)
            guard r.record() else { reply(["error": "Nu pot porni înregistrarea."]); return }
            recorder = r; file = u
            reply(["ok": true])
        } catch { reply(["error": "Microfon: \(error.localizedDescription)"]) }
    }

    func cancel() { recorder?.stop(); recorder = nil }

    func stop(reply: @escaping ([String: Any]) -> Void) {
        guard let r = recorder, let u = file else { reply(["error": "Nu înregistrez."]); return }
        let secs = r.currentTime
        r.stop(); recorder = nil
        if secs < 0.4 { reply(["text": ""]); return }
        guard let audio = try? Data(contentsOf: u) else { reply(["error": "Înregistrare goală."]); return }
        waitReady(deadline: Date().addingTimeInterval(90)) { ok in
            guard ok else { reply(["error": "Serverul de dictare nu a pornit (vezi logs/whisper.log)."]); return }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(self.port)/transcribe")!)
            req.httpMethod = "POST"
            req.httpBody = audio
            req.timeoutInterval = 120
            URLSession.shared.dataTask(with: req) { data, _, err in
                var out: [String: Any] = ["error": err?.localizedDescription ?? "Transcriere eșuată."]
                if let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    out = j["text"] != nil ? ["text": j["text"]!, "language": j["language"] ?? ""] : ["error": j["error"] ?? "eroare"]
                }
                DispatchQueue.main.async { reply(out) }
            }.resume()
        }
    }

    func health(_ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        req.timeoutInterval = 1
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            done((resp as? HTTPURLResponse)?.statusCode == 200)
        }.resume()
    }

    var starting = false
    func ensureServer() {
        health { up in
            DispatchQueue.main.async {
                guard !up, !self.starting else { return }
                self.starting = true
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = ["-c", "cd \"$0\" && exec \"$1\" src/transcribe.py --port \"$2\" >> logs/whisper.log 2>&1",
                               self.root, self.python, String(self.port)]
                p.terminationHandler = { _ in DispatchQueue.main.async { self.starting = false } }
                do { try p.run() } catch { self.starting = false }
            }
        }
    }

    func waitReady(deadline: Date, done: @escaping (Bool) -> Void) {
        health { up in
            if up { DispatchQueue.main.async { done(true) }; return }
            if Date() > deadline { DispatchQueue.main.async { done(false) }; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if !self.starting { self.ensureServer() }
                self.waitReady(deadline: deadline, done: done)
            }
        }
    }
}

// bandă de sus: trage ca să muți fereastra
final class DragStrip: NSView {
    var onDouble: (() -> Void)?
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { onDouble?(); return }
        window?.performDrag(with: e)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// colțul dreapta-jos: trage ca să schimbi lățimea și înălțimea maximă
final class ResizeGrip: NSView {
    var onResize: ((NSRect, CGFloat, CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private var start = NSPoint.zero, startFrame = NSRect.zero
    override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; startFrame = window?.frame ?? .zero }
    override func mouseDragged(with e: NSEvent) {
        let p = NSEvent.mouseLocation
        onResize?(startFrame, p.x - start.x, start.y - p.y)
    }
    override func mouseUp(with e: NSEvent) { onEnd?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        NSColor.secondaryLabelColor.withAlphaComponent(0.5).setStroke()
        for k in [5.0, 9.0, 13.0] {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: bounds.maxX - 4, y: 4 + 13 - k + 0))
            p.line(to: NSPoint(x: bounds.maxX - 4 - k, y: 4))
            p.lineWidth = 1.2
            p.stroke()
        }
    }
}

// BEGIN STREAM
// Cereri de chat cu streaming făcute din Swift (nu din pagină): procesele modelelor refuză cererile
// venite din browser, iar anularea aici închide conexiunea direct, deci generarea se oprește imediat.
final class Streamer: NSObject, URLSessionDataDelegate {
    weak var web: WKWebView?
    var session: URLSession!
    var tasks: [Int: String] = [:]          // taskIdentifier → id din JS
    var byId: [String: URLSessionDataTask] = [:]

    init(web: WKWebView) {
        super.init()
        self.web = web
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 600
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }

    func start(id: String, url: String, body: String) {
        guard let u = URL(string: url) else { js("streamEnd", id, "URL invalid"); return }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body.data(using: .utf8)
        let t = session.dataTask(with: req)
        tasks[t.taskIdentifier] = id
        byId[id] = t
        t.resume()
    }

    func cancel(id: String) {
        byId[id]?.cancel()
    }

    func js(_ fn: String, _ args: Any...) {
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let a = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.\(fn) && \(fn)(...\(a))")
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let id = tasks[dataTask.taskIdentifier] {
            js("streamStart", id, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        completionHandler(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let id = tasks[dataTask.taskIdentifier] { js("streamChunk", id, data.base64EncodedString()) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = tasks.removeValue(forKey: task.taskIdentifier) else { return }
        byId[id] = nil
        if (error as NSError?)?.code == NSURLErrorCancelled { return }
        js("streamEnd", id, error?.localizedDescription ?? "")
    }
}
// END STREAM

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
