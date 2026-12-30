// Chat Rapid: fereastră tip Spotlight pentru modelul local, deschisă cu ⌥Space.
// Compilat de install-quick.sh. Interfața e în index.html (WKWebView).
import Cocoa
import WebKit
import Carbon.HIToolbox
import ApplicationServices
import AVFoundation
import PDFKit
import UserNotifications
import ScreenCaptureKit
import Vision
import CoreAudio
import EventKit
import NaturalLanguage

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// Chat Rapid Lite (make-lite.sh): fără modele locale, doar Gemini cu cheia ta; date separate de aplicația completă
let LITE = Bundle.main.object(forInfoDictionaryKey: "ChatRapidLite") as? Bool ?? (ProcessInfo.processInfo.environment["CHATRAPID_LITE"] == "1")
let APP_NAME = LITE ? "Chat Rapid Lite" : "Chat Rapid"
// fără cache și cookie-uri pe disc: căutările sunt în URL și ar rămâne acolo și după ce ștergi chatul
let net = URLSession(configuration: .ephemeral)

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
    var autoAskItem = NSMenuItem()
    var autoAsk: Bool {
        get { UserDefaults.standard.object(forKey: "autoAskSelection") as? Bool ?? !LITE }     // Lite: textul selectat nu pleacă la Google fără ↵
        set { UserDefaults.standard.set(newValue, forKey: "autoAskSelection") }
    }
    var voice: Voice!
    var dictation: Dictation!
    lazy var speaker: Speaker = { let s = Speaker(); s.app = self; return s }()   // răspunsurile citite cu voce
    lazy var agenda = Agenda()                                                     // Calendar și Reminders
    lazy var embedder = Embedder(root: root)                                       // căutare după sens în istoric
    lazy var histVec: HistVec = { let h = HistVec(base: support, emb: embedder); h.app = self; return h }()
    var speakItems: [NSMenuItem] = []
    // citirea cu voce a răspunsurilor: 0 = oprită, 1 = după întrebările puse cu vocea (⌥Space ținut), 2 = mereu
    var speakMode: Int {
        get { UserDefaults.standard.object(forKey: "speakMode") as? Int ?? (LITE ? 0 : 1) }     // Lite n-are întrebări cu vocea
        set { UserDefaults.standard.set(newValue, forKey: "speakMode"); callJS("setSpeakMode", newValue) }
    }
    var dictItem = NSMenuItem(), cleanItem = NSMenuItem(), meetItem = NSMenuItem()
    var meeting: Meeting?                  // înregistrarea unei ședințe (⌘⇧M în fereastră sau din meniu)
    var targetApp: NSRunningApplication?   // aplicația din față la ⌥Space: aici se pune răspunsul
    var busyCount = 0
    var working = false                    // un răspuns e în lucru (iconiță diferită)
    var workActivity: NSObjectProtocol?    // cât lucrează: fără App Nap (panoul ascuns nu încetinește răspunsul / sarcina)
    lazy var notes: UNUserNotificationCenter? = Bundle.main.bundleIdentifier == nil ? nil : {
        let c = UNUserNotificationCenter.current(); c.delegate = self; return c
    }()
    let support: URL = {
        let u = ProcessInfo.processInfo.environment["CHATRAPID_SUPPORT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(APP_NAME, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    var grabSelection: Bool {
        get { UserDefaults.standard.object(forKey: "grabSelection") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "grabSelection") }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if LITE { paintMenu(); return }
        memLine.title = String(format: "   Wired memory (model + system): %.1f GB", Self.memInfo()["wiredGB"] as? Double ?? 0)      // „wired” = practic modelul de pe GPU
        paintMenu(); refreshModels()
    }
    // mărimea și poziția alese de utilizator (trage de sus / din colțul dreapta-jos)
    var width: CGFloat = CGFloat(max(520, UserDefaults.standard.object(forKey: "panelWidth") as? Double ?? 760))
    var userMaxH: CGFloat? = (UserDefaults.standard.object(forKey: "panelMaxH") as? Double).map { CGFloat($0) }
    var savedTopLeft: NSPoint? {
        get { guard let a = UserDefaults.standard.array(forKey: "panelTopLeft") as? [Double], a.count == 2 else { return nil }
              return NSPoint(x: a[0], y: a[1]) }
        set { UserDefaults.standard.set(newValue.map { [Double($0.x), Double($0.y)] }, forKey: "panelTopLeft") }
    }
    var movingProgrammatically = false
    let root = Bundle.main.object(forInfoDictionaryKey: "LLMRoot") as? String
        ?? ProcessInfo.processInfo.environment["LLMROOT"] ?? ""

    func applicationWillTerminate(_ note: Notification) { embedder.stop() }

    func applicationDidFinishLaunching(_ note: Notification) {
        URLCache.shared.removeAllCachedResponses()        // ce au lăsat versiunile vechi, care foloseau cache-ul comun
        voice = Voice(root: root)
        dictation = Dictation(app: self)
        if !LITE { dictation.install() }
        _ = notes
        buildMenu()
        buildPanel()
        // chaturile neatinse de 14 zile se micșorează singure, o dată pe zi
        let base = support
        let slimOld = { DispatchQueue.global(qos: .background).async { History.compact(in: base) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: slimOld)
        Timer.scheduledTimer(withTimeInterval: 86400, repeats: true) { _ in slimOld() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // sarcinile programate (⌘J): pagina verifică în fiecare minut dacă are ceva de rulat; după trezire, imediat ce e rețea
        let tick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.callJS("tick") }
        tick.tolerance = 10
        RunLoop.main.add(tick, forMode: .common)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self?.callJS("tick") }
        }
        buildStatusItem()
        registerHotKey()
        // pune aplicația (cu semnătura curentă) în lista Accessibility și cere aprobarea
        // Lite: permisiunea e opțională, o cerem singuri o singură dată (apoi doar din meniu)
        if grabSelection && !AXIsProcessTrusted() && !(LITE && UserDefaults.standard.bool(forKey: "askedAccess")) {
            UserDefaults.standard.set(true, forKey: "askedAccess"); askAccessibility()
        }
    }

    // ⌘C/⌘V/⌘A/⌘Z funcționează doar dacă există un meniu Edit.
    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide", action: #selector(hidePanel), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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

        // fundalul: Liquid Glass pe macOS 26 (blur clasic pe sisteme mai vechi, opac cu „Reduce transparency”);
        // pagina stă deasupra, transparentă
        let blur = NSView()
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 18
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.5
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        panel.contentView = blur
        applyBackdrop()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.applyBackdrop() }

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "app")
        cfg.userContentController.addUserScript(WKUserScript(source: "document.documentElement.dataset.backdrop = '\(backdropKind)'",
                                                             injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: blur.bounds, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self
        web.uiDelegate = self
        blur.addSubview(web)
        streamer = Streamer(web: web)

        // bandă invizibilă sus pentru mutat fereastra (dublu-click = înapoi la mijloc)
        strip = DragStrip(frame: NSRect(x: 0, y: blur.bounds.height - 14, width: blur.bounds.width, height: 14))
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
        askItem = add("Quick ask  (⌥Space)", #selector(showPanel))
        _ = add("Put selection into chat, don't send  (⌃⌥Space)", #selector(selectionToInput))
        _ = add("Snip screen into chat  (Tab+⌥+Space)", #selector(snipToChat))
        _ = add("Open full window  (⌘E in the chat)", #selector(openFullChat))
        let webItem = add("Open WebUI in the browser (old chat)", #selector(openWebUI))
        m.addItem(.separator())
        item9 = add("Load fast model (9B)", #selector(load9))
        item27 = add("Load smart model (27B)", #selector(load27))
        itemUnload = add("Unload model (free memory)", #selector(unloadAll))
        m.addItem(.separator())
        itemServer = add("Stop everything (server + UI)", #selector(toggleServer))
        m.addItem(.separator())
        selItem = add("Grab selected text on ⌥Space", #selector(toggleGrab))
        autoAskItem = add("…and ask it right away in a new chat", #selector(toggleAutoAsk))
        meetItem = add("Record a meeting (your mic + the call's sound)", #selector(toggleMeeting))
        dictItem = add("Dictate into any app  (hold right ⌥)", #selector(toggleDictate))
        cleanItem = add("…clean up the text with AI (uses the loaded model)", #selector(toggleCleanup))
        let speakMenu = NSMenu()
        for (k, t) in ["Off", "After questions asked by voice (hold ⌥Space)", "Always"].enumerated() {
            let it = NSMenuItem(title: t, action: #selector(setSpeak(_:)), keyEquivalent: "")
            it.target = self; it.tag = k; speakMenu.addItem(it); speakItems.append(it)
        }
        speakMenu.addItem(.separator())
        let tip = NSMenuItem(title: "Better voices: System Settings › Accessibility › Spoken Content › System voice › Manage Voices…",
                             action: #selector(openVoiceSettings), keyEquivalent: "")
        tip.target = self; speakMenu.addItem(tip)
        let speakRoot = NSMenuItem(title: "Read answers aloud", action: nil, keyEquivalent: "")
        speakRoot.submenu = speakMenu; m.addItem(speakRoot)
        _ = add("Reset window position and size", #selector(resetPlacement))
        m.addItem(.separator())
        let quit = NSMenuItem(title: "Quit \(APP_NAME)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        m.addItem(quit)
        m.delegate = self
        statusItem.menu = m
        paintMenu()
        if LITE {
            for it in [memLine, webItem, item9, item27, itemUnload, itemServer, meetItem, dictItem, cleanItem] { it.isHidden = true }
            speakItems[1].isHidden = true
            let k = NSMenuItem(title: "Google API key…", action: #selector(editKey), keyEquivalent: "")
            k.target = self; m.insertItem(k, at: m.index(of: webItem))
            // fără linii despărțitoare una după alta
            var prev = false
            for it in m.items where !it.isHidden { if it.isSeparatorItem && prev { it.isHidden = true } else { prev = it.isSeparatorItem } }
            return
        }
        refreshModels()
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.refreshModels() }
    }

    @objc func editKey() { showPanel(); callJS("editKey") }

    func refreshModels() {
        if LITE { return }
        var req = URLRequest(url: URL(string: api + "/v1/models")!)
        req.timeoutInterval = 2
        net.dataTask(with: req) { [weak self] data, _, _ in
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
        case "unload": return !models.values.contains { $0 == "loaded" || $0 == "loading" || $0 == "sleeping" }
        case "start": return serverUp
        case "stop": return !serverUp
        default: return true
        }
    }

    var loadedModel: String? { models.first { $0.value == "loaded" }?.key }

    // pentru Auto: presiunea pe memorie (1 normal, 2 avertisment, 4 critic), memoria disponibilă, wired, swap
    static func memInfo() -> [String: Any] {
        func level(_ n: String) -> Int { var v: Int32 = 0; var sz = MemoryLayout<Int32>.size; return sysctlbyname(n, &v, &sz, nil, 0) == 0 ? Int(v) : 1 }
        var st = vm_statistics64()
        var cnt = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &st) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(cnt)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &cnt) } }
        var sw = xsw_usage(); var ssz = MemoryLayout<xsw_usage>.size
        let gb = 1_073_741_824.0, page = Double(vm_kernel_page_size)
        let avail = kr == KERN_SUCCESS ? Double(UInt64(st.free_count) + UInt64(st.inactive_count) + UInt64(st.speculative_count)) * page / gb : 0
        return ["pressure": level("kern.memorystatus_vm_pressure_level"), "availGB": avail,
                "wiredGB": kr == KERN_SUCCESS ? Double(st.wire_count) * page / gb : 0,
                "swapGB": sysctlbyname("vm.swapusage", &sw, &ssz, nil, 0) == 0 ? Double(sw.xsu_used) / gb : 0,
                "totalGB": Double(ProcessInfo.processInfo.physicalMemory) / gb]
    }

    func setBusy(_ action: String) {
        busyAction = action
        paintMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            if self?.busyAction == action { self?.busyAction = nil; self?.paintMenu() }
        }
    }

    func paintMenu() {
        let name = ["qwen-9b": "Fast (9B)", "qwen-27b": "Smart (27B)"]
        var symbol = "sparkles"
        if let b = busyAction {
            statusLine.title = b == "stop" ? "◌ Stopping…" : b == "start" ? "◌ Starting server…" : b == "unload" ? "◌ Freeing memory…" : "◌ Loading model…"
            symbol = "hourglass"
        } else if !serverUp {
            statusLine.title = "○ Stopped"
            symbol = "moon.zzz"
        } else if let m = loadedModel {
            statusLine.title = "● Running: \(name[m] ?? m)"
            symbol = working ? "ellipsis.bubble" : "sparkles"
        } else if models.values.contains("loading") {
            statusLine.title = "◌ Loading model…"
            symbol = "hourglass"
        } else {
            let sleeping = models.first { $0.value == "sleeping" }?.key
            statusLine.title = sleeping != nil ? "○ \(name[sleeping!] ?? "") asleep (mostly freed)" : "○ No model in memory"
            symbol = "moon.zzz"
        }
        if LITE { statusLine.title = "Gemini, with your key"; symbol = working ? "ellipsis.bubble" : "sparkles" }
        if meeting?.on == true { symbol = "record.circle" }
        if dictation?.inUse == true { symbol = "mic.fill" }
        meetItem.title = meeting?.on == true ? "■ Stop the meeting → make the notes" : meeting?.stopping == true ? "◌ Transcribing the end of the meeting…"
            : "Record a meeting (your mic + the call's sound)"
        meetItem.isEnabled = meeting?.stopping != true
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Chat Rapid")
        statusItem.button?.image?.isTemplate = true

        let busy = busyAction != nil
        item9.state = models["qwen-9b"] == "loaded" ? .on : .off
        item27.state = models["qwen-27b"] == "loaded" ? .on : .off
        item9.isEnabled = !busy && models["qwen-9b"] != "loaded" && (models["qwen-9b"] != nil || !serverUp)
        item27.isEnabled = !busy && models["qwen-27b"] != "loaded" && (models["qwen-27b"] != nil || !serverUp)
        itemUnload.isEnabled = !busy && serverUp && models.values.contains { $0 == "loaded" || $0 == "loading" || $0 == "sleeping" }
        itemServer.title = serverUp ? "Stop everything (server + UI)" : "Start server (no model)"
        itemServer.isEnabled = !busy

        let trusted = AXIsProcessTrusted()
        selItem.state = grabSelection && trusted ? .on : .off
        selItem.title = grabSelection && !trusted ? "Grab selected text on ⌥Space (needs permission…)"
                                                  : "Grab selected text on ⌥Space"
        autoAskItem.state = autoAsk ? .on : .off
        autoAskItem.isEnabled = grabSelection
        if let d = dictation {
            dictItem.state = d.enabled ? .on : .off
            dictItem.title = !voice.installed ? "Dictate into any app  (needs ./install-quick.sh --voice)"
                : d.enabled && !trusted ? "Dictate into any app  (hold right ⌥; needs permission…)" : "Dictate into any app  (hold right ⌥)"
            cleanItem.state = d.cleanup ? .on : .off
            for it in speakItems { it.state = it.tag == speakMode ? .on : .off }
            cleanItem.isEnabled = d.enabled
        }
    }
    func paintIcon() { if statusItem != nil { paintMenu() } }

    @objc func toggleDictate() {
        dictation.enabled.toggle()
        if dictation.enabled && !AXIsProcessTrusted() { askAccessibility() }
        paintMenu()
    }
    @objc func toggleCleanup() { dictation.cleanup.toggle(); paintMenu() }
    @objc func setSpeak(_ it: NSMenuItem) { speakMode = it.tag; if it.tag == 0 { speaker.stop() }; paintMenu() }
    @objc func openVoiceSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!)
    }

    @objc func toggleAutoAsk() { autoAsk.toggle(); paintMenu() }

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

    func post(_ path: String, _ model: String) {
        var req = URLRequest(url: URL(string: api + path)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var b: [String: Any] = ["model": model]
        if path.hasPrefix("/v1/") { b["max_tokens"] = 1; b["messages"] = [["role": "user", "content": "."]] }
        req.httpBody = try? JSONSerialization.data(withJSONObject: b)
        req.timeoutInterval = 120
        net.dataTask(with: req) { [weak self] _, _, _ in
            DispatchQueue.main.async { self?.refreshModels() }
        }.resume()
    }

    func load(_ model: String) {
        setBusy("load:" + model)
        if serverUp {
            // celălalt model iese singur din memorie; unul adormit se trezește doar cu o cerere
            post(models[model] == "sleeping" ? "/v1/chat/completions" : "/models/load", model)
        } else {
            runScript("start-chat.sh --no-open", env: model == "qwen-9b" ? "MODEL=9b" : "")
        }
        web.evaluateJavaScript("window.setModel && setModel('\(model)')")
    }

    @objc func load9() { load("qwen-9b") }
    @objc func load27() { load("qwen-27b") }

    @objc func unloadAll() {
        setBusy("unload")
        for (id, st) in models where st == "loaded" || st == "loading" || st == "sleeping" { post("/models/unload", id) }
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
            if hk.id == 4 {      // ⌃⌥Space: selecția intră în chat, fără trimitere
                if pressed { DispatchQueue.main.async { me.selectionToInput() } }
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
            askItem.title = "Quick ask  (⌥Space is used by another app)"
            NSLog("Chat Rapid: nu pot înregistra ⌥Space (\(status))")
        }
        let id2 = EventHotKeyID(signature: OSType(0x51434854), id: 2)
        if RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | shiftKey), id2,
                               GetApplicationEventTarget(), 0, &snipKeyRef) != noErr {
            NSLog("Chat Rapid: nu pot înregistra ⌥⇧Space")
        }
        // Tab + ⌥ + Space (în orice ordine): Tab doar se observă (monitor pasiv), deci ⌥Tab ajunge normal în aplicații;
        // doar dacă ⌥Space e deja ținut, Tab-ul care pornește decuparea nu mai ajunge în panou
        let tabEvent: (NSEvent) -> Bool = { [weak self] e in
            guard let self = self, e.keyCode == UInt16(kVK_Tab) else { return false }
            if e.type == .keyUp { self.tabDown = false; return false }
            guard e.modifierFlags.contains(.option), !e.modifierFlags.contains(.command), !e.modifierFlags.contains(.control) else { return false }
            let snip = self.keyDown
            self.tabPressed()
            return snip
        }
        tabMonitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in _ = tabEvent(e) } as Any)
        tabMonitors.append(NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in tabEvent(e) ? nil : e } as Any)
        let id4 = EventHotKeyID(signature: OSType(0x51434854), id: 4)
        if RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | controlKey), id4,
                               GetApplicationEventTarget(), 0, &inputKeyRef) != noErr {
            NSLog("Chat Rapid: nu pot înregistra ⌃⌥Space")
        }
    }

    // ⌃⌥Space: textul selectat ajunge în chatul curent (scurt → în câmpul de scris, lung → atașat), nu se trimite
    var inputKeyRef: EventHotKeyRef?
    @objc func selectionToInput() {
        dictation?.interrupt()
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            targetApp = front
            callJS("setTarget", front.localizedName ?? "")
            capturePage(front)
        }
        captureSelection(force: true) { [weak self] text, app in
            guard let self = self else { return }
            self.showPanel()
            if let text = text { self.callJS("putInput", text, app ?? "") }
        }
    }

    // Tab+⌥+Space sau ⌥⇧Space: selecție de ecran (ca ⌘⇧4) → imaginea apare atașată în panou, gata de întrebat
    var snipKeyRef: EventHotKeyRef?, tabMonitors: [Any] = []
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
        dictation?.interrupt()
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
    var pendingAsk: (String, String)?     // selecția prinsă la ⌥Space: se trimite la eliberare (sau devine context la dictare)

    func hotPressed() {
        if keyDown { return }          // repetarea tastei
        dictation?.interrupt()
        keyDown = true
        pendingAsk = nil
        if tabDown && Date().timeIntervalSince(tabAt) < 5 {   // Tab + ⌥ + Space
            spaceUsedForSnip = true
            snipToChat()
            return
        }
        holding = false
        hideOnRelease = panel.isVisible && panel.isKeyWindow
        if !hideOnRelease { toggle() }
        if LITE { return }            // ținut apăsat = dictare, care are nevoie de Whisper local
        let t = DispatchWorkItem { [weak self] in
            guard let self = self, self.keyDown else { return }
            self.holding = true
            self.hideOnRelease = false
            if !self.panel.isVisible || !self.panel.isKeyWindow { self.showPanel() }
            if let p = self.pendingAsk { self.pendingAsk = nil; self.callJS("setContext", p.0, p.1) }
            self.callJS("voiceHold")
        }
        holdTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: t)
    }

    func hotReleased() {
        keyDown = false
        if spaceUsedForSnip { spaceUsedForSnip = false; pendingAsk = nil; holdTimer?.cancel(); holdTimer = nil; return }
        holdTimer?.cancel(); holdTimer = nil
        if holding { holding = false; callJS("voiceRelease"); return }
        if let p = pendingAsk { pendingAsk = nil; callJS("autoAsk", p.0, p.1) }
        if hideOnRelease { hideOnRelease = false; hidePanel() }
    }

    func toggle() {
        if panel.isVisible && panel.isKeyWindow { hidePanel(); return }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            targetApp = front
            callJS("setTarget", front.localizedName ?? "")
            capturePage(front)
        }
        captureSelection { [weak self] text, app in
            guard let self = self, !self.snipping else { return }      // Tab+⌥+Space între timp: nu acoperim captura
            self.showPanel()
            guard let text = text else { return }
            if !self.autoAsk || self.holding { self.callJS("setContext", text, app ?? "") }
            else if self.keyDown { self.pendingAsk = (text, app ?? "") }   // încă ții tasta: decide la eliberare
            else { self.callJS("autoAsk", text, app ?? "") }
        }
    }

    var backdrop: NSView?
    var backdropKind = ""          // glass / blur / opaque (pentru pagină și teste)
    func applyBackdrop() {
        guard let host = panel?.contentView else { return }
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || ProcessInfo.processInfo.environment["CHATRAPID_OPAQUE"] == "1"
        let r: CGFloat = full ? 12 : 18
        let v: NSView
        if opaque {
            v = NSView(); v.wantsLayer = true; v.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 1).cgColor
            backdropKind = "opaque"
        } else if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = r
            g.tintColor = NSColor(calibratedWhite: 0.04, alpha: 0.62)     // închis: textul alb rămâne lizibil pe orice fundal
            v = g; backdropKind = "glass"
        } else {
            let b = NSVisualEffectView()
            b.material = .hudWindow; b.appearance = NSAppearance(named: .vibrantDark)
            b.blendingMode = .behindWindow; b.state = .active
            v = b; backdropKind = "blur"
        }
        v.frame = host.bounds
        v.autoresizingMask = [.width, .height]
        backdrop?.removeFromSuperview()
        host.addSubview(v, positioned: .below, relativeTo: nil)
        backdrop = v
        host.layer?.cornerRadius = r
        if web != nil { callJS("setBackdrop", backdropKind) }
    }

    func callJS(_ fn: String, _ args: Any...) {
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let a = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.\(fn) && \(fn)(...\(a))")
    }

    // Textul selectat în aplicația din față: întâi prin Accessibility, altfel cu un ⌘C simulat
    // (clipboardul de dinainte e pus la loc). Necesită permisiunea Accessibility.
    // MARK: pagina deschisă în browserul din față → chip „+ page” în chat (⌘L o atașează)
    static let browsers: [String: Bool] = [          // true = dialectul Safari (current tab), false = Chromium (active tab)
        "com.apple.Safari": true, "com.apple.SafariTechnologyPreview": true,
        "com.google.Chrome": false, "com.google.Chrome.beta": false, "com.google.Chrome.canary": false,
        "com.brave.Browser": false, "com.microsoft.edgemac": false, "company.thebrowser.Browser": false,
        "com.vivaldi.Vivaldi": false, "org.chromium.Chromium": false, "com.operasoftware.Opera": false,
    ]
    // aplicații din care nu citim niciodată fereastra (parole)
    static let privateApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
        "in.sinew.Enpass-Desktop", "org.keepassxc.keepassxc", "com.keepassium.app",
    ]
    var pageProc: Process?
    var pageGen = 0          // crește la fiecare ⌥Space: rezultatele întârziate ale unei apăsări vechi se ignoră
    func capturePage(_ app: NSRunningApplication) {
        pageProc?.terminate(); pageProc = nil
        pageGen += 1
        let gen = pageGen
        guard let bid = app.bundleIdentifier, let safari = Self.browsers[bid] else { captureWindow(app, gen); return }
        let pid = Int(app.processIdentifier), name = app.localizedName ?? ""
        let tab = safari ? "current tab of front window" : "active tab of front window"
        let title = safari ? "name" : "title"
        let script = "tell application id \"\(bid)\"\nif (count of windows) is 0 then return \"\"\n" +
                     "return (URL of \(tab)) & linefeed & (\(title) of \(tab))\nend tell"
        // osascript separat: nu blochează fereastra (prima dată macOS cere permisiunea „să controleze <browser>”)
        let p = Process(), outPipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            let r = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let lines = r.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
            let url = proc.terminationStatus == 0 ? lines.first ?? "" : ""
            let t = lines.dropFirst().joined(separator: " ")
            DispatchQueue.main.async {
                guard let self = self, self.pageProc === proc, self.pageGen == gen else { return }
                self.pageProc = nil
                // fără adresă (permisiune refuzată, nicio fereastră…): măcar fereastra, ca la orice aplicație
                if url.isEmpty { self.captureWindow(app, gen) } else { self.callJS("setPage", url, t, name, pid) }
            }
        }
        pageProc = p
        do { try p.run() } catch { pageProc = nil; captureWindow(app, gen) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if p.isRunning { p.terminate() } }
    }

    // MARK: fereastra din față (orice aplicație) → chip „+ window: App – titlu”; textul se citește doar la cerere
    func captureWindow(_ app: NSRunningApplication, _ gen: Int) {
        guard let bid = app.bundleIdentifier, !Self.privateApps.contains(bid), AXIsProcessTrusted() else { callJS("setPage", ""); return }
        let pid = app.processIdentifier, name = app.localizedName ?? ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ax = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(ax, 0.5)
            var title: String?
            if let w = Self.focusedWindow(ax) {
                var v: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &v)
                title = (v as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            DispatchQueue.main.async {
                guard let self = self, self.pageGen == gen else { return }
                if let t = title { self.callJS("setWindow", name, t, Int(pid)) } else { self.callJS("setPage", "") }
            }
        }
    }

    static func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
        for a in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, a as CFString, &v) == .success, let w = v,
               CFGetTypeID(w) == AXUIElementGetTypeID() { return (w as! AXUIElement) }
        }
        // doar ferestre adevărate: Finder fără ferestre listează aici desktopul (AXScrollArea pe tot ecranul)
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
           let ws = v as? [AXUIElement] {
            return ws.first { w in
                var r: CFTypeRef?
                return AXUIElementCopyAttributeValue(w, kAXRoleAttribute as CFString, &r) == .success && r as? String == kAXWindowRole
            }
        }
        return nil
    }

    // Textul ferestrei: întâi prin Accessibility (exact, rapid); dacă iese prea puțin, OCR local pe captura ei.
    // Rezultat: text, how ("ax" | "ocr"), title, cut, why ("noaccess" | "screen" | "no window"…)
    static func windowText(pid: pid_t, forceOCR: Bool = false, done: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var ax = windowTextAXSync(pid: pid)
            var a = ax["text"] as? String ?? ""
            if !forceOCR, a.count < 200, ax["manual"] as? Bool == true {
                Thread.sleep(forTimeInterval: 0.6)       // Electron: arborele se construiește abia acum
                ax = windowTextAXSync(pid: pid); a = ax["text"] as? String ?? ""
            }
            let frame = ax["frame"] as? CGRect ?? .zero, cuts = ax["cuts"] as? [CGFloat] ?? []
            var base: [String: Any] = ["text": a, "how": "ax", "title": ax["title"] as? String ?? "", "cut": ax["cut"] as? Bool ?? false]
            if let why = ax["why"] { base["why"] = why }
            let reply = { (r: [String: Any]) in DispatchQueue.main.async { done(r) } }
            // Electron/Chromium (VS Code, Slack, Teams) expun des doar meniurile și taburile: acolo verificăm și cu OCR
            let electron = ax["manual"] as? Bool == true
            if !forceOCR && a.count >= (electron ? 1500 : 200) { reply(base); return }
            guard CGPreflightScreenCaptureAccess() else {
                if a.count < 40 {
                    if base["why"] == nil { base["why"] = "screen" }
                    // promptul sistemului apare o singură dată; apoi doar din Settings
                    if base["why"] as? String == "screen" { DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() } }
                }
                reply(base); return
            }
            ocrWindow(pid: pid, frame: frame, cuts: cuts) { o in
                let t = o["text"] as? String ?? ""
                if forceOCR ? !t.isEmpty : t.count > a.count && (a.count < 200 || t.count > a.count * 3 / 2) {
                    reply(["text": t, "how": "ocr", "title": base["title"] ?? "", "cut": o["cut"] as? Bool ?? false])
                } else {
                    if a.count < 40, let why = o["why"] { base["why"] = why }
                    reply(base)
                }
            }
        }
    }

    // Accessibility, pe fereastra focusată: ce vezi, fără meniuri, butoane și câmpuri de parolă. Listele cu rând selectat
    // (lista de mesaje din Mail, chatul ales) dau doar rândul selectat când fereastra are și alt conținut.
    static func windowTextAXSync(pid: pid_t) -> [String: Any] {
        guard AXIsProcessTrusted() else { return ["text": "", "why": "noaccess"] }
        guard pid > 0 else { return ["text": "", "why": "no window"] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
        guard let window = focusedWindow(app) else { return ["text": "", "why": "no window", "manual": manual] }
        func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        func elems(_ e: AXUIElement, _ a: String) -> [AXUIElement] { attr(e, a) as? [AXUIElement] ?? [] }
        func rect(_ e: AXUIElement) -> CGRect? {
            guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute),
                  CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
            var pt = CGPoint.zero, sz = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
            return CGRect(origin: pt, size: sz)
        }
        // un singur drum IPC pe nod: rol, subrol, valoare, titlu, descriere, copii
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute,
                     kAXDescriptionAttribute, kAXChildrenAttribute] as CFArray
        func info(_ e: AXUIElement) -> [CFTypeRef?] {
            var vals: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, names, AXCopyMultipleAttributeOptions(rawValue: 0), &vals) == .success,
                  let arr = vals as? [AnyObject], arr.count == 6 else { return Array(repeating: nil, count: 6) }
            return arr.map { v in
                if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
                return v
            }
        }
        let title = (attr(window, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let frame = rect(window) ?? .zero
        let skip: Set<String> = ["AXMenuBar", "AXMenu", "AXMenuItem", "AXToolbar", "AXScrollBar", "AXButton", "AXPopUpButton",
                                 "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXSlider", "AXIncrementor", "AXDisclosureTriangle",
                                 "AXImage", "AXValueIndicator", "AXProgressIndicator", "AXBusyIndicator", "AXLevelIndicator",
                                 "AXRelevanceIndicator", "AXColorWell", "AXRuler", "AXRulerMarker", "AXHandle", "AXGrowArea",
                                 "AXSecureTextField", "AXDateField", "AXTimeField"]
        let blocks: Set<String> = ["AXHeading", "AXGroup", "AXParagraph", "AXList", "AXListItem", "AXRow", "AXCell", "AXTable",
                                   "AXOutline", "AXBlockquote", "AXScrollArea", "AXSplitGroup", "AXTextArea", "AXTextField",
                                   "AXLayoutArea", "AXWebArea", "AXTabGroup", "AXSheet", "AXDialog"]
        let deadline = Date().addingTimeInterval(2.5)
        var out = "", len = 0, nodes = 0, cut = false, cuts: [CGFloat] = [], inTable = 0
        var tables: [(picked: String, all: String)] = []
        func emit(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return }
            out += (out.last.map { $0 == "\n" || $0 == " " } ?? true ? "" : " ") + t
            len += t.utf16.count
        }
        func newline() { if !out.isEmpty, out.last != "\n" { out += "\n" } }
        func firstText(_ vs: CFTypeRef?...) -> String {
            for x in vs { if let s = x as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s } }
            return ""
        }
        func walk(_ e: AXUIElement, _ depth: Int) {
            if cut { return }
            if len > 40000 || nodes > 25000 || Date() > deadline { cut = true; return }
            nodes += 1
            let v = info(e)
            let role = v[0] as? String ?? "", sub = v[1] as? String ?? ""
            // Finder (iconițe, desktop): fișierele sunt imagini cu AXFilename; numele lor e conținutul ferestrei
            if role == "AXImage" {
                if let f = attr(e, "AXFilename") as? String, !f.isEmpty { emit(f); newline() }
                return
            }
            if skip.contains(role) || sub == "AXSecureTextField" { return }
            let kids = v[5] as? [AXUIElement] ?? []
            switch role {
            case "AXSplitter":                        // graniță între panouri (pentru OCR)
                if let f = rect(e), f.height > f.width * 3, frame.width > 0 { cuts.append((f.midX - frame.minX) / frame.width) }
                return
            case "AXStaticText":
                let t = firstText(v[2], v[3], v[4])     // Catalyst (WhatsApp) pune des textul în titlu/descriere
                if t != title { emit(t) }               // titlul ferestrei apare deja în chip
                return
            case "AXTextArea", "AXTextField", "AXComboBox":
                guard let s = v[2] as? String, !s.isEmpty else { break }      // fără valoare: poate are copii (web)
                let ns = s as NSString
                if ns.length <= 15000 { emit(s); newline(); return }
                // text uriaș (scrollback-ul din Terminal, documente lungi): partea vizibilă, cu puțin context deasupra
                var r = NSRange(location: ns.length - 15000, length: 15000)
                if let rv = attr(e, kAXVisibleCharacterRangeAttribute), CFGetTypeID(rv) == AXValueGetTypeID() {
                    var cr = CFRange()
                    if AXValueGetValue(rv as! AXValue, .cfRange, &cr), cr.location >= 0, cr.length > 0, cr.location + cr.length <= ns.length {
                        let lo = max(0, cr.location - 6000), hi = min(ns.length, cr.location + cr.length + 2000)
                        r = NSRange(location: lo, length: hi - lo)
                    }
                }
                emit(ns.substring(with: ns.rangeOfComposedCharacterSequences(for: r))); newline()
                return
            case "AXTable", "AXOutline", "AXList":
                var sel = elems(e, role == "AXList" ? kAXSelectedChildrenAttribute : kAXSelectedRowsAttribute)
                var rows = elems(e, kAXVisibleRowsAttribute)
                if rows.isEmpty, role == "AXList" { rows = elems(e, kAXVisibleChildrenAttribute) }
                if rows.isEmpty && sel.isEmpty { break }                       // nimic special: coborâm normal
                if rows.isEmpty { rows = sel }
                if sel.count >= rows.count { sel = [] }                         // totul selectat = fără selecție
                if sel.isEmpty || inTable > 0 {
                    for row in rows { walk(row, depth + 1); newline() }
                    return
                }
                // cu selecție: ținem ambele variante; la final alegem (doar selecția, dacă fereastra are și alt conținut)
                let saved = out
                var picked = "", all = ""
                inTable += 1
                for row in rows {
                    out = ""; walk(row, depth + 1)
                    let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.isEmpty { continue }
                    all += t + "\n"
                    if sel.contains(where: { CFEqual($0, row) }) { picked += t + "\n" }
                }
                for s in sel where !rows.contains(where: { CFEqual($0, s) }) {   // selectat, dar derulat din vedere
                    out = ""; walk(s, depth + 1)
                    let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { picked += t + "\n" }
                }
                inTable -= 1
                out = saved
                newline(); out += "\u{1}\(tables.count)\u{1}\n"
                tables.append((picked, all))
                return
            default:
                if kids.isEmpty {                      // frunză: textul ei (Catalyst pune des textul în descriere)
                    emit(["AXGroup", "AXCell", "AXLink", "AXHeading", "AXListItem"].contains(role) ? firstText(v[2], v[3], v[4]) : firstText(v[2]))
                    return
                }
            }
            if depth > 80 { return }
            for k in kids { walk(k, depth + 1) }
            if blocks.contains(role) { newline() }
        }
        walk(window, 0)
        // listele cu selecție: doar selecția dacă în rest e conținut (Mail, WhatsApp); altfel tot (Finder, Activity Monitor)
        let marker = try! NSRegularExpression(pattern: "\u{1}(\\d+)\u{1}")
        let outside = marker.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        let detail = outside.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count >= 200
        var text = ""
        var last = out.startIndex
        for m in marker.matches(in: out, range: NSRange(out.startIndex..., in: out)) {
            guard let r = Range(m.range, in: out), let ir = Range(m.range(at: 1), in: out), let k = Int(out[ir]), k < tables.count else { continue }
            text += out[last..<r.lowerBound]
            text += detail ? tables[k].picked : tables[k].all
            last = r.upperBound
        }
        text += out[last...]
        // curățenie: fără spații la capete de rând, cel mult o linie goală, fără rânduri identice consecutive
        var lines: [String] = []
        for l in text.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { if let p = lines.last, !p.isEmpty { lines.append("") }; continue }
            if t == lines.last { continue }
            lines.append(t)
        }
        let clean = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return ["text": String(clean.prefix(40000)), "cut": cut || clean.count > 40000, "title": title, "frame": frame,
                "cuts": cuts, "manual": manual, "nodes": nodes]
    }

    // OCR local (Apple Vision) pe captura ferestrei (ScreenCaptureKit, doar în memorie). Cere permisiunea Screen Recording.
    static func ocrWindow(pid: pid_t, frame: CGRect, cuts: [CGFloat], done: @escaping ([String: Any]) -> Void) {
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, err in
            let wins = (content?.windows ?? []).filter {
                $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60
            }
            guard !wins.isEmpty else { done(["text": "", "why": err != nil ? "screen" : "no window on screen"]); return }
            func dist(_ a: CGRect) -> CGFloat {
                abs(a.minX - frame.minX) + abs(a.minY - frame.minY) + abs(a.width - frame.width) + abs(a.height - frame.height)
            }
            let w = frame == .zero ? wins[0] : wins.min { dist($0.frame) < dist($1.frame) }!
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let cfg = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            cfg.width = max(1, Int(w.frame.width * scale)); cfg.height = max(1, Int(w.frame.height * scale))
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { img, _ in
                guard let img = img else { done(["text": "", "why": "capture failed"]); return }
                DispatchQueue.global(qos: .userInitiated).async {
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.usesLanguageCorrection = true
                    req.recognitionLanguages = ["ro-RO", "en-US"]
                    do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) }
                    catch { done(["text": "", "why": "ocr failed"]); return }
                    let text = readingOrder(req.results ?? [], cuts: cuts)
                    done(["text": String(text.prefix(40000)), "cut": text.count > 40000])
                }
            }
        }
    }

    // Ordinea de citire pentru OCR: bara de sus, apoi panourile (bară laterală | listă | conținut) de la stânga la dreapta,
    // fiecare de sus în jos. Granițele vin din AX (AXSplitter) sau din goluri verticale fără text.
    static func readingOrder(_ obs: [VNRecognizedTextObservation], cuts axCuts: [CGFloat]) -> String {
        typealias Item = (box: CGRect, text: String)       // coordonate Vision: normalizate, originea jos-stânga
        var items: [Item] = []
        for o in obs {
            if let s = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !s.isEmpty { items.append((o.boundingBox, s)) }
        }
        let top = items.filter { $0.box.minY > 0.92 }, body = items.filter { $0.box.minY <= 0.92 }
        var cuts = axCuts.filter { $0 > 0.05 && $0 < 0.95 }.sorted()
        if cuts.isEmpty {
            let n = 200
            var covered = [Bool](repeating: false, count: n)
            for it in body {
                let a = max(0, Int(it.box.minX * CGFloat(n))), b = min(n, Int((it.box.maxX * CGFloat(n)).rounded(.up)))
                if a < b { for i in a..<b { covered[i] = true } }
            }
            var found: [CGFloat] = []
            var i = n * 8 / 100
            while i < n * 55 / 100 {
                if covered[i] { i += 1; continue }
                var j = i
                while j < n && !covered[j] { j += 1 }
                if j - i >= 3, j < n, covered[0..<i].contains(true) { found.append(CGFloat(i + j) / CGFloat(2 * n)) }
                i = j
            }
            if found.count <= 2 { cuts = found }       // mai multe goluri = un tabel cu coloane: îl citim pe rânduri
        }
        func lines(_ arr: [Item]) -> String {
            var rows: [[Item]] = []
            for it in arr.sorted(by: { $0.box.midY > $1.box.midY }) {
                if let l = rows.last?.last, abs(l.box.midY - it.box.midY) < min(l.box.height, it.box.height) * 0.5 { rows[rows.count - 1].append(it) }
                else { rows.append([it]) }
            }
            return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ") }.joined(separator: "\n")
        }
        func pane(_ b: CGRect) -> Int { cuts.firstIndex { b.midX < $0 } ?? cuts.count }
        var parts = [lines(top)]
        for p in 0...cuts.count { parts.append(lines(body.filter { pane($0.box) == p })) }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // textul paginii așa cum îl vezi (arborele Accessibility al ferestrei din față): merge și pe pagini cu login
    static func pageTextAX(pid: pid_t, done: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard AXIsProcessTrusted() else { DispatchQueue.main.async { done(["text": "", "error": "no access"]) }; return }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1.0)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // Chromium / Electron
            func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
                var v: CFTypeRef?
                return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
            }
            func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
            func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) as? String ?? "" }
            let deadline = Date().addingTimeInterval(2.0)
            var win: AXUIElement?
            if let w = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { win = (w as! AXUIElement) }
            else if let w = attr(app, kAXMainWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { win = (w as! AXUIElement) }
            guard let window = win else {
                let n = (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.count ?? -1
                DispatchQueue.main.async { done(["text": "", "why": "no window (windows: \(n))"]) }; return
            }
            // zona web (AXWebArea), căutată în lățime
            var queue = [window], web: AXUIElement?, seen = 0, roles: [String] = []
            while !queue.isEmpty, seen < 3000, Date() < deadline {
                let e = queue.removeFirst(); seen += 1
                let r = role(e)
                if roles.count < 60 { roles.append(r) }
                if r == "AXWebArea" { web = e; break }
                queue.append(contentsOf: kids(e))
            }
            guard let root = web else {
                let mini = attr(window, kAXMinimizedAttribute) as? Bool ?? false
                let nw = (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.count ?? -1
                let rs = "minimized=\(mini) windows=\(nw) " + roles.joined(separator: ",")
                DispatchQueue.main.async { done(["text": "", "why": "no web area (\(seen) nodes): \(rs)"]) }; return
            }
            let blocks: Set<String> = ["AXHeading", "AXGroup", "AXParagraph", "AXList", "AXListItem", "AXRow", "AXCell", "AXTable", "AXBlockquote"]
            var out = "", nodes = 0, cut = false
            func walk(_ e: AXUIElement, _ depth: Int) {
                if cut { return }
                if out.count > 40000 || nodes > 25000 || Date() > deadline { cut = true; return }
                nodes += 1
                let r = role(e)
                if r == "AXStaticText", let v = attr(e, kAXValueAttribute) as? String {
                    let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { out += (out.last.map { $0 == "\n" || $0 == " " } ?? true ? "" : " ") + t }
                    return
                }
                if depth > 60 { return }
                for k in kids(e) { walk(k, depth + 1) }
                if blocks.contains(r), out.last != "\n" { out += "\n" }
            }
            walk(root, 0)
            let text = out.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            DispatchQueue.main.async { done(["text": text.trimmingCharacters(in: .whitespacesAndNewlines), "cut": cut]) }
        }
    }

    func captureSelection(force: Bool = false, done: @escaping (String?, String?) -> Void) {
        guard grabSelection || force, AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid(), !capturing,
              !Self.privateApps.contains(front.bundleIdentifier ?? "") else { done(nil, nil); return }     // din managerele de parole nu luăm nimic
        let appName = front.localizedName
        let finish: (String?) -> Void = { s in
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            done(t.isEmpty ? nil : String(t.prefix(40000)), appName)
        }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)          // o aplicație blocată nu ține ⌥Space pe loc
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let el = focused, CFGetTypeID(el) == AXUIElementGetTypeID() {
            AXUIElementSetMessagingTimeout(el as! AXUIElement, 0.3)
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
        // verificăm des, ca panoul să apară imediat; după 0,25 s îl deschidem fără selecție, dar până la 0,8 s
        // tot punem la loc clipboardul dacă aplicația copiază târziu
        capturing = true
        let t0 = Date(); var told = false
        func look() {
            let dt = Date().timeIntervalSince(t0)
            if pb.changeCount != before {
                let s = pb.string(forType: .string)
                if s != nil || dt > 0.25 {
                    let line = Self.copiedWholeLine(pb)
                    Self.restoreClipboard(saved); capturing = false
                    if !told { finish(line ? nil : s) }
                    return
                }
            }
            if dt > 0.25 && !told { told = true; finish(nil) }
            if dt > 0.8 { capturing = false; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { look() }
        }
        look()
    }
    var capturing = false
    // VS Code & co.: ⌘C fără selecție copiază toată linia; asta nu e o selecție
    static func copiedWholeLine(_ pb: NSPasteboard) -> Bool {
        guard let d = pb.data(forType: NSPasteboard.PasteboardType("org.chromium.web-custom-data")),
              let mark = "\"isFromEmptySelection\":true".data(using: .utf16LittleEndian) else { return false }
        return d.range(of: mark) != nil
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
        pasteText(text, into: app, activate: true, done: done)
    }

    // lipește textul în aplicație cu ⌘V și pune la loc clipboardul după 0,6 s (comun: răspunsuri și dictare)
    func pasteText(_ text: String, into app: NSRunningApplication, activate: Bool, done: @escaping (String) -> Void) {
        let pb = NSPasteboard.general
        guard AXIsProcessTrusted() else {
            pb.clearContents()
            pb.setString(text, forType: .string)
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            done("noaccess"); return
        }
        let saved = Self.saveClipboard()
        pb.clearContents()
        pb.setString(text, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))   // managerii de clipboard îl ignoră
        let mine = pb.changeCount
        let go = {
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.postToPid(app.processIdentifier)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if NSPasteboard.general.changeCount == mine { Self.restoreClipboard(saved) }   // ai copiat între timp altceva? rămâne al tău
                done("pasted")
            }
        }
        if activate {
            panel.orderOut(nil)
            NSApp.hide(nil)
            app.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: go)
        } else { go() }
    }

    // caracterul dinaintea cursorului în câmpul activ ("" = început de câmp, nil = nu se știe)
    static func charBeforeCursor(pid: pid_t) -> String? {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.3)
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(a, kAXFocusedUIElementAttribute as CFString, &f) == .success, let fe = f,
              CFGetTypeID(fe) == AXUIElementGetTypeID() else { return nil }
        let el = fe as! AXUIElement
        var rv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rv) == .success, let r = rv,
              CFGetTypeID(r) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(r as! AXValue, .cfRange, &range) else { return nil }
        if range.location <= 0 { return "" }
        var one = CFRange(location: range.location - 1, length: 1)
        if let p = AXValueCreate(.cfRange, &one) {
            var sv: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, p, &sv) == .success,
               let str = sv as? String, !str.isEmpty { return str }
        }
        var vv: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &vv) == .success, let str = vv as? String {
            let ns = str as NSString
            if range.location <= ns.length { return ns.substring(with: NSRange(location: range.location - 1, length: 1)) }
        }
        return nil
    }

    // notificare când un răspuns se termină cu panoul ascuns; click → redeschide panoul
    func notify(title: String, body: String, open: String? = nil) {
        guard let c = notes else { return }
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = title; n.body = body; n.sound = .default
            if let id = open { n.userInfo = ["hist": id] }      // click → se deschide conversația cu rezultatul
            c.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
        }
    }
    // ședința: pornită din meniu, din fereastră (⌘⇧M) sau din chat („începe ședința”); textul curge în pagină
    func startMeeting(_ reply: (([String: Any]) -> Void)? = nil) {
        speaker.stop()
        if meeting == nil {
            let m = Meeting(voice: voice)
            m.onSeg = { [weak self] s in self?.callJS("meetSeg", s) }
            m.onLevel = { [weak self] a, b in self?.callJS("meetLevel", a, b) }
            m.onProblem = { [weak self] s in self?.callJS("meetProblem", s) }
            m.onDone = { [weak self] secs in self?.callJS("meetDone", ["secs": secs]); self?.paintMenu() }
            meeting = m
        }
        meeting!.start { [weak self] r in
            guard let self = self else { return }
            if let e = r["error"] as? String {
                if reply == nil { self.callJS("flash", e); if !self.panel.isVisible { self.notify(title: "Chat Rapid · meeting", body: e) } }
            } else { self.callJS("meetStarted", r) }
            if self.statusItem != nil { self.paintMenu() }
            reply?(r)
        }
    }
    @objc func toggleMeeting() {
        if meeting?.on == true { meeting!.stop(); callJS("meetStopping"); paintMenu() } else { startMeeting() }
    }

    // mementouri („amintește-mi peste 20 de minute…”, ⌘J): le programează macOS, deci vin la timp și cu Chat Rapid închis
    // sau Mac-ul adormit (apar la trezire). Pagina trimite lista completă; ce nu mai e în ea se șterge.
    static func reminderRequest(_ it: [String: Any]) -> UNNotificationRequest? {
        guard let id = it["id"] as? String, let at = it["at"] as? Double, at > Date().timeIntervalSince1970 * 1000 + 1000 else { return nil }
        let n = UNMutableNotificationContent()
        n.title = it["title"] as? String ?? "⏰ Reminder"
        n.body = it["body"] as? String ?? ""
        n.sound = .default
        n.userInfo = ["rem": id]
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: at / 1000))
        return UNNotificationRequest(identifier: "qc-rem-" + id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }
    func syncReminders(_ items: [[String: Any]], done: @escaping (String) -> Void) {
        guard let c = notes else { done("unavailable"); return }
        let reqs = items.compactMap(Self.reminderRequest)
        let keep = Set(reqs.map(\.identifier))
        c.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix("qc-rem-") && !keep.contains($0) }
            if !stale.isEmpty { c.removePendingNotificationRequests(withIdentifiers: stale) }
            guard !reqs.isEmpty else { DispatchQueue.main.async { done("ok") }; return }
            c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
                if ok { reqs.forEach { c.add($0) } }           // același id = înlocuit (ora sau textul schimbat)
                DispatchQueue.main.async { done(ok ? "ok" : "denied") }
            }
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if info["rem"] != nil { completionHandler(); return }        // un memento: click = gata, nu deschidem nimic
        let id = info["hist"] as? String
        DispatchQueue.main.async {
            self.showPanel()
            if let id = id { self.callJS("openChat", id) }
        }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    @objc func showPanel() {
        // deschis pe alt desktop → îl aducem pe cel curent (altfel macOS ar sări înapoi acolo)
        if panel.isVisible && !panel.isOnActiveSpace { panel.orderOut(nil) }
        if !panel.isVisible && !full {
            let h = panel.frame.height
            var origin: NSPoint
            if let tl = savedTopLeft,
               Self.onScreen(tl) {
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
            resize(to: lastWanted)               // alt ecran, altă înălțime disponibilă
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(web)
        web.evaluateJavaScript("window.onShow && onShow()")
    }

    // butonul „adaugă”: alegi imagini sau documente; imaginile vin ca data URL, documentele ca text
    func pickFiles(done: @escaping ([[String: String]]) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = false; p.canChooseFiles = true
        p.message = "Choose images or documents (PDF, Word, text…) for the chat"
        p.prompt = "Add"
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
                        let t = DocText.extract(u, maxPages: 300).map(\.text).joined(separator: "\n\n")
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

    @objc func openFullChat() { showPanel(); setFull(true) }

    // Open WebUI (chatul vechi din browser) nu mai pornește automat: îl pornim la cerere, apoi se deschide browserul
    @objc func openWebUI() {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:3000/health")!); req.timeoutInterval = 1.5
        net.dataTask(with: req) { _, resp, _ in
            DispatchQueue.main.async {
                if (resp as? HTTPURLResponse)?.statusCode == 200 { NSWorkspace.shared.open(URL(string: "http://localhost:3000")!) }
                else { self.notify(title: "Starting Open WebUI…", body: "The browser opens when it's ready (about 20–60 s)."); self.runScript("start-chat.sh --webui", env: "NO_PRELOAD=1") }
            }
        }.resume()
    }

    // MARK: fereastra mare (⌘E): același chat, cu istoricul în stânga; fereastră normală (în Dock, ⌘Tab),
    // nu se ascunde când treci în altă aplicație și nu-și mai schimbă înălțimea după conținut
    var full = false
    var strip: DragStrip!
    // fereastra mare are bara de titlu macOS: butoanele roșu / galben / verde și o bandă de 36 px sus pentru mutat
    func setChrome(_ on: Bool) {
        if on { panel.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable]) }
        else { panel.styleMask.subtract([.titled, .closable, .miniaturizable, .resizable]) }
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        let blur = panel.contentView!, h: CGFloat = on ? 36 : 14
        strip.frame = NSRect(x: 0, y: blur.bounds.height - h, width: blur.bounds.width, height: h)
        applyBackdrop()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hidePanel(); return false }   // butonul roșu = ⌘W: o ascunde
    var fullFrame: NSRect? {
        get { guard let a = UserDefaults.standard.array(forKey: "fullFrame") as? [Double], a.count == 4 else { return nil }
              return NSRect(x: a[0], y: a[1], width: a[2], height: a[3]) }
        set { UserDefaults.standard.set(newValue.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }, forKey: "fullFrame") }
    }
    func setFull(_ on: Bool) {
        if on == full { callJS("setFull", on); return }
        full = on
        movingProgrammatically = true
        if on {
            NSApp.setActivationPolicy(.regular)
            let vf = (panel.screen ?? NSScreen.main!).visibleFrame
            let w = min(1200, vf.width * 0.86), h = min(860, vf.height * 0.88)
            let f = fullFrame.flatMap { fr in NSScreen.screens.contains { $0.visibleFrame.intersects(fr) } ? fr : nil }
                ?? NSRect(x: vf.midX - w / 2, y: vf.midY - h / 2, width: w, height: h)
            panel.level = .normal
            setChrome(true)
            panel.collectionBehavior = [.fullScreenAuxiliary, .managed]
            panel.setFrame(f, display: true, animate: panel.isVisible)
        } else {
            setChrome(false)
            panel.level = .floating
            panel.collectionBehavior = [.fullScreenAuxiliary]
            let vf = (panel.screen ?? NSScreen.main!).visibleFrame
            let tl = anchorTopLeft.flatMap { Self.onScreen($0) ? $0 : nil } ?? NSPoint(x: vf.midX - width / 2, y: vf.maxY - vf.height * 0.18)
            anchorTopLeft = tl
            panel.setFrame(NSRect(x: tl.x, y: tl.y - 120, width: width, height: 120), display: true, animate: false)
            NSApp.setActivationPolicy(.accessory)
        }
        movingProgrammatically = false
        callJS("setFull", on)
        if !on { resize(to: lastWanted) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
    func windowDidEndLiveResize(_ notification: Notification) { if full { fullFrame = panel.frame } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel(); return false     // click pe iconița din Dock (în fereastra mare)
    }

    var picking = false
    func windowDidResignKey(_ notification: Notification) {
        if pinned || picking || full { return }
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
        if full { return }
        let screen = panel.screen ?? NSScreen.main!
        var maxH = min(screen.visibleFrame.height * 0.8, userMaxH ?? .greatestFiniteMagnitude)
        // panoul tras mai jos pe ecran: nu trece de marginea de jos
        if let s = panel.screen { maxH = min(maxH, max(200, panel.frame.maxY - s.visibleFrame.minY - 8)) }
        let newH = min(max(h, 60), maxH)
        var f = panel.frame
        let top = f.maxY
        f.size.height = newH
        f.origin.y = top - newH
        if f == panel.frame { return }          // la fiecare cadru din răspuns: nimic de redesenat
        movingProgrammatically = true
        panel.setFrame(f, display: true, animate: false)
        movingProgrammatically = false
    }

    // Unde trebuie să stea panoul cât e vizibil. La schimbarea de Space (swipe cu degetele)
    // macOS mută uneori fereastra în colțul stânga-jos; o readucem aici.
    var anchorTopLeft: NSPoint?
    static func onScreen(_ tl: NSPoint) -> Bool { NSScreen.screens.contains { NSPointInRect(NSPoint(x: tl.x + 40, y: tl.y - 10), $0.visibleFrame) } }
    func windowDidMove(_ notification: Notification) {
        if movingProgrammatically { return }
        if full { if NSEvent.pressedMouseButtons & 1 != 0 { fullFrame = panel.frame }; return }
        let tl = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        if NSEvent.pressedMouseButtons & 1 != 0 {      // mutat de utilizator (drag)
            anchorTopLeft = tl
            savedTopLeft = tl
        } else if panel.isVisible {                     // mutat de sistem → înapoi
            DispatchQueue.main.async { self.restoreAnchor() }
        }
    }

    func restoreAnchor() {
        guard panel.isVisible, !full, let a = anchorTopLeft else { return }
        if !Self.onScreen(a) { anchorTopLeft = nil; return }         // ecranul acela a fost deconectat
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
        if full {
            var f = start
            f.size = NSSize(width: max(start.width + dw, 640), height: max(start.height + dh, 420))
            f.origin.y = start.maxY - f.height
            movingProgrammatically = true
            panel.setFrame(f, display: true, animate: false)
            movingProgrammatically = false
            return
        }
        width = min(max(start.width + dw, 520), 1600)   // sub 520 bara de jos nu mai încape pe un rând
        userMaxH = max(start.height + dh, 150)
        var f = panel.frame
        f.size.width = width
        movingProgrammatically = true
        panel.setFrame(f, display: true, animate: false)
        movingProgrammatically = false
        resize(to: lastWanted)
    }

    func saveSize() {
        if full { fullFrame = panel.frame; return }
        UserDefaults.standard.set(Double(width), forKey: "panelWidth")
        if let m = userMaxH { UserDefaults.standard.set(Double(m), forKey: "panelMaxH") }
    }

    @objc func resetPlacement() {
        if full { panel.zoom(nil); return }    // dublu-click pe bara de sus a ferestrei mari: mărește / revine, ca în macOS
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
        case "full":
            setFull(body["on"] as? Bool ?? !full); replyHandler(full, nil)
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
            let u = body["url"] as? String ?? ""
            let id = body["id"] as? String ?? ""
            var streamBody = body["body"] as? String ?? ""
            let key: String?
            if u == "gemini" {
                guard let data = streamBody.data(using: .utf8),
                      let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let model = request["model"] as? String,
                      let profile = Gemini.profile(for: model),
                      let wired = Gemini.wire(request, model: model) else {
                    streamer.fail(id: id, message: "Google model is not registered")
                    replyHandler(true, nil); return
                }
                guard let resolved = Gemini.key(in: support, profile: profile) else {
                    streamer.fail(id: id, message: "Credential for the selected Google model is not configured")
                    replyHandler(true, nil); return
                }
                key = resolved; streamBody = wired
            } else { key = nil }
            streamer.start(id: id, url: u, body: streamBody, key: key)
            replyHandler(true, nil)
        case "cloudKey":                       // cheia Google: se poate pune / șterge din pagină, dar nu se poate citi înapoi
            guard let profile = Gemini.Profile(rawValue: body["profile"] as? String ?? "primary") else {
                replyHandler(nil, "unknown credential profile"); return
            }
            if let k = body["set"] as? String { replyHandler(Gemini.setKey(k, in: support, profile: profile), nil) }
            else { replyHandler(Gemini.key(in: support, profile: profile) != nil, nil) }
        case "streamCancel":
            streamer.cancel(id: body["id"] as? String ?? ""); replyHandler(true, nil)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(body["text"] as? String ?? "", forType: .string)
            replyHandler(true, nil)
        case "insert":
            insert(body["text"] as? String ?? "") { replyHandler($0, nil) }
        case "busy":
            busyCount = max(0, busyCount + (body["on"] as? Bool ?? false ? 1 : -1))      // o sarcină programată se poate termina în timpul unui răspuns
            working = busyCount > 0
            if working, workActivity == nil {
                workActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Chat Rapid answer")
            } else if !working, let a = workActivity { ProcessInfo.processInfo.endActivity(a); workActivity = nil }
            if statusItem != nil { paintMenu() }
            replyHandler(true, nil)
        case "meetStart":
            startMeeting { replyHandler($0, nil) }
        case "meetStop":
            meeting?.stop(); paintMenu(); replyHandler(true, nil)
        case "remindSync":
            syncReminders(body["items"] as? [[String: Any]] ?? []) { replyHandler($0, nil) }
        case "notify":
            if !panel.isVisible || body["force"] as? Bool == true { notify(title: body["title"] as? String ?? "Chat Rapid", body: body["body"] as? String ?? "",
                                         open: body["open"] as? String) }
            replyHandler(panel.isVisible, nil)
        case "startBackend":
            startBackend(); replyHandler(true, nil)
        case "clipboard":
            replyHandler(readClipboard(), nil)
        case "screenshot":
            screenshot { replyHandler($0, nil) }
        case "pickFiles":
            pickFiles { replyHandler($0, nil) }
        case "docText":                        // Word/RTF/ODT tras în fereastră: textul, citit din memorie (nimic pe disc)
            let d = Data(base64Encoded: body["data"] as? String ?? "") ?? Data()
            let ext = ((body["name"] as? String ?? "") as NSString).pathExtension.lowercased()
            let type: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : ext == "doc" ? .docFormat : ext == "odt" ? .openDocument : .officeOpenXML
            replyHandler((try? NSAttributedString(data: d, options: [.documentType: type], documentAttributes: nil))?.string ?? "", nil)
        case "pdfText":
            let d = Data(base64Encoded: body["data"] as? String ?? "") ?? Data()
            replyHandler(PDFDocument(data: d)?.string ?? "", nil)
        case "pageAX":
            Self.pageTextAX(pid: pid_t(body["pid"] as? Int ?? 0)) { replyHandler($0, nil) }
        case "windowText":
            let pid = pid_t(body["pid"] as? Int ?? 0)
            if pid <= 0 || pid == getpid() { replyHandler(["text": "", "why": "no window"], nil) }
            else { Self.windowText(pid: pid) { replyHandler($0, nil) } }
        case "fetchPage":
            fetchPage(body["url"] as? String ?? "") { replyHandler($0, nil) }
        case "histList":
            replyHandler(History.list(in: support), nil)
        case "histLoad":
            replyHandler(History.load(body["id"] as? String ?? "", in: support), nil)
        case "histSave":
            History.save(id: body["id"] as? String ?? "", data: body["data"] as? String ?? "",
                         meta: body["meta"] as? [String: Any] ?? [:], in: support)
            histVec.changed()
            replyHandler(true, nil)
        case "histDelete":
            let ids = body["ids"] as? [String] ?? [body["id"] as? String ?? ""]
            History.delete(ids, in: support); ids.forEach(histVec.remove); replyHandler(true, nil)
        case "memInfo":
            replyHandler(Self.memInfo(), nil)
        case "histSemantic":
            histVec.search(body["q"] as? String ?? "", from: body["from"] as? Double, to: body["to"] as? Double,
                           k: body["k"] as? Int ?? 30) { replyHandler($0, nil) }
        case "calAdd":
            agenda.calAdd(body) { replyHandler($0, nil) }
        case "todoLists":
            agenda.todoLists { replyHandler($0, nil) }
        case "todoAdd":
            agenda.todoAdd(body["items"] as? [[String: Any]] ?? [], list: body["list"] as? String ?? "") { replyHandler($0, nil) }
        case "agendaUndo":
            agenda.undo(body["ids"] as? [String] ?? []) { replyHandler($0, nil) }
        case "agendaOpen":
            NSWorkspace.shared.open(URL(fileURLWithPath: body["app"] as? String == "reminders" ? "/System/Applications/Reminders.app" : "/System/Applications/Calendar.app"))
            replyHandler(true, nil)
        case "speak":
            speaker.speak(id: body["id"] as? String ?? "", text: body["text"] as? String ?? "", lang: body["lang"] as? String ?? "")
            replyHandler(true, nil)
        case "speakStop":
            speaker.stop(); replyHandler(true, nil)
        case "speakMode":
            replyHandler(speakMode, nil)
        case "micStart":
            speaker.stop()                     // microfonul nu trebuie să audă vocea care citește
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
        net.dataTask(with: req) { data, _, _ in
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
        net.dataTask(with: req) { data, _, _ in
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
        if busyAction != nil { return }        // serverUp poate fi vechi de 4 s; scriptul verifică singur /health
        setBusy("start")
        runScript("start-chat.sh --no-open", env: "NO_PRELOAD=1")
    }

    // procesul paginii a căzut (memorie puțină): o reîncărcăm și o aducem în aceeași stare
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        for t in streamer.byId.values { t.cancel() }
        busyCount = 0; working = false
        if let a = workActivity { ProcessInfo.processInfo.endActivity(a); workActivity = nil }
        webView.reload()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if full { callJS("setFull", true) }
        // Lite, prima pornire: fereastra cu caseta pentru cheie, nu doar o iconiță în bara de sus
        if LITE, Gemini.key(in: support, profile: .primary) == nil, statusItem != nil { showPanel() }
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
            if let t = DocText.extract(u).map({ $0.text }).joined(separator: "\n\n") as String?, !t.isEmpty {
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
        guard CGPreflightScreenCaptureAccess() else {       // altfel captura ar avea doar fundalul ecranului
            CGRequestScreenCaptureAccess()
            showPanel(); callJS("flash", "To snip, allow \(APP_NAME) in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen it")
            done(nil); return
        }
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
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") else { done(["error": "invalid URL"]); return }
        var req = URLRequest(url: u)
        req.timeoutInterval = 8
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("ro,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        PageLoad.start(req) { data, resp, err in
            var out: [String: Any] = [:]
            if let data = data, let http = resp as? HTTPURLResponse, http.statusCode < 400 {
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
                } else { out["error"] = "unsupported type: \(type)" }
            } else {
                out["error"] = err?.localizedDescription ?? "couldn't read the page"
            }
            DispatchQueue.main.async { done(out) }
        }
    }
}

// o pagină web, cel mult 3 MB și 12 s cu totul (o pagină care curge încet sau un fișier uriaș ar ține răspunsul pe loc)
final class PageLoad: NSObject, URLSessionDataDelegate {
    static let limit = 3_000_000
    private var buf = Data(), done: ((Data?, URLResponse?, Error?) -> Void)?
    static func start(_ req: URLRequest, seconds: Double = 12, done: @escaping (Data?, URLResponse?, Error?) -> Void) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = req.timeoutInterval; c.timeoutIntervalForResource = seconds
        let l = PageLoad(); l.done = done
        let s = URLSession(configuration: c, delegate: l, delegateQueue: nil)
        s.dataTask(with: req).resume()
        s.finishTasksAndInvalidate()
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(r.expectedContentLength > Int64(Self.limit) ? .cancel : .allow)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buf.append(data)
        if buf.count > Self.limit { dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let big = (error as? URLError)?.code == .cancelled
        done?(error == nil ? buf : nil, task.response,
              big ? NSError(domain: "PageLoad", code: 1, userInfo: [NSLocalizedDescriptionKey: "the page is too big"]) : error)
        done = nil
    }
}

// MARK: istoricul conversațiilor (~/Library/Application Support/Chat Rapid/history)

enum History {
    static let maxChats = 1000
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
        if let d = try? Data(contentsOf: indexURL(base)), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] { return a }
        return rebuild(base)
    }
    // lista lipsește sau e stricată: o refacem din fișierele chaturilor (altfel toate ar dispărea din istoric)
    static func rebuild(_ base: URL) -> [[String: Any]] {
        let fs = (try? FileManager.default.contentsOfDirectory(at: dir(base), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let a: [[String: Any]] = fs.compactMap { f in
            let id = f.deletingPathExtension().lastPathComponent
            guard f.pathExtension == "json", id != "index", safe(id) != nil, let d = try? Data(contentsOf: f),
                  let c = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let t = c["turns"] as? [[String: Any]], let first = t.first else { return nil }
            let when = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let title = (first["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? first["ask"] as? String ?? "Chat"
            return ["id": id, "title": String(title.prefix(100)), "updated": (when.timeIntervalSince1970 * 1000).rounded(), "model": t.last?["model"] as? String ?? "",
                    "n": t.count, "text": String(t.compactMap { $0["ask"] as? String }.joined(separator: " · ").prefix(2000))]
        }
        if !a.isEmpty, Thread.isMainThread { writeIndex(a, base) }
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
        for old in idx.dropFirst(maxChats) {
            if let oid = old["id"] as? String { try? FileManager.default.removeItem(at: dir(base).appendingPathComponent(oid + ".json")) }
        }
        writeIndex(Array(idx.prefix(maxChats)), base)
    }
    static func delete(_ ids: [String], in base: URL) {
        let ids = Set(ids.compactMap(safe)).subtracting(["index"])
        for id in ids { try? FileManager.default.removeItem(at: dir(base).appendingPathComponent(id + ".json")) }
        writeIndex(readIndex(base).filter { !ids.contains($0["id"] as? String ?? "") }, base)
    }

    // Chaturile vechi, mai mici: fără gândirea modelului și fără textul paginilor citite de pe net. Rămân întrebarea, răspunsul,
    // linkurile surselor, pozele și tot ce a atașat utilizatorul. nil = nimic de scos sau fișier pe care nu-l înțelegem.
    static func slim(_ data: Data) -> Data? {
        guard var c = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], var turns = c["turns"] as? [[String: Any]] else { return nil }
        var changed = false
        for k in turns.indices {
            if let r = turns[k]["reasoning"] as? String, !r.isEmpty { turns[k]["reasoning"] = ""; changed = true }
            if !(turns[k]["src"] as? [Any] ?? []).isEmpty, let s = turns[k]["content"] as? String, let own = ownText(s) {
                turns[k]["content"] = own; turns[k]["slim"] = true; changed = true
            }
        }
        guard changed else { return nil }
        c["turns"] = turns
        return try? JSONSerialization.data(withJSONObject: c)
    }
    // ce a scris utilizatorul, din textul făcut de withSources() în index.html (începutul, instrucțiunea, apoi cererea);
    // fragmentele din documentele lui nu se ating
    static func ownText(_ s: String) -> String? {
        for (start, rule, ask) in [("Conținutul linkurilor", "\n\nFolosește-le ca să răspunzi. Citează sursele", "\n\nCererea mea:\n"),
                                   ("Rezultate de pe internet (căutate acum)", "\n\nFolosește-le ca să răspunzi. Citează sursele", "\n\nCererea mea:\n"),
                                   ("Notițe de cercetare din", "\n\nScrie un raport de cercetare bine structurat", "\n\nCererea mea:\n"),
                                   ("Fragmente din conversațiile mele anterioare", "\n\nRăspunde la întrebarea mea folosind doar", "\n\nÎntrebarea mea:\n")] where s.hasPrefix(start) {
            guard !s.prefix(200).contains("documentele mele"), let r = s.range(of: rule),
                  let a = s.range(of: ask, range: r.upperBound..<s.endIndex) else { return nil }
            return String(s[a.upperBound...])
        }
        return nil
    }
    // citirea și curățarea în fundal; scrierea pe main (ca save), doar dacă fișierul nu s-a schimbat între timp
    @discardableResult
    static func compact(in base: URL, days: Double = 14) -> (chats: Int, saved: Int) {
        let limit = Date().timeIntervalSince1970 * 1000 - days * 864e5
        var res = (chats: 0, saved: 0)
        for e in list(in: base) where (e["updated"] as? Double ?? .infinity) < limit {
            guard let id = safe(e["id"] as? String ?? "") else { continue }
            let f = dir(base).appendingPathComponent(id + ".json")
            guard let d = try? Data(contentsOf: f), let s = slim(d) else { continue }
            let commit = {
                guard (try? Data(contentsOf: f)) == d, (try? s.write(to: f, options: .atomic)) != nil else { return }
                res.chats += 1; res.saved += d.count - s.count
            }
            if Thread.isMainThread { commit() } else { DispatchQueue.main.sync(execute: commit) }
        }
        return res
    }
}

// MARK: textul din fișierele adăugate cu „+” (PDF pe pagini, Word/RTF/ODT, HTML, text)

enum DocText {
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
            reply(["error": "Dictation is not installed. Run in Terminal: ./install-quick.sh --voice"]); return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    if ok { self.start(reply: reply) }
                    else { reply(["error": "No microphone access."]) }
                }
            }
            return
        default:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            reply(["error": "Microphone is blocked for Chat Rapid: allow it in System Settings › Privacy › Microphone."]); return
        }
        ensureServer()
        let u = URL(fileURLWithPath: NSTemporaryDirectory() + "chatrapid-voice.wav")
        try? FileManager.default.removeItem(at: u)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            let r = try AVAudioRecorder(url: u, settings: settings)
            guard r.record() else { reply(["error": "Can't start recording."]); return }
            recorder = r; file = u
            reply(["ok": true])
        } catch { reply(["error": "Microphone: \(error.localizedDescription)"]) }
    }

    func cancel() { recorder?.stop(); recorder = nil }

    func stop(reply: @escaping ([String: Any]) -> Void) {
        guard let r = recorder, let u = file else { reply(["error": "Not recording."]); return }
        let secs = r.currentTime
        r.stop(); recorder = nil
        if secs < 0.4 { reply(["text": ""]); return }
        guard let audio = try? Data(contentsOf: u) else { reply(["error": "Empty recording."]); return }
        transcribe(audio, reply: reply)
    }

    func transcribe(_ audio: Data, reply: @escaping ([String: Any]) -> Void) {
        ensureServer()
        waitReady(deadline: Date().addingTimeInterval(90)) { ok in
            guard ok else { reply(["error": "The dictation server didn't start (see logs/whisper.log)."]); return }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(self.port)/transcribe")!)
            req.httpMethod = "POST"
            req.httpBody = audio
            req.timeoutInterval = 120
            net.dataTask(with: req) { data, _, err in
                var out: [String: Any] = ["error": err?.localizedDescription ?? "Transcription failed."]
                if let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    out = j["text"] != nil ? ["text": j["text"]!, "language": j["language"] ?? ""] : ["error": j["error"] ?? "Transcription failed."]
                }
                DispatchQueue.main.async { reply(out) }
            }.resume()
        }
    }

    func health(_ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        req.timeoutInterval = 1
        net.dataTask(with: req) { _, resp, _ in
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

// MARK: căutare după sens în istoric: EmbeddingGemma-2 pe un llama-server separat (127.0.0.1:8083), pornit la nevoie și
// oprit după 5 minute fără folosire (~0.4 GB; nu trece prin router, deci nu scoate modelul de chat din memorie).
// Vectorii stau lângă istoric (history/vectors), nu pleacă de pe Mac.

final class Embedder {
    let root: String
    let port = 8083
    static let tag = "embeddinggemma-2-Q8_0/768"            // alt model → alt tag → se reindexează
    private var proc: Process?
    private var adopted = false                              // pornit de o instanță anterioară (închisă forțat): îl oprim tot noi
    private var idle: DispatchWorkItem?
    private let lock = NSLock()
    init(root: String) { self.root = root }

    var modelPath: String { root + "/models/embeddinggemma-2-Q8_0.gguf" }
    private var args: [String] { ["-m", modelPath, "--embedding", "--pooling", "mean", "--host", "127.0.0.1", "--port", String(port),
                                  "-ngl", "999", "-c", "8192", "-b", "2048", "-ub", "2048", "--parallel", "1"] }
    var serverBin: String? {
        let d = root + "/runtime"
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasPrefix("llama-b") }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return dirs.map { d + "/" + $0 + "/llama-server" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    var installed: Bool { FileManager.default.fileExists(atPath: modelPath) && serverBin != nil }
    var running: Bool { lock.lock(); defer { lock.unlock() }; return proc?.isRunning == true }

    private func sync(_ req: URLRequest) -> (Data, Int)? {
        let sem = DispatchSemaphore(value: 0)
        var out: (Data, Int)?
        net.dataTask(with: req) { d, r, _ in
            if let d = d, let h = r as? HTTPURLResponse { out = (d, h.statusCode) }
            sem.signal()
        }.resume()
        sem.wait()
        return out
    }
    private func health() -> Bool {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        req.timeoutInterval = 1
        return sync(req)?.1 == 200
    }
    // blocant (doar de pe coada de fundal): pornește serverul dacă nu răspunde și așteaptă să fie gata
    func ready(timeout: TimeInterval = 60) -> Bool {
        if health() {
            lock.lock(); if proc?.isRunning != true { adopted = true }; lock.unlock()
            touch(); return true
        }
        guard let bin = serverBin, FileManager.default.fileExists(atPath: modelPath) else { return false }
        lock.lock()
        if proc?.isRunning != true {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            let log = root + "/logs/embed.log"
            FileManager.default.createFile(atPath: log, contents: nil)
            if let h = FileHandle(forWritingAtPath: log) { p.standardOutput = h; p.standardError = h }
            do { try p.run(); proc = p } catch { lock.unlock(); return false }
        }
        lock.unlock()
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if health() { touch(); return true }
            if !running { return false }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }
    // vectori normalizați (cosinus = produs scalar); nil dacă serverul nu răspunde
    func embed(_ texts: [String]) -> [[Float]]? {
        var all: [[Float]] = []
        for i in stride(from: 0, to: texts.count, by: 16) {
            let part = Array(texts[i..<min(i + 16, texts.count)])
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/embeddings")!)
            req.httpMethod = "POST"; req.timeoutInterval = 120
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["input": part, "model": "embed"])
            guard let (d, code) = sync(req), code == 200,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let data = j["data"] as? [[String: Any]], data.count == part.count else { return nil }
            for item in data.sorted(by: { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }) {
                guard let e = item["embedding"] as? [Double], !e.isEmpty else { return nil }
                var v = e.map { Float($0) }
                let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
                if n > 0 { for k in v.indices { v[k] /= n } }
                all.append(v)
            }
        }
        touch()
        return all
    }
    func touch() {
        DispatchQueue.main.async {
            self.idle?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.stop() }
            self.idle = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: w)
        }
    }
    func stop() {
        lock.lock(); defer { lock.unlock() }
        if let p = proc, p.isRunning { p.terminate() }
        proc = nil
        if adopted {      // doar serverul nostru de embeddings (aceleași argumente), nu routerul de chat
            adopted = false
            let k = Process()
            k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            k.arguments = ["-f", NSRegularExpression.escapedPattern(for: args.joined(separator: " "))]
            try? k.run()
        }
    }
}

