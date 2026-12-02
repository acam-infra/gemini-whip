# gemini-whip

A native macOS CLI application for automating `Gemini.app` via the macOS Accessibility API.
It unifies two workflows into a single zero-dependency Swift binary with universal i18n support:

1. **Auto-approve (`approve` / `run`)**: Detects and clicks Gemini.app permission confirmation buttons (`Allow`, `Allow for this chat`, `Always allow`, or `Deny`) via `AXPress` with an optional `CGEvent` mouse-click fallback.
2. **Auto-continue (`continue` / `run`)**: Monitors generation state (stop button + UI text hash) and automatically sends a configurable follow-up message (preserving your clipboard) once Gemini finishes and remains idle.
3. **Unified watcher (`run`)**: Runs both together in a single Accessibility tree traversal pass. Pending permission prompts are prioritized and automatically reset the idle timer so a continue message is never sent prematurely while waiting for approval.

## Universal i18n Support

`gemini-whip` works regardless of what language `Gemini.app` is configured to use:

1. **Dynamic bundle localization extraction**: Detects the running `Gemini.app` process's active language preferences (launch args `-AppleLanguages`, `LC_ALL`/`LANG`, macOS per-app language preferences in `com.google.GeminiMacOS`, and system preferred languages), then reads the exact localized strings directly from `Gemini.app`'s own `.lproj/App.strings` and `.lproj/Shared.strings` tables (supporting all 100+ locales shipped in `Gemini.app`).
2. **Format-template & shortcut matching**: Parses Gemini.app's localized shortcut templates (such as `PERMISSION_BUTTON_SHORTCUT_ALLOW_ONCE_ACCESSIBILITY_LABEL_FORMAT` and `..._HELP_TEXT_FORMAT`) with Unicode NFKC, NBSP (`U+00A0`), and curly-quote normalization.
3. **Built-in multilingual fallback**: Includes a 20+ language fallback dictionary for web/PWA Gemini windows running inside Chrome, Arc, Safari, Edge, or Brave.
4. **Explicit locale override**: Pass `--locale <code|all>` (for example `--locale ja` or `--locale all`) to force additional `.lproj` catalogs.

## Build & Install

Requires macOS 13+ and Swift 6+ (Xcode Command Line Tools).

```bash
swift build -c release
```

Install to `/usr/local/bin` (optional):

```bash
cp .build/release/gemini-whip /usr/local/bin/gemini-whip
```

Run tests:

```bash
swift test
```

## Permissions

Grant **Accessibility** permission to the terminal app running `gemini-whip`:

`System Settings -> Privacy & Security -> Accessibility`

## Usage

```bash
# Unified mode: auto-click "Allow" prompts AND send "Continue" when idle
gemini-whip run

# Unified mode with custom Chinese prompt, 5s idle confirmation, and max 20 sends
gemini-whip run --message "继续" --idle 5 --max 20

# Dry-run unified mode (log detections without clicking or typing)
gemini-whip run --dry-run --debug

# One-shot click on the current Allow permission button
gemini-whip approve

# Continuously watch and click "Allow for this chat" prompts
gemini-whip approve --watch --action allow-chat

# Auto-continue only (equivalent to auto_continue_gemini.swift)
gemini-whip continue --msg "继续" --idle 4 --max 10

# Inspect resolved window, active i18n locales, visible buttons, and matcher tags
gemini-whip inspect --show-i18n
```

Run `gemini-whip --help` or `gemini-whip <command> --help` for the full option list.

## Multi-Window & Event-Driven Mode

`gemini-whip` also supports concurrent multi-window task orchestration and hybrid macOS `AXObserver` event-driven triggering:

- **Per-window isolated state machines (`--all-windows` / `--multi-window`)**: Tracks each visible Gemini window independently by `CGWindowID`, allowing background `AXPress` approvals to run without blocking other windows while serializing foreground `continue` sends through a global send queue (`--send-spacing`) so focus and clipboard writes never collide.
- **Hybrid event-driven loop (`--event-driven` / `--events`)**: Subscribes to macOS `AXObserver` notifications (`AXSheetCreated`, `AXWindowCreated`, `AXUIElementDestroyed`, `AXLayoutChanged`, `AXValueChanged`, etc.) with burst debouncing (`--debounce`, default `0.25s`), fast-tracking modal sheets and falling back to a low-frequency heartbeat (`--heartbeat`, default `2.0s`).
- **Stale-hash circuit breaker (`--max-stale <N>`)**: Automatically pauses a task if `N` consecutive continue sends produce no UI content hash change, preventing infinite loops on completed tasks.
- **Focus restoration (`--restore-focus`)**: Restores your previous frontmost application after sending a continue message.

- **Sidebar needs-attention follow (`--follow-sidebar`)**: Detects `sidebar.conversation.*` items marked with Gemini.app's native `CONVERSATION_STATUS_BADGE_NEEDS_ATTENTION_A11Y_VALUE` ("Needs attention" / "需要注意") badge, clicks into them with cooldown and post-switch hydration grace, and approves/continues without cycling through idle history.
- **Step-stall recovery (`--stall-timeout <sec>`, `--max-stall-recoveries <N>`) & Sleep/wake guard (`--wake-grace <sec>`)**: Interrupts a stalled working step via Stop + Continue (budget-capped) and suppresses false triggers immediately after macOS sleep/wake gaps.

```bash
# Monitor all open Gemini windows with AXObserver event-driven triggering + 2s heartbeat fallback
gemini-whip run --all-windows --event-driven --follow-sidebar --stall-timeout 600 --message "继续" --idle 4 --max-stale 2 --restore-focus
```
