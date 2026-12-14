# Ephemeris — Project State (v2)

> Generated from commit ac7611b at version 2.1 / build 6, 2026-12-13.

<!-- sidecar:facts:begin -->
> **Measured at `ac7611b` (`main`), 2026-12-13:** 100 Swift files in the app target `Ephemeris/`; 20,188 lines of Swift; 28 test files.
<!-- sidecar:facts:end -->

*Snapshot for design / strategy reference. Generated from the codebase on the `main` branch and not from memory. **2.0 shipped 2026-07-31**: `v2` was merged to `main`, tagged `v2.0`, and published to GitHub Releases with a Sparkle appcast; everything below describes the app as of 2.1. The releases since 2.0, the point releases 2.0.1 to 2.0.4 and the feature release 2.1, are recorded in `CHANGELOG.md` and `RELEASE_NOTES.md`; deferred work lives in `ROADMAP.md`. Releases are cut from `main` (`RELEASE.md`), and since 2026-12-05 this document is generated from `main`. For an outside reader: this is an open-source (GPLv3) project, and this document plus the README are the honest picture of where it stands. Supersedes the v1 snapshot; see `docs/ephemeris-2.0-design-document.md` for the design the v2 build followed.*

## 1. Summary

Ephemeris is a native macOS app for astrophotographers built around PHD2 guide logs. Version 1 was a single-log viewer — open a `.txt` log, get a sidebar of sessions, a time-series chart, calibration plots, statistics rollups, an FFT periodogram, and CSV/PNG export. Version 2 keeps all of that and grows the app into a long-term guiding intelligence tool:

- **A persistent Log Library** (SwiftData) that ingests every log you open or bulk-import, organized per rig, with a cross-night trend chart, a PHD2 hygiene strip (calibration / Guiding Assistant / polar-alignment freshness), and a Recent Nights table.
- **A recommender engine**: the 21 single-night and 4 cross-night rule generators that shipped in 2.0, plus a lost-star observer added in 2.0.4, turn raw stats into plain-language observations ("calibration is 34 days old", "Dec drift would trail stars on a 5-minute sub at your imaging scale"), each tagged with a source authority (PHD2 manual / PHD2 measurement / heuristic) that controls how assertive the wording is. Stretches where guiding had lost the star are cut out of the night before the other generators read it.
- **Rig profiles**: equipment metadata (imaging train, guide train, mount class) keyed to the immutable PHD2 profile name from the log, or, for ASIAir logs (which leave the profile name blank), to a key built from the guide train in the log header, with a user-editable display name. The imaging pixel scale anchors star-shape prediction and RMS verdict colors.
- **An embedded MCP server** — a loopback-only HTTP listener inside the app exposing read-only library tools, bearer-token gated by default. Since 2.1 it is the one local connection shared by Claude Code and Codex, each set up by a one-click tile in the MCP Server window; a bundled stdio helper binary serves Claude Desktop, and `docs/chatgpt-connector.md` documents the tunnel an ordinary ChatGPT chat still needs.
- **Annotations and sub-quality feedback** — user-recorded events (equipment changes, environment notes) and per-night star-shape verdicts that feed back into the recommender (e.g. "you rated this night trailed but guiding was sub-pixel — suspect differential flexure").
- **App Intents** — "Open most recent log" and "Show recent trends" exposed to Shortcuts / Spotlight / Siri.

It remains a reimplementation lineage of `agalasso/phdlogview` (GPLv3); see `CODE_PROVENANCE.md`.

## 2. Tech stack

- **macOS deployment target:** 15.0 (Sequoia).
- **Swift version:** 5.0 toolchain with Swift 6 concurrency idioms (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, explicitly `nonisolated` parser/model/stat types, a `ModelActor` ingestor).
- **UI framework:** SwiftUI throughout; AppKit interop only for window-subtitle override, `NSOpenPanel` flows (bulk import, installer), scroll-wheel capture for panning a zoomed chart, and `ImageRenderer` export.
- **Persistence:** SwiftData (`SchemaV1`, 7 entities), store at `~/Library/Application Support/Ephemeris/Library.store` (inside the sandbox container). A `SchemaMigrationPlan` (`LibraryMigrationPlan`, empty stages for now) is registered on the ModelContainer so future schema versions migrate in place. No CloudKit sync, but the schema is CloudKit-clean (no unique attributes, optional relationships, defaults).
- **Charts:** Swift Charts (guide chart, calibration plot, scatter inset, FFT, library trend chart).
- **Math:** Accelerate (vDSP real FFT) for the periodogram; straight Swift elsewhere.
- **Networking:** Network.framework (`NWListener`) for the embedded MCP HTTP server, loopback-only.
- **Other Apple frameworks:** TipKit (library-discovery tip), App Intents, Core Spotlight (night-record indexing), UniformTypeIdentifiers.
- **Third-party packages:** Sparkle 2.x (SPM) for auto-update — the only external dependency. The stdio MCP helper under `tools/ephemeris-mcp/` is a separate SPM executable package bundled into `Ephemeris.app/Contents/Helpers/` (built universal + timestamp-signed by the bundling phase).
- **Sandbox / entitlements:** app-sandboxed; `files.user-selected.read-write` plus `network.server` (for the loopback MCP listener), and the Sparkle sandboxed-install mach-lookup exceptions (`-spks`/`-spki`, alongside `SUEnableInstallerLauncherService`) so in-app installs work under the sandbox. Security-scoped folder bookmarks (`SourceFolderBookmarks`) persist access to log folders.
- **Build system:** Xcode 26.x project, `objectVersion = 77`, file-system-synchronized groups.
- **License:** GPLv3 (`LICENSE.txt`, `CODE_PROVENANCE.md`).