// indexul: pentru fiecare conversație, bucăți (un tur sau o fereastră dintr-un răspuns lung) + vectorii lor
final class HistVec {
    let base: URL, emb: Embedder
    weak var app: AppDelegate?
    private let q = DispatchQueue(label: "chatrapid.histvec")       // indexarea și căutarea, pe rând
    private struct Conv { var updated: Double; var turns: [Int]; var texts: [String]; var vecs: [Float] }
    private var cache: [String: Conv] = [:]
    private var loaded = false
    private var pending = 0
    init(base: URL, emb: Embedder) { self.base = base; self.emb = emb }
    var dir: URL {
        let d = History.dir(base).appendingPathComponent("vectors", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // turul k → bucăți de ≤1400 caractere (întrebarea + răspunsul; ferestre cu suprapunere pentru răspunsuri lungi)
    static func chunks(_ conv: [String: Any]) -> [(turn: Int, text: String)] {
        let turns = conv["turns"] as? [[String: Any]] ?? []
        var out: [(Int, String)] = []
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\\[\\d+\\]", with: "", options: .regularExpression)
             .replacingOccurrences(of: "[*#`>|]+", with: "", options: .regularExpression)
             .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
             .replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
             .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (k, t) in turns.enumerated() {
            if t["photos"] != nil { continue }
            // răspunsurile despre istoric („ce am discutat…?”) nu intră în index: ar deveni surse pentru ele însele
            if let src = t["src"] as? [[String: Any]], !src.isEmpty, src.allSatisfy({ $0["kind"] as? String == "hist" }) { continue }
            let ask = clean(String((t["ask"] as? String ?? "").prefix(300)))
            let ans = clean(t["answer"] as? String ?? "")
            if ask.isEmpty && ans.isEmpty { continue }
            if ask.count + ans.count <= 1400 { out.append((k, ask + "\n" + ans)); continue }
            let a = Array(ans), head = String(ask.prefix(150)), step = 1200, w = 1400 - head.count
            var i = 0
            while i < a.count && out.count < 80 {
                out.append((k, head + "\n" + String(a[i..<min(i + w, a.count)])))
                i += step
            }
        }
        return Array(out.prefix(80))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".json") {
            let id = String(f.dropLast(5))
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(f)),
                  let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any], m["model"] as? String == Embedder.tag,
                  let turns = m["turns"] as? [Int], let texts = m["texts"] as? [String], turns.count == texts.count,
                  let raw = try? Data(contentsOf: dir.appendingPathComponent(id + ".f32")), raw.count == turns.count * 768 * 4 else { continue }
            let vecs = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            cache[id] = Conv(updated: m["updated"] as? Double ?? 0, turns: turns, texts: texts, vecs: vecs)
        }
    }

    // ce s-a schimbat de la ultima indexare (conversații noi/continuate, șterse); doar pe coada q
    private func syncIndex(progress: @escaping (Int, Int) -> Void) -> Bool {
        load()
        let idx = History.list(in: base)
        let ids = Set(idx.compactMap { $0["id"] as? String })
        for id in cache.keys where !ids.contains(id) { drop(id) }
        let todo = idx.filter { e in
            guard let id = e["id"] as? String else { return false }
            return cache[id]?.updated != (e["updated"] as? Double ?? 0)
        }
        if todo.isEmpty { return true }
        guard emb.ready() else { return false }
        for (n, e) in todo.enumerated() {
            guard let id = e["id"] as? String, let s = History.load(id, in: base),
                  let conv = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { continue }
            let title = ((e["title"] as? String) ?? "none").replacingOccurrences(of: "|", with: " ")
            let ch = Self.chunks(conv)
            var vecs: [Float] = []
            if !ch.isEmpty {
                guard let v = emb.embed(ch.map { "title: \(title.prefix(100)) | text: \($0.text)" }), v.allSatisfy({ $0.count == 768 }) else { return false }
                vecs = v.flatMap { $0 }
            }
            let c = Conv(updated: e["updated"] as? Double ?? 0, turns: ch.map { $0.turn }, texts: ch.map { $0.text }, vecs: vecs)
            cache[id] = c
            let meta: [String: Any] = ["model": Embedder.tag, "updated": c.updated, "turns": c.turns, "texts": c.texts]
            if let d = try? JSONSerialization.data(withJSONObject: meta) {
                try? vecs.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: dir.appendingPathComponent(id + ".f32"), options: .atomic)
                try? d.write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
            }
            if todo.count > 3 { progress(n + 1, todo.count) }
        }
        return true
    }
    private func drop(_ id: String) {
        cache[id] = nil
        for ext in [".json", ".f32"] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ext)) }
    }
    func remove(_ id: String) { guard History.safe(id) != nil else { return }; q.async { self.drop(id) } }

    // după o salvare: dacă serverul e deja pornit, indexăm în fundal (peste 15 s, o dată); altfel la următoarea căutare
    func changed() {
        guard emb.running else { return }
        pending += 1
        let mine = pending
        q.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self = self, mine == self.pending else { return }
            _ = self.syncIndex { _, _ in }
        }
    }

    // cele mai apropiate bucăți de întrebare; from/to (ms) filtrează după data conversației
    func search(_ text: String, from: Double?, to: Double?, k: Int, done: @escaping ([String: Any]) -> Void) {
        let reply = { (r: [String: Any]) in DispatchQueue.main.async { done(r) } }
        guard emb.installed else { reply(["why": "missing"]); return }
        q.async {
            let ok = self.syncIndex { n, total in DispatchQueue.main.async { self.app?.callJS("histIndexing", n, total) } }
            guard ok, let qv = self.emb.embed(["task: search result | query: " + text])?.first, qv.count == 768 else { reply(["why": "server"]); return }
            let meta = Dictionary(History.list(in: self.base).compactMap { e in (e["id"] as? String).map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
            var hits: [(Float, String, Int)] = []
            for (id, c) in self.cache {
                let upd = meta[id]?["updated"] as? Double ?? c.updated
                if let f = from, upd < f { continue }
                if let t = to, upd > t { continue }
                c.vecs.withUnsafeBufferPointer { v in
                    for i in 0..<c.turns.count {
                        var dot: Float = 0
                        let o = i * 768
                        for j in 0..<768 { dot += v[o + j] * qv[j] }
                        hits.append((dot, id, i))
                    }
                }
            }
            hits.sort { $0.0 > $1.0 }
            let out: [[String: Any]] = hits.prefix(k).map { h in
                let c = self.cache[h.1]!, m = meta[h.1]
                return ["id": h.1, "turn": c.turns[h.2], "text": c.texts[h.2], "score": Double(h.0),
                        "title": m?["title"] as? String ?? "", "updated": m?["updated"] as? Double ?? c.updated]
            }
            reply(["hits": out, "chunks": hits.count])
        }
    }
}

// MARK: Calendar și Reminders (EventKit): se scrie doar după click pe „Add” în cardul de confirmare din chat.
// Calendar: acces doar de scriere (aplicația adaugă evenimente, nu-ți citește calendarul). Reminders: macOS nu are acces doar
// de scriere, deci e acces complet, dar citim doar numele listelor (ca să alegi unde pui sarcinile).

final class Agenda {
    let store = EKEventStore()
    private var added: [String: EKCalendarItem] = [:]     // pentru Undo, cât rulează aplicația
    static let fmt: (DateFormatter, DateFormatter) = {
        let a = DateFormatter(), b = DateFormatter()
        a.locale = Locale(identifier: "en_US_POSIX"); a.dateFormat = "yyyy-MM-dd'T'HH:mm"
        b.locale = Locale(identifier: "en_US_POSIX"); b.dateFormat = "yyyy-MM-dd"
        return (a, b)
    }()
    // „2026-12-11T10:00” (ora locală) sau „2026-12-11” (toată ziua)
    static func date(_ v: Any?) -> (Date, Bool)? {
        guard let s = v as? String else { return nil }
        if s.count >= 16, let d = fmt.0.date(from: String(s.prefix(16))) { return (d, true) }
        if s.count >= 10, let d = fmt.1.date(from: String(s.prefix(10))) { return (d, false) }
        return nil
    }
    private func keep(_ it: EKCalendarItem) -> String { let id = UUID().uuidString; added[id] = it; return id }
    private static func text(_ v: Any?) -> String? {
        let s = (v as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines); return s.isEmpty ? nil : s
    }

    func calAdd(_ b: [String: Any], done: @escaping ([String: Any]) -> Void) {
        store.requestWriteOnlyAccessToEvents { ok, _ in DispatchQueue.main.async {
            guard ok else { done(["why": "denied"]); return }
            guard let (start, timed) = Self.date(b["start"]) else { done(["why": "date"]); return }
            let allDay = b["allDay"] as? Bool ?? !timed
            let e = EKEvent(eventStore: self.store)
            e.title = Self.text(b["title"]) ?? "Event"
            e.startDate = start
            e.endDate = Self.date(b["end"]).map { $0.0 }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(allDay ? 86400 : 3600)
            e.isAllDay = allDay
            e.location = Self.text(b["location"])
            e.notes = Self.text(b["notes"])
            if !allDay, let m = (b["alert"] as? NSNumber)?.intValue, m >= 0 { e.addAlarm(EKAlarm(relativeOffset: TimeInterval(-60 * m))) }
            guard let cal = self.store.defaultCalendarForNewEvents else { done(["why": "nocal"]); return }
            e.calendar = cal
            do {
                try self.store.save(e, span: .thisEvent, commit: true)
                done(["ids": [self.keep(e)], "where": cal.title])
            } catch { done(["why": error.localizedDescription]) }
        } }
    }

    func todoLists(done: @escaping ([String: Any]) -> Void) {
        store.requestFullAccessToReminders { ok, _ in DispatchQueue.main.async {
            guard ok else { done(["why": "denied"]); return }
            let def = self.store.defaultCalendarForNewReminders()?.calendarIdentifier ?? ""
            done(["lists": self.store.calendars(for: .reminder).map { ["id": $0.calendarIdentifier, "title": $0.title] }, "default": def])
        } }
    }

    func todoAdd(_ items: [[String: Any]], list: String, done: @escaping ([String: Any]) -> Void) {
        store.requestFullAccessToReminders { ok, _ in DispatchQueue.main.async {
            guard ok else { done(["why": "denied"]); return }
            guard let cal = self.store.calendar(withIdentifier: list) ?? self.store.defaultCalendarForNewReminders() else { done(["why": "nolist"]); return }
            var made: [EKReminder] = []
            for i in items {
                guard let title = Self.text(i["title"]) else { continue }
                let r = EKReminder(eventStore: self.store)
                r.title = title; r.calendar = cal; r.notes = Self.text(i["notes"])
                if let (d, timed) = Self.date(i["due"]) {
                    r.dueDateComponents = Calendar.current.dateComponents(timed ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: d)
                    if timed { r.addAlarm(EKAlarm(absoluteDate: d)) }
                }
                do { try self.store.save(r, commit: false); made.append(r) } catch { continue }
            }
            do { try self.store.commit() } catch { done(["why": error.localizedDescription]); return }
            done(["ids": made.map { self.keep($0) }, "where": cal.title])
        } }
    }

    func undo(_ ids: [String], done: @escaping ([String: Any]) -> Void) {
        var failed = 0
        for id in ids {
            guard let it = added[id] else { failed += 1; continue }
            do {
                if let e = it as? EKEvent { try store.remove(e, span: .thisEvent, commit: false) }
                else if let r = it as? EKReminder { try store.remove(r, commit: false) }
                added[id] = nil
            } catch { failed += 1 }
        }
        do { try store.commit() } catch { failed = ids.count }
        done(failed == 0 ? ["ok": true] : ["why": "undo", "failed": failed])
    }
}

// MARK: citire cu voce: vocile macOS (offline); răspunsul e citit propoziție cu propoziție, pe măsură ce se scrie

final class Speaker: NSObject, AVSpeechSynthesizerDelegate, NSSpeechSynthesizerDelegate {
    let synth = AVSpeechSynthesizer()
    weak var app: AppDelegate?
    private(set) var id = ""            // răspunsul citit acum (id din JS)
    private var queue: [(lang: String, text: String)] = []      // bucăți încă necitite; prima e cea citită acum
    private var siri: NSSpeechSynthesizer?                       // doar cât citește vocea Siri
    var silent: URL?                                             // teste: sinteză în fișier / memorie, fără sunet
    private(set) var log: [String] = []                          // teste: ce motor a citit fiecare bucată

    override init() { super.init(); synth.delegate = self }

    // Vocile Siri nu apar în lista pentru aplicații, dar NSSpeechSynthesizer fără voce cerută o folosește pe cea aleasă de
    // utilizator în System Settings (vocea sistemului). O luăm la engleză doar când acolo chiar e aleasă o voce Siri
    // și limba sistemului e engleza; altfel, cea mai bună voce obișnuită.
    static func siriVoice(_ lang: String) -> String? {
        guard lang == "en", Locale.preferredLanguages.first?.hasPrefix("en") == true, NSSpeechSynthesizer.defaultVoice.rawValue.isEmpty,
              let a = UserDefaults(suiteName: "com.apple.Accessibility")?.array(forKey: "SpokenContentDefaultVoiceSelectionsByLanguage") else { return nil }
        for k in a.indices.dropLast() where (a[k] as? String)?.hasPrefix("en") == true {
            if let v = (a[k + 1] as? [String: Any])?["voiceId"] as? String, v.lowercased().contains("siri") { return v }
        }
        return nil
    }

    // cea mai bună voce instalată pentru limbă (Premium > Enhanced > implicită), fără vocile „novelty” și Personal Voice
    static func voice(_ lang: String) -> AVSpeechSynthesisVoice? {
        let l = lang.lowercased()
        let want = l.isEmpty ? "en" : String(l.prefix(2))
        let pref = want == "en" ? (Locale.current.region?.identifier == "GB" ? "en-gb" : "en-us") : ""
        let all = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(want) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        func rank(_ v: AVSpeechSynthesisVoice) -> Int { v.quality.rawValue * 10 + (v.language.lowercased() == pref ? 1 : 0) }
        return all.max { rank($0) < rank($1) } ?? AVSpeechSynthesisVoice(language: want == "ro" ? "ro-RO" : "en-US")
    }

    func speak(id: String, text: String, lang: String) {
        if id != self.id { stop(); self.id = id }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let idle = queue.isEmpty
        queue += Self.segments(t, base: lang)
        if idle { app?.callJS("speakState", id, true); play() }
    }

    // bucățile se citesc pe rând, fiecare cu motorul ei (Siri sau vocile obișnuite)
    private func play() {
        guard let s = queue.first else { app?.callJS("speakState", id, false); return }
        if Self.siriVoice(s.lang) != nil, let n = NSSpeechSynthesizer(voice: nil) {
            n.delegate = self; siri = n
            if silent.map({ n.startSpeaking(s.text, to: $0) }) ?? n.startSpeaking(s.text) { log.append("siri:" + s.lang); return }
            n.delegate = nil; siri = nil
        }
        log.append("av:" + s.lang)
        let u = AVSpeechUtterance(string: s.text)
        u.voice = Self.voice(s.lang)
        if silent != nil {
            var ended = false
            synth.write(u) { [weak self] b in
                if (b as? AVAudioPCMBuffer)?.frameLength == 0 { DispatchQueue.main.async { if !ended { ended = true; self?.next() } } }
            }
        } else { synth.speak(u) }
    }
    private func next() { if !queue.isEmpty { queue.removeFirst(); play() } }
    func speechSynthesizer(_ s: NSSpeechSynthesizer, didFinishSpeaking ok: Bool) {
        guard s === siri else { return }
        siri = nil; next()
    }

    // textul pe bucăți, fiecare în limba ei (română / engleză), ca engleza să nu fie citită de Ioana și invers.
    // Propozițiile scurte sau nesigure rămân în limba răspunsului; la alte limbi, tot textul are o singură voce.
    static func segments(_ text: String, base: String) -> [(lang: String, text: String)] {
        let base = base.isEmpty ? "en" : String(base.lowercased().prefix(2))
        guard base == "ro" || base == "en" else { return [(base, text)] }
        var out: [(lang: String, text: String)] = []
        let tok = NLTokenizer(unit: .sentence), rec = NLLanguageRecognizer()
        tok.string = text
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let s = String(text[r])
            var lang = base
            if s.range(of: "[ăâîșțşţ]", options: [.regularExpression, .caseInsensitive]) != nil { lang = "ro" }
            else if s.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).count >= 3 {
                rec.reset(); rec.languageConstraints = [.romanian, .english]; rec.processString(s)
                if let (l, p) = rec.languageHypotheses(withMaximum: 1).first, p >= 0.85 { lang = l == .romanian ? "ro" : "en" }
            }
            if let last = out.last, last.lang == lang { out[out.count - 1].text += s } else { out.append((lang, s)) }
            return true
        }
        return out.isEmpty ? [(base, text)] : out
    }

    func stop() {
        guard !queue.isEmpty || synth.isSpeaking else { return }
        queue = []
        siri?.delegate = nil; siri?.stopSpeaking(); siri = nil
        synth.stopSpeaking(at: .immediate)
        app?.callJS("speakState", id, false)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        if siri == nil { next() }
    }
}

