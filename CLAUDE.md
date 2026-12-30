# local-llm — rules for Claude Code

Private, local, uncensored LLM chat on a MacBook Pro M4 Pro, 24 GB. Owner talks Romanian.

## Talking to the user
- Reply in **Romanian**. App UI text, code identifiers and commit messages stay **English**; code comments are Romanian (match the file).
- Short answers: what changed, what was verified (with numbers), what's left. No recap of things the user already saw.
- Ask (AskUserQuestion) before any new user-visible feature; fixes and polish inside an approved plan don't need asking.

## Map (read only what you need)
| Part | Where | Notes |
|---|---|---|
| Chat Rapid UI + all JS logic | `quick/index.html` (~3.4k lines) | never Read it whole: `grep -n` then `sed -n a,bp` / Read with offset+limit |
| Chat Rapid native (menu bar, ⌥Space, window, bridge `native(cmd)`↔`case "cmd"`) | `quick/QuickChat.swift` (~3.4k lines) | same: grep first |
| Build + install + restart app | `./install-quick.sh` | ~30 s; restarts the user's app |
| Model router (llama.cpp) | :8080, presets `qwen-9b`, `qwen-27b` (`models-ini.sh`, `logs/models.ini`) | 27B prompt eval ≈ 70 tok/s → keep the prompt prefix stable |
| Gemini (opt-in, only in `sendInner`) | `state.cloud` in `quick/index.html`, `enum Gemini` in Swift | `state.model` is always local; memory/agenda/history/window text must never reach it (`isPriv`, `gemini:` ux tests). Key: `gemini.key` in the support folder, never read or print it |
| Chat Rapid Lite (Gemini only, other Macs) | `LITE` flag in both files, `make-lite.sh [--publish]`, `install-lite.sh`, `tests/lite.js` | same code, separate bundle id and support folder. Never install it on the owner's Mac. `coffeeSys` = coffee mode prompt |
| Search | SearXNG :8081 (Docker) · Whisper :8082 · embeddings :8083 · Open WebUI :3000 (opt-in, `start-chat.sh --webui`) |
| Feature list for the user | `FEATURES.txt` (Romanian) | update when something visible changes |

## Tests (all in an offscreen WKWebView harness, isolated `CHATRAPID_SUPPORT`, fake Calendar/Reminders/sound/keystrokes)
- `./tests/run.sh unit [regex]` — no model, ~1 min. `./tests/run.sh ux [regex]` — fake model server `tests/fakellm.py`, screenshots in `tests/.build/ux-shots`, ~3 min. `./tests/run.sh live [regex]` — real router, ~1–2 h: run in background, never twice at once.
- `./tests/run.sh lite [regex]`: the Lite build with a fake Google, ~1 min.
- **Only one harness run at a time** (they share `tests/.build`). Check `tools/claude-status.sh` before starting one.
- Always pass a regex filter while iterating; run the full suite once at the end.
- Read results from `tests/.build/report-<mode>.txt` with `grep -E "FAIL|trecute"`; don't cat whole logs.
- Native window checks: `open -W -n --env CHATRAPID_SUPPORT=<scratch> "$HOME/Applications/Chat Rapid.app" --args --test-full <out.json>` (via `open` so the app's own Screen Recording permission applies; writes `-small.png`/`-full.png` over a synthetic background). It takes focus for ~10 s: the user's keystrokes land in it (input is read-only during the test). Check every png for anything the user typed and delete it if so; run it rarely.
- Model-quality flakiness is recorded in the report, never hidden or "fixed" by loosening the test.

## Hard rules (privacy, safety)
- The GitHub repo is **public**: everything pushed is visible to anyone.
- Never commit: `.env*`, `searxng/settings.yml`, models, `logs/`, `backups/`, `runtime/`, `.claude/progress.md`.
- Commits: `git -c user.email=61351673+alexncrsc@users.noreply.github.com commit …`, message ends with the Co-Authored-By line. One commit per coherent group. **Push only when the user asked** for this piece of work.
- Never put the user's window/page/clipboard/chat content into files, screenshots or reports — synthetic test data only.
- During jobs: no real keystrokes/pastes into the user's apps, no sound, no real Calendar/Reminders writes, no macOS permission prompts. Stop only processes you started. Restore UserDefaults after native tests.

## Working efficiently (fewer tokens, fewer mistakes)
- Session start: the SessionStart hook prints git/test/model status — trust it instead of re-running git log/status. `.claude/progress.md` holds older snapshots (written before each compaction); read it only when resuming unclear work.
- Plans live in `~/.claude/plans/`; when one is approved, follow it and update it instead of re-planning.
- Edits to the two big files: small Python `rep(a, b)` scripts with `assert s.count(a) == 1`, or Edit with a unique anchor. Never rewrite whole files.
- Batch independent reads/greps in one message. Don't re-read a file you just edited.
- Long jobs (`run.sh live`, installs): `run_in_background`, then keep working on something that doesn't need the harness; you get notified when they finish.
- Verify UI changes with screenshots (ux-shots or `--test-full` pngs) before claiming they look right.
- Scratch files go in the session scratchpad, not the repo.
