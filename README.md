<p align="center">
  <img src="docs/assets/hero-banner.svg" alt="Sticky Boards for macOS: local-first floating boards, 7 occupational templates, and a 371-day heatmap" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13%2B-2E664A?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/Zero%20Dependencies-3C8C63?style=flat-square" alt="Zero Dependencies">
  <img src="https://img.shields.io/badge/License-MIT-1A3D2B?style=flat-square" alt="MIT License">
  <img src="https://img.shields.io/github/stars/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards?style=flat-square&amp;color=C27D1A&amp;label=GitHub%20Stars" alt="GitHub Stars">
</p>

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

A zero-dependency, local-first floating multi-board todo framework for macOS, built on native SwiftUI, AppKit, CoreText, and EventKit.

<table>
  <tr>
    <td width="360" valign="top" align="center">
      <img src="docs/assets/preview-main.png" alt="Sticky Boards main window with three floating task boards above a 371-day heatmap" width="340">
    </td>
    <td valign="top">
      <ul>
        <li><strong>Monet frosted floating canvas</strong>: a translucent, always-on-top menu-bar window layered over a public-domain Monet painting.</li>
        <li><strong>3 boards + 1-year heatmap</strong>: three task panes visible at once above a 371-day completion heatmap.</li>
        <li><strong>Zero external dependencies</strong>: pure Swift Package Manager, with no Electron, no npm, and no third-party packages.</li>
        <li><strong>Local-first JSON</strong>: atomic persistence with <code>0600</code> permissions; starts fully offline.</li>
        <li><strong>Native rich typography</strong>: CoreText CJK / Latin optical pairing, inline <code>⌘B</code> / <code>⌘I</code>, and Markdown serialization.</li>
      </ul>
    </td>
  </tr>
</table>

## 7 Occupational Templates & Customization

Switch all three board titles and palettes in one click from Board Settings. Every preset uses a distinct three-color palette, and any board can be renamed, recolored, hidden, or exported as a shareable JSON template.

<p align="center">
  <img src="docs/assets/templates-gallery.svg" alt="Gallery of all 7 built-in occupational templates plus custom JSON templates" width="100%">
</p>

<details>
<summary><strong>Preview the Board Settings picker</strong></summary>
<br>
<p align="center">
  <img src="docs/assets/preview-templates.png" alt="Template picker inside Board Settings with role chips and palette preview" width="420">
</p>
</details>

- 7 built-in roles: `General Focus`, `Faculty Researcher`, `Software Engineer`, `Graduate Student`, `Product Manager`, `Independent Creator`, `Operations Lead`.
- 7 palettes: purple, blue, green, amber, coral, teal, slate.
- Shareable JSON templates live in [templates/README.md](templates/README.md), with 14 ready-to-import files under `templates/en/` and `templates/zh-CN/`.

## Why Native SwiftUI / AppKit?

| Capability | Sticky Boards | Typical Electron todo apps |
| --- | --- | --- |
| Dependencies | 0 external Swift packages, SwiftPM only | Bundled Chromium plus a large npm dependency tree |
| Footprint | Native SwiftUI / AppKit on system frameworks, no bundled browser | Electron runtime and browser engine shipped with the app |
| Offline Privacy | Starts fully offline, local JSON with `0600` permissions, no network calls until opt-in | Often requires account sign-in and cloud sync, with telemetry common |
| Multi-Board + Heatmap | 3 floating boards at once plus a 371-day NSView completion heatmap | Usually a single list or a web dashboard |
| Calendar Sync | Opt-in EventKit bidirectional sync to any writable macOS calendar | Cloud-only sync or paid integration |

## Optional Calendar & Backend Adapters

- **Zero-network default.** The app makes no network requests until you turn on an adapter.
- **EventKit macOS Calendar Sync.** Enable it from the calendar popover, then pick any writable macOS calendar (iCloud, Google, Outlook, or Local) for bidirectional sync.
- **Custom backend.** Implement the `RemoteTaskSyncAdapter` protocol in [RemoteSyncAdapter.swift](Sources/StickyCore/RemoteSyncAdapter.swift) to plug in your own service.

> **Experimental preview: BYOK LLM Smart Paste**
> Available on the `feat/llm-inbox` branch, not on `main` (v0.2.0). Bring your own API key stored in the macOS Keychain; pasted text is parsed into candidate tasks and always requires human review before anything is saved.

## Quick Start

Requires macOS 13+ with Xcode Command Line Tools (`swift` 5.9+).

```bash
git clone https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards.git
cd macos-sticky-boards

# Run the local-first app directly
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

## Verification

```bash
./scripts/check.sh
```

Runs 49 `StickyCoreChecks`, an 8-process single-instance lock race, headless AppKit / CoreText checks (`OutputSticky --check-local`), and schema validation for every template JSON file.

## Architecture & Private Fork

<p align="center">
  <img src="docs/assets/architecture.svg" alt="Modular architecture: StickyCore pure Swift library, OutputSticky native macOS shell, and optional adapters" width="100%">
</p>

`StickyCore` stays pure Swift with no AppKit or SwiftUI imports, while `OutputSticky` owns the native macOS shell. For a private fork, edit [AppProfile.swift](Sources/OutputSticky/AppProfile.swift) to change the app name, bundle identifier, Application Support folder, default boards, and sync mode without touching shared core modules; keep credentials and server configuration outside the source tree.

<p align="center">
  <sub>Default frosted background uses the public-domain painting <em>Cliff Walk at Pourville</em> (Claude Monet, 1882). See <a href="Resources/ArtworkCredits.md">Artwork Credits</a>.<br>
  Released under the <a href="LICENSE">MIT License</a>. If Sticky Boards fits your desktop, <a href="https://github.com/bcqs-BrownCodedQuantumSynergy/macos-sticky-boards">give the repository a star</a> to help more Mac users find it.</sub>
</p>