// MARK: ședințe: microfonul (eu) + sunetul Mac-ului (ceilalți din Zoom, Meet, Teams…), transcrise local cu Whisper
// pe bucăți de ~25–33 s tăiate în pauze. Fără difuzoare→microfon dublat: cât timp Mac-ul redă voci, microfonul e ignorat.
// Nimic nu se scrie pe disc: bucățile merg în memorie la serverul Whisper local, textul ajunge în pagină.
final class Meeting: NSObject, SCStreamOutput, SCStreamDelegate {
    let voice: Voice
    var onSeg: (([String: Any]) -> Void)?          // pe main: {who: "me"|"them", t: secunde de la start, text, language}
    var onProblem: ((String) -> Void)?              // pe main: sunetul s-a oprit la mijloc și nu a mai pornit
    private var micObs: NSObjectProtocol?
    var onLevel: ((Bool, Bool) -> Void)?            // pe main, o dată pe secundă: se aude microfonul / sunetul Mac-ului
    var onDone: ((Double) -> Void)?                 // pe main, după ce s-a transcris tot ce s-a înregistrat
    private(set) var on = false
    private(set) var stopping = false
    private var starting = false                    // între cerere și captura pornită: a doua pornire e refuzată
    private(set) var started = Date()
    var echoGuard = true                           // microfonul aude boxele: ce se aude în el cât vorbesc ceilalți nu e „Me”
    private let q = DispatchQueue(label: "chatrapid.meeting")
    private var engine: AVAudioEngine?
    private var stream: SCStream?
    private var micConv: AVAudioConverter?, sysConv: AVAudioConverter?
    private var mediaT0 = 0.0
    final class Track {
        let who: String
        var buf: [Float] = [], start = 0.0
        var voiced = 0.0, lastVoice = 0                 // secunde cu voce în buf; unde s-a auzit ultima oară
        init(_ w: String) { who = w }
    }
    private var me = Track("me"), them = Track("them")
    private var sysSpans: [(Double, Double)] = []   // când a redat Mac-ul sunet (secunde de la start)
    private var micHold: [(Double, [Float])] = []   // microfonul așteaptă 0.6 s: sunetul Mac-ului vine cu întârziere
    private var heardMe = -9.0, heardThem = -9.0
    private var nMic = 0, nSys = 0, nTap = 0, nRaw = 0
    var debugCounts: (Int, Int) { q.sync { (nMic, nSys) } }
    var debugTap: (Int, Int) { q.sync { (nTap, nRaw) } }
    private(set) var micFormat = ""
    private var pending = 0, drained = false, stopSecs = 0.0
    private var levelTimer: Timer?
    static let fmt16k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    init(voice: Voice) { self.voice = voice }
    // căștile (cu fir sau Bluetooth) nu se aud în microfon: fără ecou de oprit, nu mai tăiem ce spui peste ceilalți
    static func output() -> (headphones: Bool, kind: String) {
        var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return (false, "unknown") }
        var transport = UInt32(0); size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &transport) == noErr else { return (false, "unknown") }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return (true, "bluetooth")
        case kAudioDeviceTransportTypeBuiltIn:
            var src = UInt32(0); size = UInt32(MemoryLayout<UInt32>.size)
            addr.mSelector = kAudioDevicePropertyDataSource; addr.mScope = kAudioDevicePropertyScopeOutput
            let hp = AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &src) == noErr && src == 0x6864706E   // 'hdpn'
            return (hp, hp ? "headphones" : "speakers")
        default: return (false, "other")
        }
    }
    var elapsed: Double { on ? Date().timeIntervalSince(started) : 0 }

    func start(done: @escaping ([String: Any]) -> Void) {
        guard !on, !stopping, !starting else { done(["error": "A meeting is already being recorded."]); return }
        guard voice.installed else { done(["error": "Transcription isn't installed. Run in Terminal: ./install-quick.sh --voice"]); return }
        starting = true
        let go: (Bool) -> Void = { mic in DispatchQueue.main.async { self.begin(mic: mic, done: done) } }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: go(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { go($0) }
        default: go(false)
        }
    }
    private func begin(mic: Bool, done: @escaping ([String: Any]) -> Void) {
        guard !on else { starting = false; done(["error": "A meeting is already being recorded."]); return }
        me = Track("me"); them = Track("them"); sysSpans = []; micHold = []; heardMe = -9; heardThem = -9
        micConv = nil; sysConv = nil
        mediaT0 = CACurrentMediaTime(); started = Date(); echoGuard = !Self.output().headphones
        voice.ensureServer()                         // Whisper pornește cât vorbiți primele secunde
        var sources: [String] = [], warn: [String] = []
        if mic {
            do { try startMic(); sources.append("mic") } catch { warn.append("Microphone: \(error.localizedDescription).") }
        } else {
            warn.append("The microphone is blocked for Chat Rapid (System Settings › Privacy & Security › Microphone): only the Mac's sound is recorded.")
        }
        let finish: (Bool) -> Void = { sys in
            if sys { sources.append("sys") }
            self.starting = false
            guard !sources.isEmpty else { done(["error": warn.first ?? "Nothing to record."]); return }
            self.on = true
            self.levelTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                let now = CACurrentMediaTime() - self.mediaT0, hp = Self.output().headphones   // căștile se pot pune și în timpul ședinței
                self.q.async {
                    self.echoGuard = !hp
                    let a = now - self.heardMe < 1.3, b = now - self.heardThem < 1.3
                    DispatchQueue.main.async { self.onLevel?(a, b) }
                }
            }
            done(["ok": true, "sources": sources, "warn": warn.joined(separator: " ")])
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            warn.append("To also hear the others in the call, allow Chat Rapid in System Settings › Privacy & Security › Screen & System Audio Recording (then Quit & Reopen it). Only your microphone is recorded now.")
            finish(false); return
        }
        startSystemAudio { ok, err in
            DispatchQueue.main.async {
                if !ok { warn.append("The Mac's sound can't be recorded (\(err ?? "unknown error")): only your microphone is.") }
                finish(ok)
            }
        }
    }
    private func startMic() throws {
        let e = AVAudioEngine()
        let input = e.inputNode
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else {
            throw NSError(domain: "Meeting", code: 1, userInfo: [NSLocalizedDescriptionKey: "no input device"])
        }
        micFormat = "\(Int(f.sampleRate)) Hz × \(f.channelCount)"
        input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] buf, _ in
            guard let self = self else { return }
            let t = CACurrentMediaTime() - self.mediaT0
            let s = Self.to16k(buf, &self.micConv)              // aici, nu pe altă coadă: bufferul e reciclat
            let raw = Int(buf.frameLength)
            self.q.async { self.nTap += 1; self.nRaw += raw; self.feedMic(s, at: t) }
        }
        e.prepare()
        try e.start()
        engine = e
        // căști puse sau scoase, alt microfon: motorul se oprește singur; îl pornim din nou, pe noul microfon
        if let o = micObs { NotificationCenter.default.removeObserver(o) }
        micObs = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in self?.micChanged() }
    }
    func micChanged() {
        guard on, let e = engine else { return }
        e.inputNode.removeTap(onBus: 0); e.stop(); engine = nil
        retryMic(3)
    }
    private func retryMic(_ left: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.on, self.engine == nil else { return }
            do { try self.startMic(); self.onProblem?("") }
            catch { left > 1 ? self.retryMic(left - 1) : self.onProblem?("The microphone stopped (\(error.localizedDescription)): you are no longer recorded. Stop the meeting and start a new one.") }
        }
    }
    private func startSystemAudio(_ done: @escaping (Bool, String?) -> Void) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, err in
            guard let display = content?.displays.first else { done(false, err?.localizedDescription ?? "no display"); return }
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 16000
            cfg.channelCount = 1
            cfg.width = 2; cfg.height = 2                          // imaginea nu ne trebuie: cât mai mică, un cadru pe secundă
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            cfg.showsCursor = false
            let s = SCStream(filter: SCContentFilter(display: display, excludingApplications: [], exceptingWindows: []),
                             configuration: cfg, delegate: self)
            do {
                try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.q)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.q)
            } catch { done(false, error.localizedDescription); return }
            s.startCapture { e in
                if let e = e { done(false, e.localizedDescription) } else { self.stream = s; done(true, nil) }
            }
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, on, sb.isValid, let fd = sb.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return }
        var desc = asbd.pointee
        let n = CMSampleBufferGetNumSamples(sb)
        guard n > 0, let f = AVAudioFormat(streamDescription: &desc),
              let pcm = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)) else { return }
        pcm.frameLength = AVAudioFrameCount(n)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(n), into: pcm.mutableAudioBufferList) == noErr else { return }
        feedSys(Self.to16k(pcm, &sysConv), at: CACurrentMediaTime() - mediaT0)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            self.stream = nil
            guard self.on else { return }
            // ecran deconectat: încă o încercare; permisiune retrasă: rămâne microfonul, dar se vede în bară
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard self.on, self.stream == nil else { return }
                self.startSystemAudio { ok, _ in DispatchQueue.main.async {
                    if !self.on, let s = self.stream { self.stream = nil; s.stopCapture { _ in } }       // oprită între timp
                    else if !ok { self.onProblem?("The Mac's sound stopped being recorded: only your microphone is, from now on.") }
                } }
            }
        }
    }

    static func to16k(_ buf: AVAudioPCMBuffer, _ conv: inout AVAudioConverter?) -> [Float] {
        guard buf.frameLength > 0, buf.format.sampleRate > 0 else { return [] }
        if conv == nil || conv!.inputFormat != buf.format {
            conv = AVAudioConverter(from: buf.format, to: fmt16k)
            conv?.downmix = true
        }
        guard let c = conv,
              let out = AVAudioPCMBuffer(pcmFormat: fmt16k, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * 16000 / buf.format.sampleRate) + 64)
        else { return [] }
        var given = false
        var err: NSError?
        c.convert(to: out, error: &err) { _, st in
            if given { st.pointee = .noDataNow; return nil }
            given = true; st.pointee = .haveData; return buf
        }
        guard err == nil, let p = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
    }
    static func rms(_ s: [Float], _ from: Int, _ n: Int) -> Float {
        guard n > 0, from >= 0, from + n <= s.count else { return 0 }
        var sum: Float = 0
        for i in from..<(from + n) { sum += s[i] * s[i] }
        return (sum / Float(n)).squareRoot()
    }

    // t = secunde de la start, la sfârșitul acestor eșantioane
    func feedMic(_ s: [Float], at t: Double) {
        guard !s.isEmpty else { return }
        nMic += s.count
        if Self.rms(s, 0, s.count) > 0.012 { heardMe = t }
        micHold.append((t, s))
        flushMic(now: t)
    }
    func feedSys(_ s: [Float], at t: Double) {
        guard !s.isEmpty else { return }
        nSys += s.count
        let dur = Double(s.count) / 16000
        if Self.rms(s, 0, s.count) > 0.006 {
            heardThem = t
            if let last = sysSpans.last, t - dur - last.1 < 0.3 { sysSpans[sysSpans.count - 1].1 = t }
            else { sysSpans.append((t - dur, t)) }
        }
        add(s, to: them, end: t)
    }
    private func flushMic(now: Double, all: Bool = false) {
        while let first = micHold.first, all || now - first.0 > 0.6 {
            micHold.removeFirst()
            let (t, s) = first
            let a = t - Double(s.count) / 16000 - 0.25, b = t + 0.25
            let echo = echoGuard && sysSpans.contains { $0.0 < b && $0.1 > a }
            add(echo ? [Float](repeating: 0, count: s.count) : s, to: me, end: t)
        }
        sysSpans.removeAll { now - $0.1 > 15 }
    }
    // o bucată = o replică: se trimite când vorbitorul face o pauză de 1.5 s (sau la 25 s, într-o pauză scurtă)
    private func add(_ s: [Float], to tr: Track, end t: Double) {
        if tr.buf.isEmpty { tr.start = max(0, t - Double(s.count) / 16000) }
        tr.buf.append(contentsOf: s)
        if Self.rms(s, 0, s.count) > 0.01 { tr.voiced += Double(s.count) / 16000; tr.lastVoice = tr.buf.count }
        if tr.voiced == 0 {                                   // liniște: păstrăm doar ultima jumătate de secundă
            if tr.buf.count > 16000 { let drop = tr.buf.count - 8000; tr.buf.removeFirst(drop); tr.start += Double(drop) / 16000 }
            return
        }
        if tr.voiced >= 1 && tr.buf.count - tr.lastVoice >= 24000 { cut(tr, at: min(tr.buf.count, tr.lastVoice + 8000)) }
        else if tr.buf.count >= 16000 * 25 { cut(tr) }
    }
    private func recount(_ tr: Track) {
        tr.voiced = 0; tr.lastVoice = 0
        var i = 0
        while i < tr.buf.count {
            let n = min(1600, tr.buf.count - i)
            if Self.rms(tr.buf, i, n) > 0.01 { tr.voiced += Double(n) / 16000; tr.lastVoice = i + n }
            i += n
        }
    }
    // tăietura: după replică, sau în cea mai liniștită clipă (0.3 s) din ultimele 8 s, ca să nu rupem cuvinte; la oprire, tot
    private func cut(_ tr: Track, at given: Int? = nil, final: Bool = false) {
        var at = given ?? tr.buf.count
        if !final && given == nil {
            let win = 4800, step = 800
            var best = Float.greatestFiniteMagnitude, found = -1
            var i = max(0, tr.buf.count - 16000 * 8)
            while i + win <= tr.buf.count {
                let r = Self.rms(tr.buf, i, win)
                if r < best { best = r; found = i + win / 2 }
                i += step
            }
            guard found > 0 else { return }
            at = found
        }
        guard at > 0 else { return }
        let piece = Array(tr.buf[0..<at]), start = tr.start
        tr.buf.removeFirst(at)
        tr.start = start + Double(at) / 16000
        recount(tr)
        transcribe(piece, who: tr.who, at: start)
    }
    // secunde în care se vorbește (cadre de 30 ms peste zgomotul de fond): liniștea nu ajunge la Whisper
    static func speechSecs(_ s: [Float]) -> Double {
        let f = 480
        guard s.count >= f * 4 else { return 0 }
        var lv: [Float] = []
        var i = 0
        while i + f <= s.count { lv.append(rms(s, i, f)); i += f }
        let floor = lv.sorted()[lv.count / 5]
        let thr = max(0.008, floor * 3)
        return Double(lv.filter { $0 > thr }.count) * 0.03
    }
    // ce „aude” Whisper în zgomot („Thank you.”, „Mulțumesc pentru vizionare!”, subtitrări…)
    static func hallucination(_ text: String, speech: Double) -> Bool {
        let x = text.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines).union(.symbols))
        if x.count < 2 { return true }
        if ["subtitrare", "subtitles by", "amara.org", "sous-titres", "untertitel"].contains(where: { x.contains($0) }) { return true }
        let junk = ["thank you", "thanks for watching", "thank you for watching", "thank you very much", "mulțumesc", "vă mulțumesc",
                    "mulțumesc pentru vizionare", "mulțumim pentru vizionare", "you", "bye", "la revedere", "music", "muzică", "ok", "okay"]
        return speech < 2.5 && junk.contains(x)
    }
    static func wav(_ s: [Float]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + s.count * 2)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(s.count * 2))
        let pcm = s.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
    private func transcribe(_ s: [Float], who: String, at t: Double) {
        let speech = Self.speechSecs(s)
        guard speech >= 0.6 else { return }
        let audio = Self.wav(s)
        // bucata rămâne numărată în `pending` și cât așteaptă reîncercarea: altfel ședința s-ar încheia fără ea
        func go(_ retry: Bool) {
            self.voice.transcribe(audio) { r in
                if r["error"] != nil, retry {               // serverul abia pornea / a căzut: încă o dată, peste 3 s
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { go(false) }
                    return
                }
                self.pending -= 1
                let text = (r["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, !Self.hallucination(text, speech: speech) {
                    self.onSeg?(["who": who, "t": (t * 10).rounded() / 10, "text": text, "language": r["language"] ?? ""])
                }
                self.checkDone()
            }
        }
        DispatchQueue.main.async { self.pending += 1; go(true) }
    }
    func stop() {
        guard on else { return }
        on = false; stopping = true; drained = false
        levelTimer?.invalidate(); levelTimer = nil
        if let o = micObs { NotificationCenter.default.removeObserver(o); micObs = nil }
        if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop(); engine = nil }
        if let s = stream { stream = nil; s.stopCapture { _ in } }
        let secs = Date().timeIntervalSince(started)
        q.async {
            self.flushMic(now: .infinity, all: true)
            self.cut(self.me, final: true); self.cut(self.them, final: true)
            DispatchQueue.main.async { self.stopSecs = secs; self.drained = true; self.checkDone() }
        }
    }
    private func checkDone() {
        guard stopping, drained, pending == 0 else { return }
        stopping = false; drained = false
        onDone?(stopSecs)
    }
    // test: două fișiere (eu / ceilalți) trecute prin același drum, cu ceas simulat (100 ms pe pas), fără microfon
    func simulate(me m: [Float], them th: [Float], echo: Bool) {
        on = true; started = Date().addingTimeInterval(-Double(max(m.count, th.count)) / 16000)
        q.async {
            let n = max(m.count, th.count), step = 1600
            var i = 0
            while i < n {
                let t = Double(min(i + step, n)) / 16000
                let a = i < th.count ? Array(th[i..<min(i + step, th.count)]) : [Float](repeating: 0, count: step)
                var b = i < m.count ? Array(m[i..<min(i + step, m.count)]) : [Float](repeating: 0, count: step)
                if echo { for k in 0..<min(a.count, b.count) { b[k] += a[k] * 0.35 } }    // difuzoare → microfon
                self.feedSys(a, at: t)
                self.feedMic(b, at: t)
                i += step
            }
            DispatchQueue.main.async { self.stop() }
        }
    }
    static func readWav(_ path: String) -> [Float] {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)), d.count > 44,
              let r = d.range(of: Data("data".utf8)) else { return [] }
        let body = d.subdata(in: min(d.count, r.upperBound + 4)..<d.count)
        return body.withUnsafeBytes { p in p.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 } }
    }
}

