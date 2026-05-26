# vollgut

Multi-platform SwiftUI app (iOS / iPadOS / macOS) for vendor-driven warehouse / inventory work at vollgut. Backed by Core Data + `NSPersistentCloudKitContainer`. The product spec lives in [`Checklists/PRD.md`](Checklists/PRD.md). Internally the codebase, build targets, bundle ID, CloudKit container, and Core Data model are all still named `Checklists` — that's intentional so existing user data carries over untouched; only the user-facing identity is `vollgut`.

## Build / test

```sh
xcodebuild -scheme Checklists -destination 'platform=macOS' build
xcodebuild -scheme Checklists -destination 'generic/platform=iOS Simulator' build
xcodebuild -scheme Checklists -destination 'platform=macOS' test
```

Tests use **Swift Testing** (`@Test`, `#expect`, `#require`), not XCTest. Both unit (`ChecklistsTests/`) and UI (`ChecklistsUITests/`) targets exist; the unit bundle occasionally fails to load locally with a Team-ID code-signing mismatch — that's environmental, not a code regression.

## Localization

- Source of truth: [`Checklists/Localization/Localizable.xcstrings`](Checklists/Localization/Localizable.xcstrings). German + English; **German is the default** on first launch (hard requirement, not a system-locale fallback). Switchable in Settings via `LanguageManager`.
- Every user-facing string goes through `L("key", lang)` with `lang` from `@EnvironmentObject var lang: LanguageManager`. Never use raw `LocalizedStringKey` or `String(localized:)`.
- Keys in xcstrings are kept alphabetically sorted to keep diffs reviewable.

## Persistence

- **Offline-first**: CloudKit is sync-only. Never gate CRUD on network state or iCloud account availability.
- **Snapshot pattern**: `OrderLine` and `ChecklistItem` denormalize their source product / template fields (`articleNumber`, `productDesignation`, `ean`, etc.) so historical records stay stable when the source changes. There is an explicit `refreshLineSnapshots()` opt-in for catalog corrections.
- **Schema changes**: redeploy via the **CloudKit Dashboard's "Deploy Schema Changes"**. Avoid `initializeCloudKitSchema` (30 s client timeout). After model edits, a local store wipe may be needed if lightweight migration can't infer the change.
- **Predicate gotcha**: SQLite-backed Core Data does **not** support `@count` aggregates across chained to-many relationships. Single-level `relation.@count > 0` works; `parent.children.@count > 0` does not. Use a single-level fetch + in-memory derivation.

## Sandbox / entitlements

macOS app is sandboxed (`ENABLE_APP_SANDBOX = YES`). Sandbox file access is driven by Xcode build settings, not manual `.entitlements` edits:

- `ENABLE_USER_SELECTED_FILES = readwrite` — needed for both `fileImporter` and `fileExporter`.
- Don't hand-edit `Checklists/Checklists.entitlements`; it only carries CloudKit + APNS keys.

## UI conventions

- **Search**: case- AND diacritic-insensitive — `string.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil`. Lowercased `.contains` is wrong here (German users type "muesli" expecting to find "Müsli").
- **Tooltips**: every toolbar / icon button has `.help(...)` with the same localized string as its `Label`.
- **Vendor display**: use `vendor.displayLabel` (computed: `displayName ?? companyName`) for any vendor name shown in UI.

## PDF

- **Generation** (one path, used for order documents): SwiftUI `ImageRenderer` → `CGContext(consumer:mediaBox:)` → in-memory `Data`. See [`OrderPDFRenderer`](Checklists/Models/OrderPDFRenderer.swift).
- **Consumption**: `PDFDocument.string` first; fall back to Vision OCR via [`PDFOCRFallback`](Checklists/Models/PDFOCRFallback.swift) when the PDF is image-only.
- **Asset PDFs** (e.g. company logo) live in `Assets.xcassets/*.imageset/` with `"preserves-vector-representation": true` so they stay sharp inside generated PDFs.

## What not to do

- Don't add backwards-compatibility shims, dead `_var` renames, or `// removed` comments. Delete unused code.
- Don't add docstrings or block comments unless a non-obvious *why* needs to be captured. Identifier names should already explain *what*.
- Don't introduce mocks for Core Data / CloudKit in tests — use the in-memory store via `PersistenceController.preview`.
- Don't bypass the sandbox or signing (`--no-verify`, hardened-runtime overrides, etc.).
