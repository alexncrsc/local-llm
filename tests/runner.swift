// ---- harness de test (offscreen): adăugat după QuickChat.swift (până la // END STREAM) de tests/build.sh ----
// Comenzile native riscante (clipboard, lipire în aplicații, microfon, Calendar, deschideri de aplicații, pornirea
// serverului) primesc răspunsuri false și sunt doar înregistrate; testele le citesc cu native("__calls").
enum HarnessFake {
    static var calls: [[String: Any]] = []
    static var table: [String: Any] = [:]               // setat din teste: native("__fake", {cmd, value})
    static var hooks: [String: ([String: Any]) -> Any] = [:]   // comenzi de test cu acces la fereastră (__shot, __size)
    static let offline = ProcessInfo.processInfo.environment["HARNESS_OFFLINE"] == "1"
    static let always: [String: Any] = [
        "open": true, "copy": true, "insert": ["ok": true], "meetStart": ["ok": true], "meetStop": true, "startBackend": true,
        "clipboard": ["text": ""], "screenshot": NSNull(), "pickFiles": [Any](), "pageAX": ["text": ""],
        "windowText": ["text": "", "why": "harness"], "agendaOpen": true, "micStart": ["ok": true], "micStop": ["text": ""],
        "micCancel": true, "remindSync": true, "notify": false, "speak": true, "speakStop": true, "speakMode": 1, "hide": true,
        "todoLists": ["lists": [["id": "L1", "title": "Reminders"], ["id": "L2", "title": "Work"]], "default": "L1"],
        "agendaUndo": ["ok": true],
    ]
    // nil = comanda reală (istoric izolat, căutare, stream spre portul de test)
    static func reply(_ cmd: String, _ body: [String: Any]) -> Any? {
        calls.append(body)
        if cmd == "__fake" { table[body["name"] as? String ?? ""] = body["value"] ?? NSNull(); return true }
        if cmd == "__calls" { let c = Array(calls.dropLast()); if body["clear"] as? Bool == true { calls = [] }; return c }
        if let h = hooks[cmd] { return h(body) }
        if let v = table[cmd] { return v }
        if cmd == "windowText", ProcessInfo.processInfo.environment["REAL_WINDOW"] == "1" { return nil }   // citire reală (doar metrici în teste)
        if cmd == "calAdd" { return ["ids": ["h-ev"], "where": "Harness", "echo": body] }
        if cmd == "todoAdd" { let n = (body["items"] as? [Any])?.count ?? 0; return ["ids": (0..<n).map { "h-\($0)" }, "where": body["list"] as? String == "L2" ? "Work" : "Reminders", "echo": body] }
        if offline, cmd == "search" || cmd == "fetchPage" || cmd == "histSemantic" { return cmd == "fetchPage" ? ["text": "", "why": "offline"] : [Any]() }
        return always[cmd]
    }
}