// MARK: dictare în orice aplicație: ține ⌥ dreapta, vorbește, eliberează → textul apare unde e cursorul

final class Dictation {
    unowned let app: AppDelegate
    let hud = DictationHUD()
    var monitors: [Any] = []
    var rightDown = false, active = false, started = false, busy = false
    var timer: DispatchWorkItem?
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "dictateAnywhere") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "dictateAnywhere") }
    }
    var cleanup: Bool {
        get { UserDefaults.standard.object(forKey: "dictateCleanup") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "dictateCleanup") }
    }
    var inUse: Bool { active || busy }

    init(app: AppDelegate) { self.app = app }

    // monitoare globale (cer Accessibility): nu primesc tastele apăsate în Chat Rapid, unde „ține ⌥” dictează în câmp
    func install() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in self?.flagsChanged(e) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown],
                                                     handler: { [weak self] _ in self?.interrupt() }) {
            monitors.append(m)
        }
        // ⌥ dreapta eliberat în Chat Rapid (monitorul global nu-l vede): altfel starea rămâne „ținut” și dictarea nu mai pornește
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            if let self = self, e.keyCode == 61, e.modifierFlags.rawValue & 0x40 == 0, self.rightDown {
                self.rightDown = false
                self.timer?.cancel(); self.timer = nil
                if self.active { self.finish() }
            }
            return e
        }) { monitors.append(m) }
    }

    func flagsChanged(_ e: NSEvent) {
        let right = e.modifierFlags.rawValue & 0x40 != 0          // NX_DEVICERALTKEYMASK: ⌥ din dreapta
        if e.keyCode == 61 {                                       // kVK_RightOption
            if right && !rightDown {
                rightDown = true
                let others = e.modifierFlags.intersection([.command, .control, .shift])
                guard enabled, others.isEmpty, !inUse, app.voice.recorder == nil else { return }
                let t = DispatchWorkItem { [weak self] in self?.begin() }
                timer = t
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: t)
            } else if !right && rightDown {
                rightDown = false
                timer?.cancel(); timer = nil
                if active { finish() }
            }
        } else if timer != nil || active {
            interrupt()            // alt modificator cât ții ⌥ dreapta: e o scurtătură, nu dictare
        }
    }

    // o tastă / un click în timpul ținerii: ⌥+literă, ⌥+săgeți, option-click rămân ce erau
    func interrupt() {
        timer?.cancel(); timer = nil
        if active { cancel() }
    }

    func begin() {
        timer = nil
        guard rightDown, !inUse else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { return }
        active = true; started = false
        app.speaker.stop()                   // dictarea nu trebuie să audă vocea care citește
        app.paintIcon()
        hud.show("Listening… release ⌥ to type", mode: .recording)
        app.voice.start { [weak self] r in
            guard let self = self else { return }
            if let err = r["error"] as? String {
                self.active = false; self.app.paintIcon(); self.hud.flash(err); return
            }
            guard self.active else { self.app.voice.cancel(); return }    // anulat cât pornea microfonul
            self.started = true
            if !self.rightDown { self.finish() }                           // eliberat înainte să pornească
        }
    }

    func cancel() {
        let wasStarted = started
        active = false; started = false
        if wasStarted { app.voice.cancel() }
        app.paintIcon(); hud.hide()
    }

    func finish() {
        guard active, started else { return }   // microfonul încă pornește: finish vine din callback-ul lui start
        active = false; started = false; busy = true
        hud.show("Transcribing…", mode: .working)
        app.voice.stop { [weak self] r in
            guard let self = self else { return }
            if let err = r["error"] as? String { self.end(); self.hud.flash(err); return }
            let text = (r["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { self.end(); self.hud.hide(); return }
            self.polish(text, language: r["language"] as? String ?? "") { self.type($0) }
        }
    }
    func end() { busy = false; app.paintIcon() }

    // textul ajunge în aplicația din față, la cursor (cu spațiu în față dacă e lipit de un cuvânt)
    func type(_ text: String, done: ((String) -> Void)? = nil) {
        guard let target = NSWorkspace.shared.frontmostApplication, target.processIdentifier != getpid() else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            end(); hud.flash("Copied — press ⌘V to paste"); done?(text); return
        }
        var t = text
        if let b = AppDelegate.charBeforeCursor(pid: target.processIdentifier), let c = b.last, !c.isWhitespace,
           !"([{\"'„“«/".contains(c), let f = t.first, !",.;:!?)]}".contains(f) { t = " " + t }
        app.pasteText(t, into: target, activate: false) { [weak self] res in
            guard let self = self else { return }
            self.end()
            if res == "noaccess" { self.hud.flash("Copied — press ⌘V (allow Chat Rapid in Accessibility)") } else { self.hud.hide() }
            done?(t)
        }
    }

    // opțional: modelul deja încărcat curăță textul (punctuație, „ăă”); niciun model în memorie → textul brut.
    // Rezultatul e acceptat doar dacă păstrează cuvintele dictate (altfel modelul a tradus sau a răspuns).
    static func cleanPrompt(_ lang: String) -> String {
        "You clean up dictated text. The text is in \(lang). Keep it in \(lang): never translate it. " +
        "Fix punctuation, capitalization and obvious transcription mistakes, and remove filler words (um, uh, ăă, îî) and false starts. " +
        "Keep the same wording and meaning. Do not answer it, comment on it or add anything. Output only the cleaned text."
    }
    static func words(_ t: String) -> Set<String> {
        let f = t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return Set(f.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 })
    }
    static func keepsWords(_ raw: String, _ clean: String) -> Bool {
        let c = words(clean), r = words(raw)
        if c.isEmpty || r.isEmpty { return c.isEmpty == r.isEmpty }
        return Double(c.intersection(r).count) / Double(c.count) >= 0.6
    }
    func polish(_ text: String, language: String = "", done: @escaping (String) -> Void) {
        guard cleanup, text.count > 3 else { done(text); return }
        let lang = language.isEmpty ? "the same language as the input"
            : Locale(identifier: "en").localizedString(forLanguageCode: language) ?? "the same language as the input"
        hud.show("Cleaning up…", mode: .working)
        var mreq = URLRequest(url: URL(string: "http://127.0.0.1:8080/models")!)
        mreq.timeoutInterval = 1.5
        net.dataTask(with: mreq) { d, _, _ in
            let list = (d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["data"] as? [[String: Any]] ?? []
            guard let model = list.first(where: { (($0["status"] as? [String: Any])?["value"] as? String) == "loaded" })?["id"] as? String else {
                DispatchQueue.main.async { done(text) }; return
            }
            var req = URLRequest(url: URL(string: "http://127.0.0.1:8080/v1/chat/completions")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["model": model, "temperature": 0, "max_tokens": min(1500, text.count / 2 + 64),
                                       "chat_template_kwargs": ["enable_thinking": false],
                                       "messages": [["role": "system", "content": Self.cleanPrompt(lang)], ["role": "user", "content": text]]]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            net.dataTask(with: req) { d, _, _ in
                var out = text
                if let d = d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let c = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String {
                    var t = c.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.count > 1, let f = t.first, let l = t.last, "\"“„«".contains(f), "\"”»".contains(l) { t = String(t.dropFirst().dropLast()) }
                    if !t.isEmpty && t.count < text.count * 2 + 40 && Self.keepsWords(text, t) { out = t }
                }
                DispatchQueue.main.async { done(out) }
            }.resume()
        }.resume()
    }
}

// pastila de jos de pe ecran: „● Listening…” / „Transcribing…” (nu ia focusul, nu primește click-uri)
final class DictationHUD {
    enum Mode { case recording, working, message }
    var panel: NSPanel?
    let label = NSTextField(labelWithString: "")
    let dot = NSView()
    let spin = NSProgressIndicator()
    var hideWork: DispatchWorkItem?

    func build() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 36),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.appearance = NSAppearance(named: .darkAqua)
        let v = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 260, height: 36))
        v.material = .hudWindow
        v.state = .active
        v.blendingMode = .behindWindow
        v.wantsLayer = true
        v.layer?.cornerRadius = 18
        v.layer?.masksToBounds = true
        v.autoresizingMask = [.width, .height]
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 4.5
        spin.style = .spinning
        spin.controlSize = .small
        spin.isDisplayedWhenStopped = false
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        [dot, spin, label].forEach { v.addSubview($0) }
        p.contentView = v
        return p
    }

    func show(_ text: String, mode: Mode) {
        hideWork?.cancel(); hideWork = nil
        let p = panel ?? build()
        panel = p
        label.stringValue = text
        label.sizeToFit()
        let h: CGFloat = 36, lead: CGFloat = mode == .message ? 16 : 36
        let lw = min(ceil(label.frame.width), 640), w = lead + lw + 16
        dot.isHidden = mode != .recording
        dot.frame = NSRect(x: 16, y: (h - 9) / 2, width: 9, height: 9)
        dot.layer?.removeAllAnimations()
        if mode == .recording {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.7; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
        spin.frame = NSRect(x: 13, y: (h - 16) / 2, width: 16, height: 16)
        if mode == .working { spin.startAnimation(nil) } else { spin.stopAnimation(nil) }
        label.frame = NSRect(x: lead, y: (h - label.frame.height) / 2, width: lw, height: label.frame.height)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let f = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        p.setFrame(NSRect(x: f.midX - w / 2, y: f.minY + 64, width: w, height: h), display: true)
        p.orderFrontRegardless()
    }

    func flash(_ text: String) {
        show(text, mode: .message)
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    func hide() {
        hideWork?.cancel(); hideWork = nil
        spin.stopAnimation(nil)
        dot.layer?.removeAllAnimations()
        panel?.orderOut(nil)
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
// Gemini (Google): singura adresă din afara Mac-ului la care pleacă un chat, și doar când ai ales Gemini în fereastră
enum Gemini {
    enum Profile: String {
        case primary, secondary
    }

    static let endpoint = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
    static func file(_ dir: URL) -> URL { dir.appendingPathComponent("gemini.key") }
    static func secondaryFile(_ dir: URL) -> URL { dir.appendingPathComponent("gemini-secondary.key") }
    static func profile(for model: String) -> Profile? {
        if LITE { return ["gemini-4-hydrogen", "gemini-3.8-flash", "gemma-4-31b"].contains(model) ? .primary : nil }   // o singură cheie, doar modele gratuite
        switch model {
        case "gemini-4-neon", "gemini-4-hydrogen", "neon", "hydrogen": return .primary
        case "hydrogen-free", "gemini-3.8-flash", "gemma-4-31b": return .secondary
        default: return nil
        }
    }
    // numele din aplicație → id-ul din API-ul Google („Hydrogen Free” e același model, cu cealaltă cheie)
    static func apiModel(_ model: String) -> String {
        switch model {
        case "neon": return "gemini-4-neon"
        case "hydrogen", "hydrogen-free": return "gemini-4-hydrogen"
        case "gemma-4-31b": return "gemma-4-31b-it"
        default: return model
        }
    }
    static func wire(_ request: [String: Any], model: String) -> String? {
        var r = request
        r["model"] = apiModel(model)
        return (try? JSONSerialization.data(withJSONObject: r)).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func key(in dir: URL) -> String? {
        let k = (try? String(contentsOf: file(dir), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return k.isEmpty ? nil : k
    }
    static func key(in dir: URL, profile: Profile) -> String? {
        switch profile {
        case .primary: return key(in: dir)
        case .secondary:
            let k = (try? String(contentsOf: secondaryFile(dir), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return k.isEmpty ? nil : k
        }
    }
    static func setKey(_ k: String, in dir: URL) -> Bool {
        let f = file(dir)
        try? FileManager.default.removeItem(at: f)
        if k.isEmpty { return !FileManager.default.fileExists(atPath: f.path) }
        return FileManager.default.createFile(atPath: f.path, contents: Data(k.utf8), attributes: [.posixPermissions: 0o600])
    }
    static func setKey(_ k: String, in dir: URL, profile: Profile) -> Bool {
        guard profile == .secondary else { return setKey(k, in: dir) }
        let f = secondaryFile(dir), manager = FileManager.default
        do {
            if manager.fileExists(atPath: f.path) { try manager.removeItem(at: f) }
            if k.isEmpty { return !manager.fileExists(atPath: f.path) }
            return manager.createFile(atPath: f.path, contents: Data(k.utf8), attributes: [.posixPermissions: 0o600])
        } catch { return false }
    }
}

final class Streamer: NSObject, URLSessionDataDelegate {
    weak var web: WKWebView?
    var session: URLSession!
    var tasks: [Int: String] = [:]          // taskIdentifier → id din JS
    var byId: [String: URLSessionDataTask] = [:]

    init(web: WKWebView) {
        super.init()
        self.web = web
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 600
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }

    func start(id: String, url: String, body: String, key: String? = nil) {
        // pagina poate cere doar serverele locale sau „gemini”; nicio altă adresă
        guard let u = URL(string: url == "gemini" ? Gemini.endpoint : url),
              url == "gemini" ? key != nil : u.host == "127.0.0.1" else {
            js("streamEnd", id, url == "gemini" ? "Google credential unavailable" : "URL invalid")
            return
        }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let k = key { req.setValue("Bearer " + k, forHTTPHeaderField: "Authorization") }
        req.httpBody = body.data(using: .utf8)
        let t = session.dataTask(with: req)
        tasks[t.taskIdentifier] = id
        byId[id] = t
        t.resume()
    }

    func cancel(id: String) {
        byId[id]?.cancel()
    }

    func fail(id: String, message: String) {
        js("streamEnd", id, message)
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

// moduri de test, pornite cu `open -g -n -a "Chat Rapid" --args …` (așa au permisiunile aplicației);
// scriu doar un rezumat (fără conținut) în fișierul dat, apoi ies
let argv = CommandLine.arguments
func writeTestResult(_ info: [String: Any], _ path: String) {
    if let d = try? JSONSerialization.data(withJSONObject: info) { try? d.write(to: URL(fileURLWithPath: path)) }
}
if let i = argv.firstIndex(of: "--test-page-ax"), i + 2 < argv.count, let pid = Int32(argv[i + 1]) {
    let path = argv[i + 2]
    AppDelegate.pageTextAX(pid: pid) { r in
        let t = r["text"] as? String ?? ""
        writeTestResult(["chars": t.count, "lines": t.components(separatedBy: "\n").count, "cut": r["cut"] ?? false,
                         "error": r["error"] ?? "", "why": r["why"] ?? "", "trusted": AXIsProcessTrusted()], path)
        exit(0)
    }
    dispatchMain()
}

// textul unei ferestre (Accessibility, apoi OCR): doar metrici. „self” = o fereastră de test proprie, cu text cunoscut,
// o listă cu un rând selectat și un câmp de parolă (verifică ordinea panourilor, selecția și că parola nu se citește)
final class TestRows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let rows = ["Mama: Ok pa", "Ion Popescu: Factura atașată", "Facturi: Plata a fost primită"]
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: rows[row])
    }
}
if let i = argv.firstIndex(of: "--test-window"), i + 2 < argv.count {
    let target = argv[i + 1], path = argv[i + 2]
    let forceOCR = argv.contains("--ocr")
    let expect = argv.firstIndex(of: "--expect").flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    var pid = Int32(target) ?? 0
    let rowsSrc = TestRows()
    var testWin: NSWindow?
    if target == "self" {
        pid = getpid()
        let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 820, height: 440), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Chat Rapid – test"
        w.isReleasedWhenClosed = false
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 230, height: 300))
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c")); col.width = 220; table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = rowsSrc; table.delegate = rowsSrc
        let sv = NSScrollView(frame: NSRect(x: 12, y: 100, width: 230, height: 300)); sv.documentView = table
        let body = NSTextField(wrappingLabelWithString: "Întâlnirea de mâine e la ora 10, în sala mică. Vă rog să confirmați până vineri. " +
            "Agenda: bugetul pe trimestrul trei, angajările noi și mutarea biroului în clădirea de pe strada Memorandumului.\n\n" +
            "Please confirm the budget by Friday and send the final report.")
        body.frame = NSRect(x: 300, y: 170, width: 490, height: 230)
        let pw = NSSecureTextField(frame: NSRect(x: 300, y: 110, width: 240, height: 24)); pw.stringValue = "parola-secreta-123"
        w.contentView?.addSubview(sv); w.contentView?.addSubview(body); w.contentView?.addSubview(pw)
        table.reloadData(); table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
        testWin = w
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (target == "self" ? 1.2 : 0)) {
        let t0 = Date()
        let axOnly: (Int32, Bool, @escaping ([String: Any]) -> Void) -> Void = { p, _, done in
            let r = AppDelegate.windowTextAXSync(pid: p); done(["text": r["text"] ?? "", "how": "ax-only", "why": r["why"] ?? ""])
        }
        (argv.contains("--ax") ? axOnly : { AppDelegate.windowText(pid: $0, forceOCR: $1, done: $2) })(pid, forceOCR) { r in
            let t = r["text"] as? String ?? ""
            var info: [String: Any] = ["chars": t.count, "lines": t.components(separatedBy: "\n").count, "how": r["how"] ?? "",
                                       "why": r["why"] ?? "", "cut": r["cut"] ?? false, "ms": Int(Date().timeIntervalSince(t0) * 1000),
                                       "trusted": AXIsProcessTrusted(), "screen": CGPreflightScreenCaptureAccess()]
            if let e = expect { info["found"] = t.localizedCaseInsensitiveContains(e) }
            if target == "self" {          // conținut sintetic, deci poate fi scris în rezultat
                info["text"] = t
                info["foundRO"] = t.contains("Întâlnirea de mâine e la ora 10")
                info["foundEN"] = t.contains("Please confirm the budget by Friday")
                info["secretLeaked"] = t.contains("parola-secreta")
                info["selectedOnly"] = t.contains("Ion Popescu") && !t.contains("Mama: Ok pa")
                let side = ["Mama", "Ion Popescu", "Facturi"].compactMap { t.range(of: $0)?.lowerBound }.max()
                let main = t.range(of: "ntâlnirea")?.lowerBound ?? t.range(of: "Please")?.lowerBound
                info["paneOrder"] = side != nil && main != nil && side! < main!
                testWin?.orderOut(nil)
            }
            writeTestResult(info, path); exit(0)
        }
    }
    a.run()
}

// dictarea, cap-coadă: transcrie un WAV, îl lipește în aplicația din față, apoi raportează ce a ajuns în câmpul activ
// mementourile: programează unul de test peste o zi (nu apare nimic pe ecran), verifică că e în așteptare, apoi îl șterge
if let i = argv.firstIndex(of: "--test-remind"), i + 1 < argv.count {
    let path = argv[i + 1]
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    let c = UNUserNotificationCenter.current()
    c.getNotificationSettings { st in
        let auth = ["notDetermined", "denied", "authorized", "provisional", "ephemeral"][min(Int(st.authorizationStatus.rawValue), 4)]
        guard st.authorizationStatus == .authorized || st.authorizationStatus == .provisional,
              let r = AppDelegate.reminderRequest(["id": "selftest", "at": (Date().timeIntervalSince1970 + 86400) * 1000,
                                                   "title": "⏰ Chat Rapid test", "body": "test"]) else {
            writeTestResult(["auth": auth, "scheduled": false], path); exit(0)
        }
        c.add(r) { err in
            c.getPendingNotificationRequests { p in
                let t = p.first { $0.identifier == "qc-rem-selftest" }?.trigger as? UNCalendarNotificationTrigger
                let inH = (t?.nextTriggerDate()?.timeIntervalSinceNow ?? 0) / 3600
                c.removePendingNotificationRequests(withIdentifiers: ["qc-rem-selftest"])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    c.getPendingNotificationRequests { p2 in
                        writeTestResult(["auth": auth, "scheduled": t != nil, "error": err.map { "\($0)" } ?? "",
                                         "firesInHours": (inH * 10).rounded() / 10, "removed": !p2.contains { $0.identifier == "qc-rem-selftest" },
                                         "pendingOthers": p2.filter { $0.identifier.hasPrefix("qc-rem-") }.count], path)
                        exit(0)
                    }
                }
            }
        }
    }
    a.run()
}

// ședința: <eu.wav|-> <ceilalți.wav|-> <out.json> [--echo]: fișiere WAV 16 kHz trecute prin tăiere, filtrul de ecou și Whisper
if let i = argv.firstIndex(of: "--test-meeting"), i + 3 < argv.count {
    let path = argv[i + 3]
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    let m = Meeting(voice: Voice(root: AppDelegate().root))
    var segs: [[String: Any]] = []
    let t0 = Date()
    m.onSeg = { segs.append($0) }
    m.onDone = { secs in
        writeTestResult(["segs": segs.sorted { ($0["t"] as? Double ?? 0) < ($1["t"] as? Double ?? 0) }, "secs": (secs * 10).rounded() / 10,
                         "ms": Int(Date().timeIntervalSince(t0) * 1000)], path)
        exit(0)
    }
    m.simulate(me: argv[i + 1] == "-" ? [] : Meeting.readWav(argv[i + 1]), them: argv[i + 2] == "-" ? [] : Meeting.readWav(argv[i + 2]),
               echo: argv.contains("--echo"))
    a.run()
}
// captura reală, 4 s, fără să se redea nimic: pornesc sursele? vin eșantioane? (doar contoare, nimic transcris)
if let i = argv.firstIndex(of: "--test-meeting-live"), i + 1 < argv.count {
    let path = argv[i + 1]
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    let mic = AVCaptureDevice.authorizationStatus(for: .audio)
    let micState = ["notDetermined", "restricted", "denied", "authorized"][min(Int(mic.rawValue), 3)]
    let out = Meeting.output()
    guard mic == .authorized else { writeTestResult(["mic": micState, "started": false, "output": out.kind, "headphones": out.headphones, "note": "not asking for the microphone in a test"], path); exit(0) }
    let m = Meeting(voice: Voice(root: AppDelegate().root))
    var levels: [[Bool]] = [], segs = 0
    m.onLevel = { levels.append([$0, $1]) }
    m.onSeg = { _ in segs += 1 }
    // martor: același microfon prin AVAudioRecorder (ca dictarea); doar durata și nivelul, fișierul se șterge
    let ru = URL(fileURLWithPath: NSTemporaryDirectory() + "chatrapid-mictest.caf")
    let rec = try? AVAudioRecorder(url: ru, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1])
    rec?.isMeteringEnabled = true
    var peak: Float = -160
    m.start { r in
        if let e = r["error"] { writeTestResult(["mic": micState, "started": false, "error": "\(e)"], path); exit(0) }
        let recOK = rec?.record() ?? false
        let meter = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in rec?.updateMeters(); peak = max(peak, rec?.peakPower(forChannel: 0) ?? -160) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            meter.invalidate()
            let recSecs = rec?.currentTime ?? 0
            rec?.stop(); try? FileManager.default.removeItem(at: ru)
            let info = m.debugCounts, tap = m.debugTap
            m.onDone = { _ in
                writeTestResult(["mic": micState, "started": true, "sources": r["sources"] ?? [], "warn": r["warn"] ?? "", "output": out.kind, "echoGuard": !out.headphones,
                                 "micSamples": info.0, "sysSamples": info.1, "tapCalls": tap.0, "rawFrames": tap.1,
                                 "inputFormat": m.micFormat, "recorderStarted": recOK, "recorderSecs": (recSecs * 10).rounded() / 10, "recorderPeakDb": Int(peak), "levelTicks": levels.count, "segments": segs,
                                 "screenLocked": (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false], path)
                exit(0)
            }
            m.stop()
        }
    }
    a.run()
}

// o singură cerere scurtă, adevărată, la Google, cu cheia profilului; scrie doar codul, modelul și eroarea (consumă din cotă!)
if let i = argv.firstIndex(of: "--test-cloud"), i + 2 < argv.count {
    let model = argv[i + 1], path = argv[i + 2]
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(APP_NAME)
    guard let profile = Gemini.profile(for: model), let key = Gemini.key(in: dir, profile: profile),
          let body = Gemini.wire(["model": model, "stream": true, "stream_options": ["include_usage": true], "reasoning_effort": "low",
                                  "messages": [["role": "system", "content": "Answer briefly."], ["role": "user", "content": "Reply with OK."]]], model: model) else {
        writeTestResult(["error": "no key or unknown model"], path); exit(1)
    }
    var req = URLRequest(url: URL(string: Gemini.endpoint)!, timeoutInterval: 90)
    req.httpMethod = "POST"; req.httpBody = Data(body.utf8)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    net.dataTask(with: req) { d, r, e in
        let t = String(data: d ?? Data(), encoding: .utf8) ?? ""
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        writeTestResult(["model": Gemini.apiModel(model), "status": code, "done": t.contains("[DONE]"), "usage": t.contains("total_tokens"),
                         "error": code == 200 ? "" : (e?.localizedDescription ?? String(t.replacingOccurrences(of: key, with: "***").prefix(600)))], path)
        exit(0)
    }.resume()
    dispatchMain()
}

// citirea cu voce, fără sunet: sintetizează în memorie (AVSpeechSynthesizer.write) și numără mostrele, pe limbă
if let i = argv.firstIndex(of: "--test-speak"), i + 1 < argv.count {
    let path = argv[i + 1]
    let synth = AVSpeechSynthesizer()
    var res: [String: Any] = ["voices": ["ro": AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ro") }.map { "\($0.name) q\($0.quality.rawValue)" },
                                         "en": AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }.count]]
    let cases = [("ro", "Bună ziua. Acesta este un test de citire cu voce, cu diacritice: mâine, ședință, țară."),
                 ("en", "Hello. This is a short read-aloud test of the answer.")]
    // coada adevărată, română → engleză → română, tot fără sunet
    func queueTest() {
        let s = Speaker(); s.silent = URL(fileURLWithPath: path + ".aiff")
        s.speak(id: "t", text: "Uite cum poți să îi scrii.\nThank you for your help, I will call you tomorrow.\nApoi semnezi cu numele tău.", lang: "ro")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            res["siri"] = Speaker.siriVoice("en") ?? ""; res["queue"] = s.log
            s.speak(id: "u", text: "This one is stopped right away, before it ends.", lang: "en"); s.stop()
            let n = s.log.count
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                res["afterStop"] = s.log.count - n
                try? FileManager.default.removeItem(at: s.silent!)
                writeTestResult(res, path); exit(0)
            }
        }
    }
    func run(_ k: Int) {
        guard k < cases.count else { queueTest(); return }
        let (lang, text) = cases[k]
        let v = Speaker.voice(lang)
        let u = AVSpeechUtterance(string: text); u.voice = v
        var frames = 0, rate = 0.0, ended = false
        func finish() {
            guard !ended else { return }; ended = true
            res[lang] = ["voice": v?.name ?? "", "voiceLang": v?.language ?? "", "quality": v?.quality.rawValue ?? 0,
                         "frames": frames, "seconds": rate > 0 ? (Double(frames) / rate * 10).rounded() / 10 : 0]
            run(k + 1)
        }
        synth.write(u) { buf in
            guard let pcm = buf as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { DispatchQueue.main.async { finish() } }
            else { frames += Int(pcm.frameLength); rate = pcm.format.sampleRate }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish() }
    }
    run(0)
    RunLoop.main.run()          // nu dispatchMain: NSSpeechSynthesizer anunță sfârșitul prin run loop, ca în aplicație
}

