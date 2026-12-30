# Local LLM (Apple Silicon)

## Chat Rapid Lite: Gemini only, no local models

A small menu bar chat for any Apple Silicon Mac (also with 8 GB), macOS 14 or newer. No Docker, no model downloads: it uses your own **free** Google API key.

1. Paste this in Terminal (run it again any time to update):

   ```bash
   curl -fsSL https://raw.githubusercontent.com/alexncrsc/local-llm/main/install-lite.sh | bash
   ```

2. Get a free key at [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
3. Press **⌥Space** (Option+Space) and paste the key. That's it.

- Models: ⌘1 Hydrogen, ⌘2 Flash, ⌘3 Gemma. Each has its own free limit from Google. One question = one request, also with web search.
- ☕ button (⌘B): coffee mode, a coffee expert that answers only coffee questions.
- What you write and attach goes to Google, and on the free tier Google may use it to improve its products. Don't send anything sensitive on the free tier: Google's reviewers may read it. Web searches go to DuckDuckGo (or Bing), and pages the app reads for you, or links you paste, are opened directly from your Mac. The key and your chats stay on your Mac.
- macOS may ask for permissions, all optional: Accessibility (to use selected text and read a window you attach), Screen Recording (for screenshots), control of your browser (to see which page is open) and notifications (when an answer is ready).
- Uninstall: the same command, ending in `| bash -s -- --remove`.

It is built from the same code as the full app: `./make-lite.sh` (add `--publish` to release it).

---

# The full local version

Două lucruri în același proiect:

1. **Chat local necenzurat cu interfață web** — vezi [CHAT.md](CHAT.md). Pornire rapidă: `./install.sh && ./download-model.sh && ./start-chat.sh`.
2. **Agent de research local** cu căutare web și citări — descris mai jos.

---

# Local Deep Research (Apple Silicon / Metal)

This is a local research agent: the model runs through `llama.cpp`; Python gives it bounded `search_web` and `read_url` tools, and the final answer is saved as cited Markdown. It is designed for the **Qwen3.5-9B Abliterated Q6_K GGUF** you specified. The project does not download a model automatically because GGUF repositories and filenames vary; it validates the file before launching.

## Quick start

1. In Terminal:

   ```bash
   cd ~/Documents/local-llm
   chmod +x install.sh start-server.sh research.sh
   ./install.sh
   ```

2. Download the Q6_K GGUF:

   ```bash
   ./download-model.sh 9b
   ```

   This uses the public `mradermacher/Huihui-Qwen3.5-9B-abliterated-GGUF` Q6_K build and puts it at:

   ```text
   ~/Documents/local-llm/models/Qwen3.5-9B-abliterated-Q6_K.gguf
   ```

   Or leave it anywhere and provide its full path when launching:

   ```bash
   MODEL_PATH="/path/to/your-model.gguf" ./start-server.sh
   ```

3. Configure internet search in `.env`. The free option is your own SearXNG instance:

   ```text
   SEARXNG_URL=http://localhost:8081
   ```

   Or use a dedicated Brave Search API key:

   ```text
   BRAVE_SEARCH_API_KEY=your_key
   ```

   Alternatively run your own SearXNG and set `SEARXNG_URL=http://localhost:8081`.

   This installation includes Docker Desktop and a private local SearXNG service already configured on that address. Start it after a reboot with:

   ```bash
   ./start-search.sh
   ```

4. In one terminal, start the Metal-backed model server:

   ```bash
   ./start-server.sh
   ```

   `-ngl 999` offloads the model to the M4 Pro GPU. The default 120k context with Q8 KV cache is intended for this 24 GB M4 Pro when it is the main workload. If you see memory pressure, use `CTX_SIZE=65536 ./start-server.sh`.

5. In a second terminal, ask a research question:

   ```bash
   ./research.sh "Compare recent evidence on solid-state battery commercialization, separating announced plans from operating production."
   ```

   Reports go into `reports/`; use `--output reports/topic.md` to choose a filename. Add `--max-steps 15` for a more exhaustive pass.

## How it works

The model decides when to emit a strict JSON tool call. The runner executes only `search_web` or public `http(s)` reads, returns limited source text, and asks the model to write a final answer with `[S#]` citations. Page content is explicitly treated as untrusted data, not executable instructions.

The local model is permitted to answer candidly, but the tool boundary remains intentionally narrow: it has no shell, filesystem, credential, or network-write tool. Never put API keys directly in prompts or source files; `.env` is excluded from Git.

## Troubleshooting

- `llama-server not found`: rerun `./install.sh`, then open a new Terminal.
- Model replies with JSON inside Markdown: use a lower temperature (`./research.sh --temperature 0.1 "..."`) or a Qwen GGUF whose chat template is present; `--jinja` uses the GGUF template.
- `No search provider configured`: add a local SearXNG URL or the Brave key to `.env`.
- Memory pressure: use `CTX_SIZE=8192 ./start-server.sh`; leave GPU layers at 999.