final class Harness {
    let d = AppDelegate()
    var steps: [[String: Any]] = []
    let outDir: String
    init(steps: String, out: String) {
        outDir = out
        let data = FileManager.default.contents(atPath: steps)!
        self.steps = try! JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    }
    func start() {
        d.voice = Voice(root: d.root)
        d.buildPanel()
        d.web.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        d.panel.setFrame(NSRect(x: -4000, y: 200, width: d.width, height: 140), display: true)
        d.panel.orderFrontRegardless()
        // captură din teste: native("__shot", {name}); mărime: native("__size", {w, h, full})
        HarnessFake.hooks["__shot"] = { [unowned self] b in
            let name = (b["name"] as? String ?? "shot").replacingOccurrences(of: "/", with: "-")
            self.d.web.takeSnapshot(with: WKSnapshotConfiguration()) { img, _ in
                if let img = img, let png = self.d.pngData(img) { try? png.write(to: URL(fileURLWithPath: self.outDir + "/" + name + ".png")) }
            }
            return true
        }
        // ⌘E / butonul ⤢: doar starea (fără mutat fereastra pe ecran și fără Dock)
        HarnessFake.hooks["full"] = { [unowned self] b in
            let on = b["on"] as? Bool ?? !self.d.full
            self.d.full = on; self.d.callJS("setFull", on); return on
        }
        // rulează cod din teste (ex. codul scris de model) prin WebKit, nu prin eval: pagina are CSP fără 'unsafe-eval'
        HarnessFake.hooks["__run"] = { [unowned self] b in
            let code = b["code"] as? String ?? ""
            self.d.web.evaluateJavaScript("window.__runOut = (() => { try { return String((function(){\n" + code + "\n})()); } catch (e) { return 'ERROR: ' + e; } })(); 1") { _, e in
                if let e = e { self.d.web.evaluateJavaScript("window.__runOut = " + (try! String(data: JSONSerialization.data(withJSONObject: ["ERROR: \(e)"]), encoding: .utf8)!) + "[0]") }
            }
            return true
        }
        // limba fiecărei bucăți citite cu voce (fără sunet) și micșorarea chaturilor vechi, pe istoricul izolat
        HarnessFake.hooks["__segments"] = { b in
            Speaker.segments(b["text"] as? String ?? "", base: b["lang"] as? String ?? "").map { ["lang": $0.lang, "text": $0.text] }
        }
        HarnessFake.hooks["__compact"] = { [unowned self] _ in
            let r = History.compact(in: self.d.support); return ["chats": r.chats, "saved": r.saved]
        }
        HarnessFake.hooks["__size"] = { [unowned self] b in
            if let f = b["full"] as? Bool { self.d.full = f; self.d.callJS("setFull", f) }
            let w = b["w"] as? Double ?? Double(self.d.panel.frame.width), h = b["h"] as? Double ?? Double(self.d.panel.frame.height)
            if b["w"] != nil, !self.d.full { self.d.width = CGFloat(w) }
            self.d.panel.setFrame(NSRect(x: -4000, y: 200, width: w, height: h), display: true)
            if !self.d.full { self.d.resize(to: self.d.lastWanted) }
            return true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.next(0) }
    }
    func next(_ i: Int) {
        guard i < steps.count else { exit(0) }
        let st = steps[i]
        let t0 = Date()
        func run() {
            // fereastra mare fără efecte pe ecran: doar starea (înălțimea nu mai urmează conținutul) + pagina
            if let f = st["full"] as? Bool { d.full = f; d.callJS("setFull", f) }
            if let js = st["js"] as? String {
                d.web.evaluateJavaScript(js) { r, e in
                    if let p = st["print"] as? Bool, p { print("[\(i)] →", r ?? "nil", e.map { "ERR \($0)" } ?? "") }
                }
            }
            if let w = st["size"] as? [Double], w.count == 2 { d.panel.setFrame(NSRect(x: -4000, y: 200, width: w[0], height: w[1]), display: true) }
            waitUntil()
        }
        func waitUntil() {
            guard let cond = st["until"] as? String else { after(); return }
            d.web.evaluateJavaScript("!!(\(cond))") { r, _ in
                if (r as? Bool) == true || Date().timeIntervalSince(t0) > (st["timeout"] as? Double ?? 120) {
                    if (r as? Bool) != true { print("[\(i)] TIMEOUT \(cond)") }
                    after()
                } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: waitUntil) }
            }
        }
        func after() {
            DispatchQueue.main.asyncAfter(deadline: .now() + (st["wait"] as? Double ?? 0.5)) {
                if let shot = st["shot"] as? String {
                    self.d.web.takeSnapshot(with: WKSnapshotConfiguration()) { img, _ in
                        if let img = img, let png = self.d.pngData(img) {
                            try? png.write(to: URL(fileURLWithPath: self.outDir + "/" + shot + ".png"))
                            print("[\(i)] shot \(shot) \(Int(img.size.width))x\(Int(img.size.height))")
                        }
                        self.next(i + 1)
                    }
                } else { self.next(i + 1) }
            }
        }
        run()
    }
}
setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let h = Harness(steps: CommandLine.arguments[1], out: CommandLine.arguments[2])
h.start()
app.run()