// Fereastra mare, pe ecran (câteva secunde, doar ferestre Chat Rapid): ⌘E, Dock, redimensionare ținută minte,
// nu se ascunde la pierderea focusului / esc, ⌘W + ⌥Space o readuce la fel, înapoi la fereastra mică.
// Pozițiile tale salvate (UserDefaults) sunt puse la loc la final. Rulează cu CHATRAPID_SUPPORT izolat.
// Test: captura ferestrei Chat Rapid peste un fundal sintetic (doar ferestrele aplicației; nimic altceva de pe ecran).
// Fără permisiunea Screen Recording nu face nimic (nu cere permisiuni).
func testSnapshot(_ panel: NSWindow, _ path: String, _ done: @escaping (Bool) -> Void) {
    guard CGPreflightScreenCaptureAccess() else { done(false); return }
    let f = panel.frame
    let back = NSWindow(contentRect: f.insetBy(dx: -60, dy: -60), styleMask: [.borderless], backing: .buffered, defer: false)
    back.level = panel.level
    let v = NSView(); v.wantsLayer = true
    let g = CAGradientLayer()
    g.colors = [NSColor.white.cgColor, NSColor.systemOrange.cgColor, NSColor.systemBlue.cgColor, NSColor.white.cgColor]
    g.startPoint = CGPoint(x: 0, y: 0); g.endPoint = CGPoint(x: 1, y: 1)
    v.layer = g
    for k in 0..<14 {          // dungi și text, ca să se vadă cum estompează sticla
        let t = NSTextField(labelWithString: "Synthetic background · Aa Bb Cc 123")
        t.font = .boldSystemFont(ofSize: 28); t.textColor = k % 2 == 0 ? .black : .white
        t.frame = NSRect(x: 20, y: CGFloat(k) * 70, width: 900, height: 40)
        v.addSubview(t)
    }
    back.contentView = v
    back.order(.below, relativeTo: panel.windowNumber)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { c, _ in
            let ids = [CGWindowID(panel.windowNumber), CGWindowID(back.windowNumber)]
            guard let c = c, let d = c.displays.first(where: { $0.frame.intersects(CGRect(x: f.minX, y: (NSScreen.screens[0].frame.height - f.maxY), width: f.width, height: f.height)) }) ?? c.displays.first else {
                DispatchQueue.main.async { back.orderOut(nil); done(false) }; return }
            let wins = c.windows.filter { ids.contains($0.windowID) }
            let filter = SCContentFilter(display: d, including: wins)
            let cfg = SCStreamConfiguration()
            let top = NSScreen.screens[0].frame.height - f.maxY
            cfg.sourceRect = CGRect(x: f.minX - d.frame.minX, y: top - d.frame.minY, width: f.width, height: f.height)
            let sc = CGFloat(filter.pointPixelScale)
            cfg.width = Int(f.width * sc); cfg.height = Int(f.height * sc); cfg.showsCursor = false
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { img, _ in
                var ok = false
                if let img = img, let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dst, img, nil); ok = CGImageDestinationFinalize(dst)
                }
                DispatchQueue.main.async { back.orderOut(nil); done(ok) }
            }
        }
    }
}

