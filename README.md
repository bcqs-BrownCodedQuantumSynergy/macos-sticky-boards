# Sticky Boards for macOS

A zero-dependency, local-first floating multi-board todo framework built with native SwiftUI, AppKit, CoreText, EventKit.

[中文文档](README.zh-CN.md) · [Contributing](CONTRIBUTING.md) · [MIT License](LICENSE)

## Core Features

- **Native macOS architecture**, pure Swift Package Manager build with zero external dependencies, menu-bar presence (`LSUIElement`), always-on-top floating window, true single-instance file locking.
- **Customizable multi-board layout**, three simultaneous task panes paired with a bottom 1-year completion heatmap. Switch among 7 built-in occupational templates (`General Focus`, `Faculty Researcher`, `Software Engineer`, `Graduate Student`, `Product Manager`, `Independent Creator`, `Operations Lead`), rename any board, pick from 7 palettes, toggle board visibility, or import/export shareable JSON templates ([templates/README.md](templates/README.md)).
- **Local-first durability**, atomic JSON persistence (`0600` permissions), corrupted-file preservation, subtasks with independent completion dates, drag reordering within grouped deadlines.
- **Inline rich typography**, fixed-size partial bold, italic editing (`⌘B`, `⌘I`, lightweight Markdown serialization), `Source Han Serif CN` paired with `Latin Modern Roman` (`1.08×` optical scale), automatic `0.25em` CJK-Latin display spacing.
- **Optional sync adapters**, starts strictly offline in pure local mode. Enable macOS Calendar bidirectional sync with any writable calendar (iCloud, Google, Outlook, Local) from the calendar popover, or plug in a custom backend via `RemoteTaskSyncAdapter`.
- **BYOK LLM Smart Paste (experimental on `feat/llm-inbox`)**, paste any SMS, email, or meeting invite into the sparkle inbox (`⌘L`) to extract actionable tasks, resolved dates, board/topic suggestions, concrete preparation subtasks using your own API key (DeepSeek, OpenAI, Google Gemini, Anthropic Claude, OpenRouter, local Ollama, or any OpenAI-compatible gateway). API keys stay in macOS Keychain; nothing writes to your boards until you review, edit, confirm.

## Quick Start

Requires macOS 13+ with Xcode Command Line Tools (`swift` 5.9+).

```bash
git clone https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards.git
cd macos-sticky-boards

# Run the local-first desktop app directly
swift run OutputSticky
```

Build a standalone `.app` bundle (ad-hoc signed by default):

```bash
./scripts/build.sh
open "dist.noindex/Sticky Boards.app"
```

Customize bundle identity or signing certificate via environment variables:

```bash
STICKY_APP_NAME="My Planner" \
STICKY_BUNDLE_ID="com.example.my-planner" \
STICKY_SIGN_IDENTITY="Apple Development: Your Name" \
./scripts/build.sh
```

## Verification Suite

```bash
./scripts/check.sh
```

The test harness verifies:

- 50 pure-Swift `StickyCoreChecks` covering task persistence, subtask rollup, board placement, three-way merge, rich text parsing, occupational templates, custom board preferences, optional calendar settings, LLM config/extraction parsing.
- 8-process single-instance file-lock race check (`scripts/check-single-instance.py`).
- Headless AppKit/CoreText checks (`OutputSticky --check-local`) covering native calendar grid hit-testing, accessibility actions, font metrics, CJK-Latin spacing, template switching, local-only task round-trip.
- Loopback mock LLM server integration (`scripts/check-llm-mock.py`) verifying OpenAI-compatible retry fallback, Anthropic native wire format, suggested project persistence, preparation subtasks.
- Schema check over every JSON file under `templates/`.

## Framework Architecture

```text
Sources/
  StickyCore/                 # Pure Swift library (zero AppKit/SwiftUI)
    BoardPreferences.swift    # Custom board names, 7 palettes, visibility
    BoardTemplates.swift      # 7 built-in occupational presets, JSON import/export
    LLMConfig.swift           # BYOK provider presets, HTTPS/localhost URL guard
    LLMTaskExtraction.swift   # Prompt builder, OpenAI/Anthropic JSON parser
    CalendarSettings.swift    # Opt-in calendar binding persistence
    RemoteSyncAdapter.swift   # Extension protocol for custom sync backends
    Todos.swift               # Daily todos, subtasks, atomic JSON store
    ResearchTasks.swift       # Project-linked tasks, offline pending queue
    TaskBoards.swift          # Cross-board placement, ordering metadata
    RichTaskText.swift        # Lightweight inline bold/italic parser
    DesktopSync.swift         # Three-way merge, conflict preservation
    WorkCalendar.swift        # Completion heatmap aggregation
    InstanceLock.swift        # POSIX flock single-instance lock
  OutputSticky/               # Native SwiftUI/AppKit macOS shell
    AppProfile.swift          # Single-file fork customization profile
    BoardSettingsView.swift   # Live board customization, calendar toggle
    CalendarGateway.swift     # EventKit actor with calendar picker
    StickyFont.swift          # CoreText CJK/Latin pairing, auto spacing
    RichTaskTextEditor.swift  # Locked-size NSTextView rich editor
    NativeCalendarGrid.swift  # High-performance NSView year heatmap
```

## Maintaining a Private Fork

Edit [AppProfile.swift](Sources/OutputSticky/AppProfile.swift) to customize your fork's app name, bundle identifier, Application Support folder, default board names, sync mode. Keeping private credentials, server adapters, signing files outside the shared core lets downstream forks pull upstream improvements cleanly.

## Artwork Notice

Default frosted background uses public-domain artwork (*Cliff Walk at Pourville*, Claude Monet, 1882). Details in [Resources/ArtworkCredits.md](Resources/ArtworkCredits.md).