## 3. Architecture overview

Layered by convention, not enforcement:

**Parsing layer (`Parser/`).** `GuideLogParser.parse(_:)` (the v1 five-state machine over log lines), plus `HeaderParser`, `CalibrationHeaderParser`, `InfoCoalescer`, `NonMonotonicFix`, and `PHD2LogSignature` (head-of-file classification that rejects non-PHD2 / binary input before parsing, and names an ASIAir Autorun log as such). `Persistence/GAResultParser.swift` additionally extracts PHD2 Guiding Assistant "GA Result" INFO lines into structured records during ingest.

**Model layer (`Model/`).** Plain `Sendable` value types. The v1 set (`GuideLog`, `GuideSession`, `GuideEntry`, `Calibration`, …) plus v2 domain types: `RigProfile` (+ `MountClass`, `GuideConfiguration`, `ImagingScale`), `RigIdentity` (the one place a log becomes a rig key), `RecommenderObservation` (scope / category / severity / confidence / evidence / source authority), `Annotation`, `SubQualityVerdict`, `SourceAuthority`, `PHD2Tool`, `PHD2Algorithm`.

**Stats layer (`Stats/`).** Unchanged in spirit from v1: pure functions, no caching. `SessionStatsCalculator` (since 2.1 `calculate` takes an optional `timeRange`, so statistics can describe the visible part of a zoomed chart), `LogAggregateStats`, `FrequencyAnalyzer`, `GuideSessionMerger`, `CSVExporter`, plus `NightRMS` (the one definition of a night's RMS, added in 2.0.2) and `LostStar` (lost-star detection, added in 2.0.4).

**Recommender layer (`Recommender/`).** `RecommenderEngine` is stateless; it runs an array of `RecommenderGenerator`s over a `SingleNightContext` (the night with lost-star stretches cut, the log as parsed in `rawLog`, the rig profile, the lost-star findings, and per-session stats) and `CrossNightGenerator`s over a `CrossNightContext` (the rig's `NightRecordEntity` corpus). Supporting pure logic lives beside it: `StarShapePredictor`, `TargetClustering`, `Astronomy` (galactic latitude, alt/az, hour angle), `SessionHeaderProperties`, `HelpTopic`.

**Persistence layer (`Persistence/`).** `EphemerisLibrary` (ModelContainer facade, in-memory mode for tests), `SchemaV1` (the 7 `@Model` entities), `LibraryIngestor` (a `ModelActor` running the idempotent ingest pipeline), `LibraryBulkImporter` + `ImportCoordinator` (folder import), `SourceFolderBookmarks`, `ForumPostExporter`, `GAResultParser`, `CoreSpotlightIndexer`, `MCPClientInstaller` (the one-click client setup, with its pure parts in `MCPClientConfig` and `CodexConfigEditor`; it replaced `ClaudeConfigInstaller` in 2.1).

**MCP layer (`MCPServer/`).** `MCPEmbeddedServer` (NWListener on 127.0.0.1, dynamic port persisted in UserDefaults, bearer token generated on first use and persisted, status state machine), `MCPConnectionHandler` (HTTP request handling, origin hardening, bearer-token check), `MCPProtocolHandler` (JSON-RPC, serving both the stateless and the handshake protocol revisions; see §7), `MCPJSONRPC` (request, response, and error types), `MCPTools` (tool registry reading the library) with the detail tools added in 2.1 in `MCPToolsDetail`, and `MCPHelpSummaries` (the text behind `get_help_topic`).

**View layer (`Views/`).** SwiftUI views; per-window UI state in `@State`, persisted chart preferences in `ChartViewState` (`@Observable`, UserDefaults-backed). All guide charts (guide graph, diagnostic graph, scatter inset) render cached decimated models (`GuideChartData`) rather than raw entries, so a 200k-frame night stays fluid; the FFT sheet caches its spectrum per input key. Since 2.1 a `ChartViewport` (`@Observable`, one per document window) holds the visible range of a zoomed chart for the chart, the stats strip, and the inspector, and resets when the selection changes; the chart models are rebuilt only when the view leaves a wider cached window (`ChartDataWindow`), then once more at full detail when it settles, and a rebuild touches only the frames in range (`GuideChartData.SessionIndex`, built once per session, found by binary search). New v2 surfaces are described in §5.

**Data flow.** Opening a document parses it (as in v1) *and* auto-ingests it into the library: parse → night stats → pointing context → recommender → upsert. Bulk import drives the same ingest per file. Library views query SwiftData directly; observations are recomputed on every ingest so threshold changes propagate without re-import.

## 4. Data model

### Value types (per-document, v1 heritage)

`GuideLog` / `SectionRef` / `GuideSession` / `GuideDevice` / `GuideEntry` / `InfoEntry` / `InfoKind` / `Calibration` / `CalibrationDetails` / `LegCompletion` / `CalibrationEntry` / `SessionStats` / `LogAggregateStats` / `FrequencySpectrum`: unchanged in shape from v1 (see git history of this file for the field-level detail), except `GuideSession`, which gained `malformedFieldCount` (unreadable-but-present fields, counted per session and surfaced as a damaged-data banner in the inspector), and `GuideLog`, which gained the computed `isASIAir` (a banner with a log version but no PHD2 version).

### v2 domain value types

- **`RigProfile`** — imaging train (focal length, pixel size, binning, reducer), guide train (configuration, camera, focal length), mount (class, model, high-precision-encoders flag), notes. `currentName` is the immutable matching key from `RigIdentity`: the PHD2 profile name parsed from the log, or, for an ASIAir log (profile line present but blank), `ASIAir · <camera> · <focal length> mm · <mount>` built from the same header; `displayName` is the user-facing override. Computed imaging/guide pixel scales via `ImagingScale`.
- **`RecommenderObservation`** — scope (`singleNight`/`crossNight`), category (subQuality → opticalTrain → equipment → phd2Hygiene → pattern → suggestion, which is also the triage order), severity (alert → coaching), confidence, `SourceAuthority`, title/summary/suggestedResponse, evidence items, candidate contributors, related `PHD2Tool`s and `HelpTopic`s, and `sessionStartedAt` (anchors a finding to its source guide session when the evidence comes from exactly one session; nil for night-level findings).
- **`SourceAuthority`** — `phd2Manual` / `phd2Measurement` / `phd2BehaviorDocumented` / `communityConsensus` / `ephemerisHeuristic`; carries a badge label and a "soften the voice" flag.
- **`Annotation`** — categories (equipment / calibration / environment / software / free text), short label, detail, `isRigMutating` flag, event date.
- **`SubQualityVerdict`** — user's imaging verdict for a night: round / slightlyElongated / trailed / mixed.
- **`PHD2Tool`** — enum of 14 PHD2 tools with canonical names and manual URLs (powers the hygiene strip and observation links).

### SwiftData entities (`Persistence/SchemaV1.swift`)

- **`RigProfileEntity`** — mirror of `RigProfile` + timestamps; relationships to night records and target clusters. The single owner of rig-profile data: `RigProfileStore` reads and writes this entity directly. (The v1 JSON sidecar under Application Support/Ephemeris/Profiles/ is imported once on first launch, then the folder is parked as `Profiles.migrated-backup`.)
- **`NightRecordEntity`** (one ingested log/night): source file path + SHA-256 content hash (idempotency key), night date, session count, integration minutes, night/best/worst RMS (arcsec; the per-night rollup is the frame-weighted median of per-session RMS from `NightRMS.frameWeightedMedian`, surfaced everywhere as "night RMS" and stored in the attribute `medianRMSArcsec`; nights ingested before 2.0.2 keep the earlier quadrature-mean value until re-imported), serialized per-session stats and calibration data, `subQualityRaw`, pointing context (circular-median RA, Dec, galactic latitude, Messier catalog match), ingest timestamps; relationships to observations, annotations, GA results, session records.
- **`SessionRecordEntity`** — per-session detail: stats (RMS/peak/drift/polar-align in arcsec), frame counts, pixel scale, pointing (RA/Dec/hour angle/alt/az/pier side), HFD, exposure, multi-star flag.
- **`ObservationEntity`** — persisted recommender output (enums stored raw, evidence/contributors/help-topics as JSON), `dismissedAt` for user dismissal, `sessionStartedAt` mirroring the value type's session anchor.
- **`AnnotationEntity`** — persisted `Annotation`.
- **`TargetClusterEntity`** — pointing-proximity cluster: center RA/Dec, radius, catalog match, session count, integration, median RMS, member night IDs.
- **`GAResultEntity`** — one Guiding Assistant run: recommended min-moves, exposure, polar-align error, Dec backlash, RA peak-to-peak and max rate of change, high-frequency star motion, raw text. (Runs that report only a max rate of change are still persisted.)

## 5. Surfaces and scenes

`EphemerisApp` declares seven scenes:

1. **`DocumentGroup`** (read-only `GuideLogDocument` → `ContentView`) — the v1 single-log viewer, lightly enhanced: observation cards in the inspector (data-first layout with the session's numbers up top; observations collapsed by default, and session-anchored findings shown only under their own session), auto-ingest on open, commands for Log Library (⇧⌘L), Rig Profiles, MCP Server, Import Folder. Since 2.1, while the guide chart is zoomed the stats strip, the inspector's Statistics card, and the scatter inset describe the visible range (marked "Visible range"; a range with no usable frames shows no verdict and no figures), scrolling over the chart or dragging the position bar under it pans along the session, the time axis and hover readout show clock time under the elapsed time, and the two scales are labeled "Guide scale" and "Imaging".
2. **`WindowGroup` "Log Library"** (`id: library`, 980×720, `.defaultLaunchBehavior(.presented)`) — the app now launches into the library, not an open panel. NavigationSplitView: rig sidebar → detail with date-range picker (Week/Month/Year/Custom/All; presets anchor to the rig's most recent ingested night, so the header reads "week ending <date>"), trend chart (dragging across it zooms into that period by switching to a custom range), hygiene strip, active-observations panel (collapsible behind a remembered header disclosure; RA/Dec pairs of the same finding merge into one title-only card via `ObservationPairMerger`, with per-axis sections when expanded; storage and MCP stay per-axis), Recent Nights table (verdict-tinted RMS, predicted star shape, sub-quality rating, annotations; double-click reopens the source log via bookmarks). Empty states distinguish "no nights in this range" from "no nights ingested at all". Rig deletion via context menu or ⌘⌫.
3. **`Window` "Rig Profiles"** (`id: rigProfiles`, 720×540): rig list + full profile editor (imaging/guide train, mount class, display name, notes), with guide-train auto-fill from the PHD2 log header and a header-hint button; for ASIAir rigs the editor and the inspector say "ASIAir guide train" instead of "PHD2 profile".
4. **`Window` "MCP Server"** (`id: mcpServer`, 640×620) — server status/port, connection stats, restart, bearer-token display and require-token toggle, three one-click connect tiles (Claude Code, Codex, Claude Desktop), manual-config fallback display.
5. **`Window` "Importing PHD2 logs"** (`id: library-import`, 600×460) — bulk-import progress. A standalone window rather than a sheet (sheets were collapsing under this OS version).
6. **`Window` "About Ephemeris"** — custom About panel (v1 heritage).
7. **`Settings`** — flat single-pane app settings, including a library-reset action (open library windows refresh after a reset).

Plus the Apple Help Book (⌘?) and the frequency-analysis sheet from v1.

## 6. The recommender engine

`RecommenderEngine` registers the **21 single-night generators** that shipped in 2.0, in three authority tiers, plus the lost-star observer added in 2.0.4, and **4 cross-night generators** run during ingest against the rig's corpus. Output is sorted by category then severity; heuristic-tier findings use softened, non-imperative voice per the design's voice rules.

**Lost-star handling (2.0.4).** `LostStar` (`Stats/LostStar.swift`) finds sessions that end with the guide star moving steadily away from the lock position and never returning inside PHD2's search region while guiding output was on. `SingleNightContext` gives generators the night with those stretches cut and drops sessions with under 10 frames left; `rawLog` keeps the log as parsed for the star-shape observation (so it matches the Library chip), the Guiding Assistant observation (PHD2's results verbatim), and PHD2's calibration sanity alerts. Merged sessions are declined, so the combined-session view shows them uncut. Stored session statistics and night RMS still describe the log as recorded. `LostStarObserver` (`Generators/LostStarObserver.swift`, Ephemeris heuristic) reports each stretch as "Guiding lost the star": what was measured, what it usually means, and what would tell the causes apart. Record: `docs/decisions/2026-11-17-lost-star-and-asiair-advice.md`.

**PHD2-canon tier** (`Generators/PHD2CanonGenerators.swift`): GuidingAssistantRecommendation (surfaces PHD2's own GA measurements/recommendations verbatim), CalibrationSanityAlert, MaxDurationLimit, CalibrationStaleness (pattern at 21d, alert at 30d), CalibrationOrthogonality (pattern > 5°, alert > 10°), VariableExposureDelays, MultiStarGuiding (silent on ASIAir logs, which never write the field), AlgorithmMismatch.

**Heuristic tier** (`Generators/HeuristicGenerators.swift`): DecPolarityBias, AtmosphericConditionsProxy (since 2.0.4 it stays silent above 5″ RMS and needs half a guide pixel to call RMS elevated).

**Gap-analysis tier** (`Generators/GapAnalysisObservers.swift`, closing the matrix in `docs/observation-gap-analysis.md`): StarShapePrediction, PierSideBias, CooldownSignature (since 2.0.4 it ignores sessions under 30 included frames), MinMoveValidation, GuideRateValidation, Aggressiveness, DataDrivenAlgorithmHint, GuideScaleMismatch, StarLost, plus the July 31 forum-triage pair modeled on the PHD2 maintainers' actual forum responses: SettlingFailure (repeated post-dither settle failures pointing at polar alignment / Dec backlash / settle tolerance) and GuideExposureClass (guide-exposure sanity for the rig's mount class).

**Cross-night** (`Generators/CrossNightGenerators.swift`): CalibrationAngleShift (≈10° step change = rig-mutation signature; suppressed by a rig-mutating annotation), GAFreshness, BaselineRegression (recent median RMS vs the corpus p90; needs ≥10 nights), SubQualityDiscrepancy (user verdict contradicts guide RMS → flexure suspicion).

**ASIAir logs (2.0.4).** `GuideLog.isASIAir` marks a log whose banner carries no PHD2 version. On those logs the engine appends one note to any advice that names a PHD2 dialog or tool, saying that ASIAir settings live in its app.

**Periodicity gating (forum-triage pass).** `FrequencySpectrum.prominentPeriod` reports a dominant period only when the peak is genuinely prominent (energy concentration plus enough full cycles in the data span), unlike `dominantPeriod`, which is chart-label-only. The Aggressiveness observer uses it as a guard: a genuinely periodic residual reframes the card as a mechanical/periodic-error finding (balance, worm mesh, PredictivePEC) instead of tuning advice, and the PredictivePEC hint observer gates on it too.

**`StarShapePredictor`** is a pure function from night RMS, drift, per-session spread, and the *imaging* pixel scale (not the guide scale — all call paths feed the same RMS input) to round(±bloated) / slightlyElongated / trailed(cause) / mixed / unknown. Its verdict maps onto `SubQualityVerdict` for the predicted-vs-rated comparison shown in Recent Nights.

**Baselines:** per-rig percentiles (p75/p90) over night RMS drive relative verdicts (`NightVerdict` tiers tint the trend chart and tables); when an imaging scale is configured, absolute sub-pixel/at-resolution tiers are used instead.

## 7. MCP server

Two transports, one data source (the SwiftData library):

**Embedded (primary).** `MCPEmbeddedServer` runs inside the app — Network.framework listener bound to 127.0.0.1 only, dynamic port persisted across launches, JSON-RPC over HTTP POST. Since the 2026-07-31 hardening pass, POST `/mcp` requires a bearer token by default: the token is generated on first use, persisted, shown in the MCP Server window, and requests without it get 401 plus a `WWW-Authenticate: Bearer` header (the user can turn the requirement off; doing so restores the previous any-local-process exposure). Hardened against browser cross-origin probing and malformed input (a supplied-but-invalid `rig_id` is an error, not a fall-through to "all rigs"; `list_nights` date/limit are bound as SQL parameters; requests are capped at 1 MB with strict Content-Length validation, answered with 400/413 instead of buffering forever), with MCP spec-compliance fixes from the same pass. 15 read-only tools since 2.1 (7 before): `list_rigs`, `list_nights`, `list_observations`, `get_aggregate_stats`, `get_corpus_summary`; the detail tools added in 2.1, `get_rig`, `get_night`, `get_observation`, `list_sessions`, `list_annotations`, `list_ga_results`, `list_targets`, `get_help_topic`, which match the helper's field names; and the ChatGPT-connector pair `search` / `fetch` (an ordinary ChatGPT chat only reaches public HTTPS MCP servers; `docs/chatgpt-connector.md` documents the tunnel recipe that makes the loopback server reachable, which is exactly why the bearer gate exists). A tool that rejects its arguments reports `isError: true`. The per-night rollup is exposed as `night_rms_arcsec` in both catalogs (true across-nights medians keep their `median` names). Source-authority labels survive into tool output so an AI consumer can distinguish PHD2-measured facts from Ephemeris heuristics.

**Shared local connection (2.1).** Claude Code and Codex connect to the embedded server's local address with the access token as a header: Claude Code through a `"type": "http"` entry in `~/.claude.json`, Codex through `~/.codex/config.toml` (read by Codex tasks in the ChatGPT desktop app, the Codex CLI, and the Codex IDE extension). Connecting from a tile in the MCP Server window starts the server if it is off and writes the address and token, in plain text. Both clients need Ephemeris open. Record: `docs/decisions/2026-12-13-shared-local-mcp-endpoint.md`.

**Protocol revisions (2.1).** `MCPProtocolHandler` decides per request: one carrying modern `_meta` is served statelessly under MCP 2026-07-28 (`server/discover`, `resultType`, `ttlMs` and `cacheScope`, `Mcp-Method` and `Mcp-Name` headers checked against the body); an `initialize` request gets the handshake under 2025-11-25 or earlier. Both return server `instructions`. The server declares only the `tools` capability.

**Stdio helper (for Claude Desktop, and for use while Ephemeris is closed).** `tools/ephemeris-mcp/` — a separate SPM executable bundled into `Ephemeris.app/Contents/Helpers/`, reading the library store directly (read-only SQLite). Its 13 tools are the embedded catalog without `search` and `fetch`, and it is strictly read-only: the former opt-in `add_annotation` write tool, its raw-SQLite write path, and the `EPHEMERIS_MCP_ALLOW_WRITES` env gate were all removed, and the helper package's own test target pins the 13 shared tool names plus the no-writes guarantee. `MCPClientInstaller` does the one-click setup for all three tiles: an NSOpenPanel grant that opens at the real home folder, then a merge of the `ephemeris` entry into the client's config, written atomically with a `.bak` copy of the previous file kept beside it; its hardcoded dev-path fallback for the helper binary is DEBUG-only. For Codex, `CodexConfigEditor` edits the TOML file line by line, replacing only the keys that say how the server is reached and keeping the rest of the file byte for byte; layouts it cannot change safely are refused with a message.

## 8. Persistence and ingest

`LibraryIngestor` (ModelActor) pipeline, idempotent on the log's SHA-256: parse → night RMS in arcsec as the frame-weighted median of per-session RMS (`NightRMS.frameWeightedMedian`, shared with the single-night recommender; handles mixed-pixel-scale logs) → pointing context (circular-median RA with wrap handling, galactic latitude, ±0.5° Messier match) → run recommender, upsert observations → create per-session records → parse and persist GA results. The real source path is stored (not a bare filename) so "open original log" works; `SourceFolderBookmarks` resolves a covering security-scoped bookmark (correct path-prefix matching at component boundaries) or prompts once per new folder. Bulk import matches each log's rig key (from `RigIdentity`: the PHD2 profile name, or the ASIAir guide-train key; a guide focal length outside 0 to 100,000 mm reads as missing, so that log has no rig key) to an existing rig or auto-creates one, enforces the same 500 MB per-file cap as document open, and recreates its ingest `ModelActor` every 25 files to bound memory. Log decoding falls back to Latin-1 when UTF-8 fails (document open, signature check, and bulk import alike). The ModelContainer is created with `LibraryMigrationPlan` (see §2) so schema changes ship as staged migrations. Rig profiles live in the same store: `RigProfileStore` is SwiftData-backed with `RigProfileEntity` as the single owner, and the old JSON sidecar is one-time-imported then parked (see §4). The Settings reset calls `EphemerisLibrary.resetLibraryData()`, which deletes object by object on the main context, so each object is detached and an open Library window's queries drop it.

## 9. PHD2 log format handling

Unchanged from v1 (five-state machine, quote-aware 18/19-column tokenizer, signed W/S durations, AO step overwrite, px/ms heuristic, INFO coalescing, non-monotonic-timestamp repair, `PHD2LogSignature` front gate, 500 MB hard refusal) — plus v2 additions: Guiding Assistant result extraction matches PHD2's real "GA Result" line shapes, session header properties (RA/Dec/hour angle/alt/az/pier side/HFD/exposure/multi-star) are extracted for pointing awareness, and unreadable-but-present fields are counted per session (`GuideSession.malformedFieldCount`, zero on healthy logs) instead of silently dropped, feeding the inspector's damaged-data banner. The 2.0.x point releases added ASIAir handling: `PHD2LogSignature.isBanner` accepts the ASIAir banner (`PHD2 version, Log version 2.5`, with no version number), so those logs classify as `.confirmed` and keep their log version; `SessionHeaderProperties` matches Dec, hour angle, and pier side on their own, because ASIAir omits RA from the pointing line; and `PHD2LogSignature` returns `.asiAirAutorunLog` for the ASIAir's `Autorun_Log_*.txt`, so the open error points to the `PHD2_GuideLog_` file from the same night. The parser and value-model layer are explicitly `nonisolated` (Swift 6 clean).

## 10. Known limitations and rough edges

*Items here are live constraints of the current build. Deferred feature work
lives in `docs/ROADMAP.md`; a few small items appear in both because they are
simultaneously a limitation and planned work.*

*(The June 2026 pre-release hardening pass fixed the earlier list: dead recommender
paths matched against invented log formats, the sourceFilePath clobber, rig-profile
dual-store drift on edit/delete, sandbox-broken "open original log", concurrent
bulk imports, MCP transport divergence (reducer factor, field shapes), contradictory
verdict tiers, midnight-split trend nights, the help book's missing pages and wrong
book ID, MARKETING_VERSION, and the helper's single-arch/no-timestamp signing.
The July 2026 audit pass then fixed: uncached per-render chart analysis (guide
charts and the FFT now render cached decimated models), the stdio helper's write
path (now strictly read-only), the "median RMS" misnomer for the per-night rollup
(now "night RMS"), JSON-sidecar rig profiles (now SwiftData-owned), and embedded
MCP request hardening; it also shipped the first full accessibility pass over
charts, icon buttons, and combined rows. The release-eve pass on 2026-07-31 fixed
the Sparkle sandboxed install and closed the embedded server's no-auth-token gap
with the default-on bearer requirement. The point releases 2.0.1 to 2.0.4 then
fixed ASIAir log import and rig matching, the Library reset crash with the
Library window open, night RMS swamped by short runaways (now a frame-weighted
median), and recommender advice misread from lost-star stretches. 2.1 then
added statistics that follow the chart zoom, panning, and the MCP connection
shared by Claude Code and Codex.)*

- **Sparkle is live** — the EdDSA keypair exists (private key in
  the signing Mac's login Keychain, public key in Info.plist), and the sandboxed
  install works as of 2026-07-31 (`SUEnableInstallerLauncherService` plus the
  `-spks`/`-spki` mach-lookup entitlements; `SUEnableAutomaticChecks` is
  deliberately absent from Info.plist so Sparkle's own consent prompt runs on
  second launch and stores the user's choice). Each release still needs an
  `appcast.xml` asset (see docs/RELEASE.md).
- **Not localized** — ~120 user-facing strings are
  hardcoded English; no String Catalog exists (decision and scheduling: `ROADMAP.md`). Deferred: costs
  nothing while English-only, but budget a mostly mechanical multi-day retrofit
  before any international push.
- **The MCP bearer requirement is user-disableable** — the server stays opt-in,
  loopback-only, and read-only, but a user who turns the token requirement off
  restores the old exposure (any local process can read library summaries).
- **Claude Code and Codex need Ephemeris open.** They read the library through
  the embedded server; only the stdio helper works while the app is closed.
  Regenerating the token, or toggling the requirement, breaks connected
  clients until the user reconnects.
- **UI tests are minimal** (launch smoke test only). The library/import/MCP windows
  have no UI-level coverage; unit coverage is strong (see §11).
- **Predictive PEC (GP) algorithm settings** span multiple header lines, so its
  aggression/min-move aren't attributable to an axis by the header parser.
- **`hourAngleHours` / `pierSide`** calibration-side values still surface only in
  the inspector.
- **100 MB "may take a while" confirmation** still deferred, tracked in `ROADMAP.md` (only the 500 MB
  refusal shipped).
- **Legacy `.appiconset` + `.icon` package dual-maintenance** and the post-CodeSign
  icon copy phase (v1 carryovers).
- **Re-imports re-run the full analysis on dedup hits** — by design (threshold
  changes propagate without re-import), but it means re-importing a big unchanged
  folder pays full parse cost. An analysis-fingerprint skip is the future fix.
- **Nights ingested before 2.0.2 keep the old night RMS** (the quadrature mean)
  until they are re-imported.
- **"RA guide rate may be misconfigured" fires on most nights.** It compares
  each frame's distance from lock against the motion its pulse should produce,
  which isn't a like-for-like measure. Recalibrating or redesigning it is
  tracked in `ROADMAP.md`.
- **A damaged guide row can crash the parse.** `GuideLogParser.parseGuideRow`
  negates W/S durations, and a row holding the minimum integer value with
  direction W overflows. Found by the Codex review of 2.0.4 (not introduced
  there); tracked in `ROADMAP.md`.
- **ASIAir nights don't cluster by target.** ASIAir guide logs have no RA, so
  those nights get no target clustering or Messier match (`ROADMAP.md`).

## 11. Build, run, test

**Build:**
```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Ephemeris.xcodeproj -scheme Ephemeris build
```

**Tests:** `xcodebuild … test`. The unit suite covers: parser + signature + calibration headers (including malformed-field counting), session/aggregate stats, FFT and spectrum-prominence gating, merger, CSV, rig profiles and the SwiftData-backed store, annotations, the recommender engine (single-night and cross-night generators, threshold boundaries, the forum-triage observers), observation pair merging, chart decimation and range lookup (`GuideChartData`), the chart viewport (`ChartViewportTests`), statistics over a time range, the embedded MCP server (request hardening, malformed input, bearer-token auth, the search/fetch pair, the stateless protocol in `MCPStatelessProtocolTests`, and the client config writers in `MCPClientConfigTests`), library ingest idempotency, the ASIAir log format and rig keys (`ASIAirFormatTests`, including an end-to-end bulk import of synthetic ASIAir nights), night RMS (`NightRMSTests`), lost-star detection (`LostStarTests`), the Library reset (`LibraryResetTests`), and a corpus-validation pass that parses every bundled real log and asserts the recommender fires (skips gracefully when the corpus folder is absent). The stdio helper package has its own test target (`tools/ephemeris-mcp/Tests/`) pinning the tool names it shares with the embedded server and the read-only guarantee.

**Sample data:** `EphemerisTests/Fixtures/` small fixture log; corpus tests look for an optional local folder of real logs (not committed).

## 12. File map (compact)

```
Ephemeris/
  Parser/          GuideLogParser, HeaderParser, CalibrationHeaderParser,
                   InfoCoalescer, NonMonotonicFix, PHD2LogSignature
  Model/           GuideLog, GuideSession, Calibration, RigProfile, RigProfileStore,
                   RigIdentity,
                   MountClass, GuideConfiguration, ImagingScale, RecommenderObservation,
                   Annotation, SubQualityVerdict, SourceAuthority, PHD2Tool, PHD2Algorithm
  Stats/           SessionStats(+Calculator), LogAggregateStats, FrequencyAnalyzer,
                   GuideSessionMerger, CSVExporter, NightRMS, LostStar
  Recommender/     RecommenderEngine, SingleNightContext, CrossNightContext,
                   StarShapePredictor, TargetClustering, Astronomy,
                   SessionHeaderProperties, HelpTopic, ObservationPairMerger
    Generators/    PHD2CanonGenerators (8), HeuristicGenerators (2),
                   GapAnalysisObservers (11), CrossNightGenerators (4),
                   LostStarObserver
  Persistence/     EphemerisLibrary, SchemaV1 (7 @Model entities),
                   LibraryMigrationPlan, LibraryIngestor,
                   LibraryBulkImporter, ImportCoordinator, SourceFolderBookmarks,
                   GAResultParser, ForumPostExporter, CoreSpotlightIndexer,
                   MCPClientInstaller
  MCPServer/       MCPEmbeddedServer, MCPConnectionHandler, MCPProtocolHandler,
                   MCPJSONRPC, MCPTools, MCPToolsDetail, MCPHelpSummaries
  AppIntents/      EphemerisAppIntents (OpenMostRecentLog, ShowRecentTrends,
                   EphemerisRigEntity), MostRecentLogResolver, AppShortcutBridge
  Document/        GuideLogDocument
  Views/           ContentView, EphemerisApp, LibraryWindow, TrendChartView,
                   PHD2HygieneStrip, NightVerdict, ObservationCard, AnnotationSheet,
                   SubQualityPicker, ImagingScaleVerdictChip, LibraryImportSheet,
                   LibraryDiscoveryTip, RigProfilesWindow, RigProfileEditorView,
                   RigProfileConfigureSheet, MCPServerWindow, SettingsWindow,
                   ForumExportSheet, GuideChartData (cached decimated chart models),
                   ChartViewport, ChartPanControls, ChartPalette,
                   + the v1 chart/inspector/export views

tools/ephemeris-mcp/   SPM stdio MCP helper (bundled into Contents/Helpers/);
                       Tests/ = catalog-parity + read-only-guarantee tests

docs/
  PROJECT_STATE.md                   This file — current state of the app
  ROADMAP.md                         Decided-but-deferred future work (the only
                                     forward-looking doc; delete items as they ship)
  RELEASE.md                         Release checklist (Sparkle, notarize, appcast)
  CODE_PROVENANCE.md                 GPL lineage analysis vs phdlogview (permanent)
  chatgpt-connector.md               Connecting Codex (no tunnel) and ordinary
                                     ChatGPT chats (tunnel + bearer token)
  ephemeris-2.0-design-document.md   The v2 design this build followed (historical,
                                     all phases shipped)
  observation-gap-analysis.md        Signature → PHD2-lever coverage map (all v2
                                     gaps closed; debug-log rows deferred)
  decisions/                         Dated decision records
  archive/                           Point-in-time reports, all findings resolved
                                     (April ultrareview, July 2026 code audit)

EphemerisTests/    Unit tests (parser + malformed fields, stats, recommender,
                   cross-night, pair merging, chart decimation, chart viewport,
                   embedded MCP,
                   ingest, rig profiles, annotations, corpus validation,
                   ASIAir format, night RMS, lost star, Library reset)
EphemerisUITests/  Launch smoke test

README.md / LICENSE.txt (root)
```