if let i = argv.firstIndex(of: "--test-full"), i + 1 < argv.count {
    let path = argv[i + 1]
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    let ud = UserDefaults.standard, keys = ["fullFrame", "panelWidth", "panelMaxH", "panelTopLeft"]
    let saved = Dictionary(uniqueKeysWithValues: keys.map { ($0, ud.object(forKey: $0)) })
    let d = AppDelegate()
    d.voice = Voice(root: d.root)
    d.buildPanel()
    var res: [String: Any] = [:], fails: [String] = []
    func check(_ name: String, _ ok: Bool, _ info: Any = "") { res[name] = ok ? "ok" : "FAIL \(info)"; if !ok { fails.append(name) } }
    func js(_ code: String, _ done: @escaping (Any?) -> Void) { d.web.evaluateJavaScript(code) { r, _ in done(r) } }
    func finish() {
        d.panel.orderOut(nil)
        for k in keys { if let v = saved[k] ?? nil { ud.set(v, forKey: k) } else { ud.removeObject(forKey: k) } }
        res["fails"] = fails
        writeTestResult(res, path); exit(fails.isEmpty ? 0 : 1)
    }
    var steps: [(Double, () -> Void)] = []
    func run(_ k: Int) { guard k < steps.count else { finish(); return }; DispatchQueue.main.asyncAfter(deadline: .now() + steps[k].0) { steps[k].1(); run(k + 1) } }
    var f1 = NSRect.zero
    steps = [
        // fără încărcat modele; caseta de scris needitabilă: ce tastezi tu cât rulează testul nu ajunge în ea (nici în capturi)
        (1.5, { js("window.onShow = () => {}; q.readOnly = true; q.addEventListener('focus', () => q.blur()); 1") { _ in }; d.showPanel() }),
        (0.6, { check("small: floating, accessory", d.panel.level == .floating && a.activationPolicy() == .accessory)
                let want = ProcessInfo.processInfo.environment["CHATRAPID_OPAQUE"] == "1" || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? "opaque" : "glass"
                check("backdrop: \(want)", d.backdropKind == want, d.backdropKind)
                js("document.documentElement.dataset.backdrop") { r in check("page knows the backdrop", (r as? String) == want, r ?? "nil") }
                // un răspuns sintetic, ca să se vadă tipografia peste sticlă
                js("""
                   (() => { const t = makeTurn({ ask: "Plan for 3 days in Lisbon, on a budget" });
                   t.querySelector('.ans').innerHTML = md("## Day 1: Baixa and Alfama\\n\\nLisbon suits a long weekend. Below is a **day by day plan**.\\n\\n1. Morning: Praça do Comércio\\n2. Lunch: a local tasca\\n\\n> Tip: buy the Viva Viagem card.\\n\\n| Item | Per day | Total |\\n|---|---|---|\\n| Hotel | 95 € | 285 € |\\n| Food | 40 € | 120 € |\\n\\n```python\\ntotal = 285 + 120\\n```", []);
                   out.classList.add('has'); out.hidden = false; fit && fit(); return 1; })()
                   """) { _ in }
                testSnapshot(d.panel, path + "-small.png") { ok in res["shot small"] = ok ? path + "-small.png" : "skipped (no Screen Recording permission)" } }),
        (2.2, { d.setFull(true) }),
        (0.8, { let f = d.panel.frame, vis = d.panel.screen?.visibleFrame ?? .zero
                check("full: normal window in Dock/⌘Tab", d.panel.level == .normal && a.activationPolicy() == .regular && d.panel.styleMask.contains(.resizable))
                check("full: big and on screen", f.width >= 640 && f.height >= 420 && vis.contains(f), "\(f) in \(vis)")
                js("isFull && document.body.classList.contains('full') && !document.getElementById('side').hidden") { r in check("full: page in full layout", (r as? Bool) == true) }
                let cb = d.panel.standardWindowButton(.closeButton)
                check("full: red/yellow/green buttons visible", cb != nil && cb!.isHidden == false && cb!.window === d.panel
                      && d.panel.standardWindowButton(.miniaturizeButton)?.isHidden == false && d.panel.standardWindowButton(.zoomButton)?.isHidden == false)
                let cv = d.panel.contentView!, top = NSPoint(x: cv.bounds.midX, y: cv.bounds.height - 10)
                check("full: top bar drags the window", cv.hitTest(top) === d.strip && d.strip.frame.height == 36, "\(d.strip.frame)")
                if let fv = cv.superview, let rep = fv.bitmapImageRepForCachingDisplay(in: fv.bounds) {
                    fv.cacheDisplay(in: fv.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".png"))
                }
                f1 = NSRect(x: f.minX + 30, y: f.minY + 20, width: f.width - 120, height: f.height - 60)
                d.panel.setFrame(f1, display: true); d.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
                testSnapshot(d.panel, path + "-full.png") { ok in res["shot full"] = ok ? path + "-full.png" : "skipped" } }),
        (2.2, { }),
        (0.4, { check("full: resize remembered", d.fullFrame == f1, "\(String(describing: d.fullFrame)) vs \(f1)")
                d.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
                js("document.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', code: 'Escape', bubbles: true})); 1") { _ in } }),
        (1.0, { check("full: stays open on focus loss and esc", d.panel.isVisible)
                d.setFull(false) }),
        (0.8, { check("back to small: no title bar buttons", !d.panel.styleMask.contains(.titled) && d.strip.frame.height == 14)
                check("back to small: floating, out of the Dock, small width", d.panel.level == .floating && a.activationPolicy() == .accessory && abs(d.panel.frame.width - d.width) < 1, "\(d.panel.frame)")
                js("!isFull && !document.body.classList.contains('full')") { r in check("back to small: page layout", (r as? Bool) == true) }
                d.setFull(true) }),
        (0.8, { check("full again: same size and place", d.panel.frame == f1, "\(d.panel.frame) vs \(f1)")
                d.panel.standardWindowButton(.closeButton)?.performClick(nil) }),
        (0.6, { check("red button hides (like ⌘W)", !d.panel.isVisible); d.showPanel() }),
        (0.8, { check("⌥Space brings the big window back as it was", d.panel.isVisible && d.full && d.panel.frame == f1, "\(d.panel.frame)")
                d.setFull(false) }),
        (0.6, { }),
    ]
    run(0)
    a.run()
}

