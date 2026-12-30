#!/usr/bin/env bash
# Construiește harness-ul offscreen: QuickChat.swift (până la // END STREAM) + tests/runner.swift → tests/.build/harness
# și tests/.build/index.html cu API-ul pe portul $PORT (8091 = niciun server: teste fără model).
set -euo pipefail
cd "$(dirname "$0")"; R="$(cd .. && pwd)"; B="$PWD/.build"; PORT="${PORT:-8091}"
mkdir -p "$B/shots"
awk '/^\/\/ END STREAM/{exit} {print}' "$R/quick/QuickChat.swift" > "$B/h.swift"
cat runner.swift >> "$B/h.swift"
python3 -I - "$B/h.swift" "$PORT" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
def put(old, new):
    global s
    assert s.count(old) == 1, old
    s = s.replace(old, new)
# toate comenzile din pagină trec întâi prin HarnessFake
put('''            replyHandler(nil, "bad message"); return
        }
        switch cmd {''', '''            replyHandler(nil, "bad message"); return
        }
        if let r = HarnessFake.reply(cmd, body) {
            // ttFake("__delay_search_images", 800): răspuns fals întârziat, pentru cursele de timp
            if let ms = HarnessFake.table["__delay_" + cmd + ((body["cat"] as? String).map { "_" + $0 } ?? "")] as? Double, ms > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000) { replyHandler(r, nil) } }
            else { replyHandler(r, nil) }
            return
        }
        switch cmd {''')
# corpul fiecărei cereri spre model, dacă CAPTURE e setat (pentru testele de confidențialitate)
# Gemini fals: testele nu trimit nimic la Google, în niciun mod
put('"https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"', '"http://127.0.0.1:' + sys.argv[2] + '/gemini/chat/completions"')
put("    func start(id: String, url: String, body: String, key: String? = nil) {\n", '''    func start(id: String, url: String, body: String, key: String? = nil) {
        if let dir = ProcessInfo.processInfo.environment["CAPTURE"] {
            var n = 1; while FileManager.default.fileExists(atPath: "\\(dir)/req-\\(n).json") { n += 1 }
            try? body.write(toFile: "\\(dir)/req-\\(n).json", atomically: true, encoding: .utf8)
        }
''')
put("synth.speak(u)", "_ = u /* harness: fără sunet */")
put("?? n.startSpeaking(s.text)", "?? true")
open(p, "w").write(s)
PY
swiftc -O "$B/h.swift" -o "$B/harness" -framework Cocoa -framework WebKit -framework Carbon -framework PDFKit -framework AVFoundation \
  -framework UserNotifications -framework ScreenCaptureKit -framework Vision -framework EventKit 2> "$B/build.log" \
  || { grep -m5 error: "$B/build.log"; exit 1; }
sed "s#http://127.0.0.1:8080#http://127.0.0.1:$PORT#" "$R/quick/index.html" > "$B/index.html"
[[ "${CHATRAPID_LITE:-}" == 1 ]] && sed -i "" 's/<html lang="en">/<html lang="en" data-lite="1">/' "$B/index.html"
echo "harness ok (API :$PORT)"
