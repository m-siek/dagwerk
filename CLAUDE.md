# vollgut

Multi-platform SwiftUI app (iOS / iPadOS / macOS) for vendor-driven warehouse / inventory work at vollgut. Backed by Core Data + `NSPersistentCloudKitContainer`. The product spec lives in [`Checklists/PRD.md`](Checklists/PRD.md). Internally the codebase, build targets, bundle ID, CloudKit container, and Core Data model are all still named `Checklists` — that's intentional so existing user data carries over untouched; only the user-facing identity is `vollgut`.

## Build / test

```sh
xcodebuild -scheme Checklists -destination 'platform=macOS' build
xcodebuild -scheme Checklists -destination 'generic/platform=iOS Simulator' build
xcodebuild -scheme Checklists -destination 'platform=macOS' test
```

Tests use **Swift Testing** (`@Test`, `#expect`, `#require`), not XCTest.
`ChecklistsUITests/SidebarNavigationUITests.swift` is the exception: an XCUITest, iOS-only
(`#if os(iOS)`), that pins the iPad sidebar behaviour a unit test cannot reach. It drives the
first-run setup screen, so it needs a **freshly erased** simulator and skips itself otherwise:

```sh
S=<iPad simulator UDID>   # xcrun simctl list devices available | grep iPad
xcrun simctl shutdown $S; xcrun simctl erase $S; xcrun simctl boot $S
xcodebuild -scheme Checklists -destination "platform=iOS Simulator,id=$S" \
  -only-testing:ChecklistsUITests/SidebarNavigationUITests test
```

iOS puts a **"Use Strong Password?"** sheet over any `SecureField` the moment it is focused,
which swallows every keystroke but the first — the test dismisses it (`app.buttons["xmark"]`)
before typing. A password that arrives one character short is that sheet, not a typing bug.
 Both unit (`ChecklistsTests/`) and UI (`ChecklistsUITests/`) targets exist. The unit suite runs in **well under a minute and is expected to be green** — treat any failure as real.

**A green compile is not verification.** This file used to claim the unit bundle "occasionally fails to load with a Team-ID code-signing mismatch — environmental, not a code regression". That was wrong, and it hid three defects for months: tests were written, compiled, committed and never actually executed, so nobody saw two stale tests and a live bug in the Bode importer. The suite really was broken, by two bugs in `Persistence.swift` (an `initializeCloudKitSchema` call left enabled, costing a 30 s timeout per in-memory container, and the model being re-loaded per container, which made `+[Entity entity]` ambiguous and crashed the test host). Both are fixed.

If the suite ever again reports a wall of `0.000 seconds` failures with no assertion text, the **test host crashed** — it is not a signing problem. Read the result bundle rather than guessing:

```sh
R=$(ls -dt ~/Library/Developer/Xcode/DerivedData/Checklists-*/Logs/Test/*.xcresult | head -1)
xcrun xcresulttool get test-results summary --path "$R"
```

A `"failureText": "Crash: Dagwark"` there means the host app died (check `~/Library/Logs/DiagnosticReports/Dagwark-*.ips`). To see a value a test actually produced, assert it against an obviously wrong literal — Swift Testing prints the real one in the failure message.

A **real** Team-ID mismatch did occur once, in December 2026, and it looks nothing like that crash: the run stops before any test with `Failed to load the test bundle`, and the log spells out `dlopen(...) not valid for use in process: mapping process and mapped file (non-platform) have different Team IDs`. macOS will not inject a bundle into a host signed by another team. The cause was drift — the app target was moved to `LVK73UK4ZU` while the **project-level** default and both test targets stayed on an older team — and every target is now pinned to `LVK73UK4ZU`. If it ever returns, compare the targets rather than guessing:

```sh
codesign -dv <app>.app 2>&1 | grep TeamIdentifier
codesign -dv <app>.app/Contents/PlugIns/ChecklistsTests.xctest 2>&1 | grep TeamIdentifier
```

A one-off run without touching the project is `xcodebuild … DEVELOPMENT_TEAM=LVK73UK4ZU test`, which overrides every target at once.

The macOS **UI** target also fails intermittently with `Unable to update application state promptly for Application 'com.adobe.AdobeCRDaemon'` — that is Adobe Creative Cloud's daemon tripping up XCUITest's app enumeration, not this app. The same `testLaunch` passes on retry inside the same run. Verify with `-only-testing:ChecklistsTests`.

### Running against Production CloudKit

The **`Dagwark Prod`** scheme builds the `Release-Prod` configuration: a locally signed app that talks to the **Production** public database, so Production data can be reproduced without the archive → TestFlight → install round trip. Its entitlements file sets `icloud-container-environment = Production` while `aps-environment` stays `development` (an Apple Development profile does not grant production push; the only cost is no silent push, so sync runs on launch/foreground). `CLOUDKIT_PRODUCTION` is defined alongside it so `CloudEnvironment` and the local store filename can never drift from the cloud database — `Persistence` refuses to launch if they do.

**Never archive `Release-Prod` for TestFlight** — that scheme's Archive action is pinned to plain `Release` for exactly this reason. Both schemes are shared files: Xcode stops autocreating a scheme for a target once any shared scheme references it, so `Checklists.xcscheme` must stay checked in too.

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

- **Search**: every searchable list goes through **`TextSearch`** (`Checklists/Models/TextSearch.swift`) — `TextSearch.needle(from:)` for the query, `TextSearch.matches(_:anyOf:)` or `ProductSearch` for the fields. Don't hand-roll a filter: the rule includes a **3-character minimum** (shorter queries leave the list unfiltered) that must hold everywhere, or typing behaves differently per screen. Matching is case- AND diacritic-insensitive by folding **both** sides once and testing containment — `value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(foldedQuery)` — as `TextSearch` and `ProductScanMatcher` do. `range(of:query, options:)` returns identical results (verified case by case) but runs a locale-aware search per call; at ~1500 products × 6 fields that froze the UI on every keystroke. A plain lowercased `.contains` is still wrong: folding is what makes "musli" find "Müsli" and "weissbier" find "Weißbier". It does **not** transliterate ue↔ü — "muesli" does **not** find "Müsli", with either approach. This file previously claimed it did; it never has.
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