if let i = argv.firstIndex(of: "--test-dictate"), i + 2 < argv.count {
    let path = argv[i + 2]
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    let d = AppDelegate()
    d.voice = Voice(root: d.root)
    let dict = Dictation(app: d)
    d.dictation = dict
    guard let audio = try? Data(contentsOf: URL(fileURLWithPath: argv[i + 1])) else { writeTestResult(["error": "no wav"], path); exit(1) }
    d.voice.transcribe(audio) { r in
        if let e = r["error"] { writeTestResult(["error": "\(e)"], path); exit(1) }
        let text = (r["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = r["language"] as? String ?? ""
        dict.polish(text, language: lang) { final in
            if argv.contains("--no-paste") {
                writeTestResult(["text": text, "clean": final, "language": lang], path); exit(0)
            }
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
                writeTestResult(["error": "TextEdit is not in front; nothing pasted", "text": text, "clean": final], path); exit(1)
            }
            dict.type(final) { typed in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    var field = ""
                    if let f = NSWorkspace.shared.frontmostApplication {
                        let ax = AXUIElementCreateApplication(f.processIdentifier)
                        var fe: CFTypeRef?
                        if AXUIElementCopyAttributeValue(ax, kAXFocusedUIElementAttribute as CFString, &fe) == .success, let e = fe {
                            var v: CFTypeRef?
                            if AXUIElementCopyAttributeValue(e as! AXUIElement, kAXValueAttribute as CFString, &v) == .success { field = v as? String ?? "" }
                        }
                    }
                    writeTestResult(["text": text, "typed": typed, "field": String(field.suffix(300)), "language": r["language"] ?? "",
                                     "front": NSWorkspace.shared.frontmostApplication?.localizedName ?? "", "trusted": AXIsProcessTrusted()], path)
                    exit(0)
                }
            }
        }
    }
    a.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
