// Chat Rapid: fereastră tip Spotlight pentru modelul local, deschisă cu ⌥Space.
// Compilat de install-quick.sh. Interfața e în index.html (WKWebView).
import Cocoa
import WebKit
import Carbon.HIToolbox

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate,
    WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {

    var panel: Panel!
    var web: WKWebView!
    var statusItem: NSStatusItem!
    var hotKeyRef: EventHotKeyRef?
    var pinned = false
    var streamer: Streamer!
    var hotKeyOK = true
    var askItem = NSMenuItem()

    func menuWillOpen(_ menu: NSMenu) {
        memLine.title = String(format: "   Memorie rezervată (model + sistem): %.1f GB", wiredGB())
        paintMenu(); refreshModels()
    }
    let width: CGFloat = 760
    let root = Bundle.main.object(forInfoDictionaryKey: "LLMRoot") as? String ?? ""

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        buildPanel()
        buildStatusItem()
        registerHotKey()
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
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let blur = NSVisualEffectView()
        blur.material = .popover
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
        _ = add("Deschide chatul complet", #selector(openFullChat))
        m.addItem(.separator())
        item9 = add("Pornește modelul rapid (9B)", #selector(load9))
        item27 = add("Pornește modelul deștept (27B)", #selector(load27))
        itemUnload = add("Oprește modelul (eliberează memoria)", #selector(unloadAll))
        m.addItem(.separator())
        itemServer = add("Oprește tot (server + interfață)", #selector(toggleServer))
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
            symbol = "sparkles"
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
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            let me = Unmanaged<AppDelegate>.fromOpaque(userData!).takeUnretainedValue()
            DispatchQueue.main.async { me.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x51434854), id: 1)  // 'QCHT'
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            hotKeyOK = false
            askItem.title = "Întreabă rapid  (⌥Space e folosit de altă aplicație)"
            NSLog("Chat Rapid: nu pot înregistra ⌥Space (\(status))")
        }
    }

    // MARK: fereastra

    func toggle() {
        if panel.isVisible && panel.isKeyWindow { hidePanel() } else { showPanel() }
    }

    @objc func showPanel() {
        if !panel.isVisible {
            let screen = NSScreen.screens.first { NSPointInRect(NSEvent.mouseLocation, $0.frame) }
                ?? NSScreen.main!
            let vf = screen.visibleFrame
            let h = panel.frame.height
            let top = vf.maxY - vf.height * 0.18
            panel.setFrame(NSRect(x: vf.midX - width / 2, y: top - h, width: width, height: h), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(web)
        web.evaluateJavaScript("window.onShow && onShow()")
    }

    @objc func hidePanel() {
        panel.orderOut(nil)
        NSApp.hide(nil)  // întoarce focusul la aplicația de dinainte
    }

    @objc func openFullChat() {
        NSWorkspace.shared.open(URL(string: "http://localhost:3000")!)
    }

    func windowDidResignKey(_ notification: Notification) {
        if !pinned { panel.orderOut(nil) }
    }

    func resize(to h: CGFloat) {
        let screen = panel.screen ?? NSScreen.main!
        let maxH = screen.visibleFrame.height * 0.8
        let newH = min(max(h, 60), maxH)
        var f = panel.frame
        let top = f.maxY
        f.size.height = newH
        f.origin.y = top - newH
        panel.setFrame(f, display: true, animate: false)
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
            search(body["q"] as? String ?? "") { replyHandler($0, nil) }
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
        case "startBackend":
            startBackend(); replyHandler(true, nil)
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
