# Contributing to Sticky Boards

## Repository Layout

- `Sources/StickyCore/`: Pure Swift domain logic with zero AppKit or SwiftUI imports. Keep new persistence, parsing, merge, preference, template logic here so it stays testable via `StickyCoreChecks`.
- `Sources/OutputSticky/`: Native macOS interface, EventKit gateway, CoreText typography, `AppProfile.swift`.
- `templates/`: Built-in bilingual occupational JSON templates (`en/`, `zh-CN/`). Pull requests adding new professions are welcome.
- `Tests/StickyCoreTests/`: Fast headless check suite executed by `swift run StickyCoreChecks`.

## Development Rules

1. Keep zero external package dependencies in `Package.swift`.
2. Preserve offline-first guarantees: default launch must never require network access, server setup, or calendar permission.
3. Never commit personal email addresses, server hostnames, API tokens, or private signing identities.
4. Run `./scripts/check.sh` before submitting a pull request.
