# AGENTS.md

Context and operational guidelines for agentic development on **agy-usage-stats**.

## Architecture & Performance Decisions

1. **Kernel File Watching (`AgyFileWatcher`)**:
   - Never poll the filesystem by traversing `conversations/*.db` files (doing so previously pegged CPU at 90.4% across 500+ databases).
   - Use macOS kernel kqueue event monitors (`DispatchSource.makeFileSystemObjectSource`) on both consumer (`~/.gemini/antigravity-cli`) and GCP (`~/.agy-gcp-home/.gemini/antigravity-cli`) `history.jsonl` and `conversations/` directories (`gcpConvDirSource`) with a 0.25s `scheduleCheckFile()` storm-coalescing debounce before `currentSignature()`, a 0.3s callback debounce, and a 15s fallback timer.

2. **Stats In-Memory & Persistent Binary Disk Caching (`AgyStatsService`)**:
   - A top-level signature cache check (`statsCache`) sits at the very entrance of `loadStats(cliDir:)`.
   - Keyed on both consumer and GCP paths: `(settings, startOfToday, histMod, histSize, convDirMod, gcpHistoryModDate, gcpHistorySize, gcpConversationsDirModDate)`.
   - Returns in `< 1ms` on warm loads without re-parsing SQLite databases or JSON files.
   - A compact little-endian binary disk cache with an interned string table (`~/Library/Caches/com.sameerbajaj.agy-usage-stats/parse-cache-v4.bin`, 3s save debounce, legacy `parse-cache-v3.plist` cleanup, disabled under XCTest) persists parsed `conversationCache`, `logFileCache`, `modelLogFileCache`, and `gcpConsumerLogCache` across app launches.
   - `scanDirectory` runs a single bulk pass reused by both `directoryContentSignature` and `loadConversationsAndToolStats`; `loadHistory` performs incremental tail reads when inode matches and file size grows; `resolveActiveConsumerEmail` short-circuits on unchanged `antigravity-oauth-token` before touching logs; `loadStats` parallelizes independent I/O with `async let`, uses `O(Q log G)` binary-search query-to-generation matching, caches historical conversation aggregations (`convAggCache`) outside the rolling 7d window, uses POSIX `localtime_r` day/month keys, and memoizes `cleanAndMapModelName`.
   - `AgyQuotaService` serves `defaultStore` persisted quotas and peak AI credits directly from in-memory dictionaries, exposes `persistedQuotaVersion` for O(1) cache invalidation in `AgyStatsViewModel`, and `OverviewTabView` extracts `TimeframeSwitcherView`, `DailySpendChartView`, `GeminiWebTimeframeSwitcherView`, and `GeminiWebSpendChartView` with local `@State` hover so hovering never triggers full `RenderSnapshot` recomputation.
   - `AgyQuotaBucket` pre-parses `resetTime` once in `init` using a fast ASCII RFC3339 parser (`timegm`) with `ISO8601DateFormatter` fallback.
   - **Default `@MainActor` Isolation & Async `NSLock` Invariant**: The Xcode target enables `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (Xcode 26 / Swift 6.2). All background services (`nonisolated public enum AgyStatsService`) and pure data models (`AgyModels.swift`) MUST be explicitly marked `nonisolated` so SQLite/log/protobuf ingestion never hops onto `@MainActor`. Never call `NSLock.lock()`/`unlock()` directly inside `async` functions (`AgyQuotaService.fetchQuota`, `AgyStatsService.loadStats`); always use synchronous `withLock { ... }` helpers and run `normalizedForCurrentTime()` / `UserDefaults.set` outside locks so Swift cannot insert a `_swift_task_switch` between lock and unlock.

3. **Quota Service Optimization (`AgyQuotaService`)**:
   - Do NOT run slow `/bin/ps` table scans.
   - Use direct listening socket lookups via `lsof -nP -iTCP -sTCP:LISTEN -c agy -a`.
   - Prioritize FD `10u` Connect protocol ports to hit the target API immediately.
   - Use shared `URLSession` with 0.5s connection timeouts and parallel port probing.
   - Maintain `lastActivePort` across cache clears and cache responses for 30s (15s for nil).
   - **CSRF Token Header**: AGY language servers mandate `x-codeium-csrf-token`. Resolved via `ANTIGRAVITY_CSRF_TOKEN` or `~/.gemini/antigravity-cli/csrf_token`.
    - **Subscription Priority over GCP Direct Billing**: Subscription quotas always take precedence in the menu bar and icon. When multiple sessions are open, `AgyQuotaService` requires non-empty quota groups (`!info.groups.isEmpty`) to declare a port winner, preventing empty direct-GCP sessions from masking subscription limits. GCP project context remains visible in the popover header and Cost tab.

4. **Multi-Session Dynamic Model Tracking & Depletion Awareness**:
   - `getActiveGroup()` in `AgyStatsViewModel` dynamically tracks recent query activity across all active terminals and workspaces (`stats.recentQueries`).
   - When multiple models are queried across different concurrent sessions (e.g. Sonnet configured in `settings.json` or one terminal, but Gemini actively running in others), the app automatically selects the model that is **actively getting depleted** (the lowest remaining quota fraction).
   - Provides `IconModelSelection.mostDepleted` in addition to `.active` to allow explicitly locking the menu bar icon to whichever quota group is closest to its limit.
   - Dynamic `activeModelDisplayName` surfaces the actual active query model in the UI rather than statically displaying the `settings.json` model.
   - Menu bar item features native macOS hover tooltip (`.help`) detailing active model, Gemini/Claude percentages, and queries today.

5. **SwiftUI View Performance**:
   - Always use `LazyVStack` inside `ScrollView` for lists with hundreds/thousands of entries (`HistoryTabView`, `WorkspacesTabView`).
   - Never instantiate `DateFormatter`, `ISO8601DateFormatter`, or `RelativeDateTimeFormatter` inside view bodies or row structs; declare them as static singletons.
   - Cache dynamic CoreGraphics drawing results (`NSImage`) by key for menu bar icons.
   - Precompute and memoize expensive aggregations in views (e.g., `CostTabView`).

6. **Model Catalog & Frontier Pricing Engine**:
   - **Consumer vs. GCP Vertex `'us'` Multiplier**: Consumer API-equivalent stats use `1.0x` base SKU rates (`ModelCostInfo.knownModels`). All GCP direct-billed usage (`isGcp`) applies `ModelCostInfo.gcpRegionalMultiplier` (`1.10x` Vertex AI `'us'` regional multiplier) consistently across `gcpTotalCost`, `gcpTodayCost`, `gcpWeeklyCost`, `gcpSpendEntries`, daily/monthly GCP buckets, and per-model GCP breakdowns without double-multiplying.
   - **Gemini 4 Neon & Orchestrator (Neon)**: Base rates $3.00 / MTok input, $15.00 / MTok output (including thinking tokens), and $0.15 / MTok cached input (GCP 1.10x: $3.30 / $16.50 / $0.165). Tiers mapped across `Low`, `Medium`, `High`, and `XHigh` (`MODEL_PLACEHOLDER_M532`–`M535`, `M537`).
   - **Gemini 4 Helium**: Base rates $1.50 / MTok input, $7.50 / MTok output (including thinking tokens), and $0.075 / MTok cached input (GCP 1.10x: $1.65 / $8.25 / $0.0825). Tiers mapped across `Minimal`, `Low`, `Medium`, `High`, and `XHigh`; live `GetUserStatus` verified `MODEL_PLACEHOLDER_M556` (High), `M557` (Medium), `M558` (Low), `M559` (XHigh) / enum `1556`–`1559` (plus `M427` Carbon High, `M438` Carbon Low, `M667` Orchestrator (Carbon)).
   - **Gemini 4 Hydrogen**: Base rates $1.50 / MTok input, $7.50 / MTok output (including thinking tokens), and $0.075 / MTok cached input (GCP 1.10x: $1.65 / $8.25 / $0.0825). Tiers mapped across `Low`, `Medium`, `High`, and `XHigh` (`MODEL_PLACEHOLDER_M525`–`M528`, `M461`, `M462`); parser recognizes `hydrogen`, `gemini-4-hydrogen`, and `gemini hydrogen`.
   - **Claude 5.5 Placeholders**: `MODEL_PLACEHOLDER_M400`–`M402` map to `Claude Opus 5.5` (Low/Medium/High) and `M403`–`M405` map to `Claude Sonnet 5.5` (Low/Medium/High), verified against live `GetUserStatus` and SQLite `gen_metadata`.
   - **Gemini 4 Carbon & Orchestrator (Carbon)**: Base rates $4.00 / MTok input, $20.00 / MTok output, and $0.20 / MTok cached input across all Oct-Nov 2026+ sessions (GCP 1.10x: $4.40 / $22.00 / $0.22). Tiers mapped across `Low`, `Medium`, and `High`, plus `Orchestrator (Carbon)`. Pattern mapping in [`AgyStatsService.cleanAndMapModelName`](file:///Users/sameerbajaj/PARA/Projects/dev/agy-usage-stats/agy-usage-stats/Services/AgyStatsService.swift) matches `carbon`, `gemini-4-carbon`, `gemini-carbon`, and `orchestrator (carbon)`.
   - **Gemini 4 Argon**: Base rates $4.00 / MTok input, $20.00 / MTok output, and $0.20 / MTok cached input (GCP 1.10x: $4.40 / $22.00 / $0.22). Tiers mapped across `Low`, `Medium`, and `High`. Pattern mapping in [`AgyStatsService.cleanAndMapModelName`](file:///Users/sameerbajaj/PARA/Projects/dev/agy-usage-stats/agy-usage-stats/Services/AgyStatsService.swift) matches `argon`, `gemini-4-argon`, and `gemini-argon`.
   - **Gemini 3.7 / 3.8 Flash & Flash Lite**: Gemini 3.7 Flash, 3.8 Flash, and 3.8 Flash Cyber base rates are $1.50 / MTok input, $7.50 / MTok output, and $0.15 / MTok cached input (GCP 1.10x: $1.65 / $8.25 / $0.165). Gemini 3.5 Flash Lite base rates are $0.30 / $2.50 / $0.03 (GCP 1.10x: $0.33 / $2.75 / $0.033).
   - **Claude Sonnet 5.5**: $2.00 / MTok input, $10.00 / MTok output, and $0.10 / MTok cached input across `Low`, `Medium`, and `High` effort tiers.
   - **Claude Opus 5.5**: $4.00 / MTok input, $20.00 / MTok output, and $0.20 / MTok cached input across `Low`, `Medium`, and `High` effort tiers.
   - **Historical Backwards Compatibility**: Retains `Claude Sonnet 4.6 (Thinking)` and `Claude Opus 4.6 (Thinking)` for earlier sessions; date validity enforcement cleanly falls back pre-Sep 2026 runs.
   - **Quota Group & UI Synergy**: [`AgyStatsViewModel`](file:///Users/sameerbajaj/PARA/Projects/dev/agy-usage-stats/agy-usage-stats/ViewModels/AgyStatsViewModel.swift) seamlessly binds `carbon`/`argon` queries to Gemini quota groups and `sonnet`/`opus` to Claude & GPT quota groups.

7. **UI Information Architecture & Visual Design Invariants**:
   - **Option B Account-First Top Tabs + Header Gear Icon**: `MenuBarPopover` (`380×540`) places a `24×24` Refresh button and Settings Gear toggle (`PopoverTab.usage` / `.settings`) directly in the top-right header, with a `← Back` bar in `SettingsTabView`—no stacked 2-button `tabPicker` bar. Inactive subscription accounts can be toggled off cleanly (`hiddenConsumerEmails`, persisted via `agy_hiddenConsumerEmails`) from Settings or right-click/Hide in Overview without losing their record; `showAllAccountTab` (`agy_showAllAccountTab`) lets users optionally hide the combined `All` tab.
   - **Hairline-Divided Panels, Full-Width Quota Rows, Pacing Arrows & Unstarted Reset-Timer Detection**: `OverviewTabView` uses flat `.themedCardStyle` panels with `1px` `theme.divider` hairlines (no nested cards-in-cards, zero unicode emoji—SF Symbols only), stacking each model quota group full-width with spacious `5-Hour` / `Weekly` rows (label, `6pt` health bar with steady-pace `▼` marker tick via `QuotaPacing`, smart decimal `%`, reset countdown, and a concise pacing/daily-or-hourly budget caption). `AgyQuotaBucket.isWindowTimerIdle()` + `AgyQuotaService.annotateTimerStates()` detect unstarted/floating reset clocks (suppressing pacing markers) and render `"Not started"` with a one-line `"send \"hi\" in agy to start the clock"` footer when a weekly bucket is idle.
   - **Clean 3-Tab Settings (`SettingsTabView`)**: Organized into 3 pinned sub-tabs (**Menu Bar** · **Accounts** · **General**) with consistent Title Case controls, flat hairline-divided `.themedCardStyle` panels, a pinned **Live Menu Bar Preview** at the top of the **Menu Bar** tab, and collapsible inline disclosure for per-account usage/credit pools and Muse session cookies.

8. **Multi-Box Ingestion & Account-First Tab Partitioning**:
   - **Dual Data Ingestion**: Concurrently monitors and ingests usage and queries from both `~/.gemini/antigravity-cli` (Consumer Subscription box) and `~/.agy-gcp-home/.gemini/antigravity-cli` (Google Cloud Platform $300 credit box via `agy-gcp`).
   - **Smart Account Tabs (`AccountTabItem`)**: `AgyStatsViewModel.primaryAccountTabs` partitions `subscriptionAccountSummaries` into primary accounts (active or historical usage `> $0.005` / `> 0` queries / used quota, capped at top 3), appends `.gcp` and `.all`, and places remaining inactive `$0.00` accounts in `overflowUnusedSubscriptions` (`+N` chip). Unique tiers label as `"Ultra"` / `"Pro"`; colliding or missing tiers disambiguate via short email handles (`<= 9` chars). Persists via `@AppStorage("agy_selectedAccountTabId")` (`"auto"` defaults to active subscription).
   - **GCP Credit Card & Timestamp-Anchored Baseline Remaining Credit**: When `GCP` or `All` is selected, renders GCP Cloud Spend and Credit Pool progress (`gcpCreditPool > 0`). Setting `gcpCreditPool` snapshots `gcpCreditBaselineTimestamp` (guarded by `abs(gcpCreditPool - oldValue) > 0.001`), and `gcpCostSinceBaseline` sums `gcpSpendEntries` with `timestamp > gcpCreditBaselineTimestamp` (with `reconcileGcpBaseline` self-healing). Zero renders unlimited spend tracking.
   - **Unified CoreGraphics Menu Bar Canvas (`AgyMenuBarRenderer`)**: The entire menu bar status item (circle ring gauge + remaining percentage + optional spend badge) is rendered inside a single cohesive `NSImage` (`makeAntigravityImage`). Never append external SwiftUI `Text` or 3D emoji (`☁️`) next to the icon.
   - **Zero Model Prefixes (`34%`, Never `G: 34%`)**: Regardless of which model is tracked (`Active`, `Most Depleted`, `Gemini`, `Gemini 4 Carbon`, `Gemini 4 Argon`, `Claude`), the menu bar always renders a clean remaining percentage (`34%`) without `G:`, `C:`, or `A:` prefixes.
   - **Decoupled Circle Ring & Percentage Number**: Users can independently configure the **Percentage Number** (`iconQuotaLimitTarget`: `5-Hour Limit`, `Weekly Limit`, `Auto`) and the **Circle Ring Gauge** (`iconCircleFillMetric`: `Weekly Limit`, `5-Hour Limit`, `Match Percentage`)—e.g., showing the Weekly limit on the circle ring and the 5-Hour limit as the percentage number.
   - **Health Color-Coded Number & Ring Gauge**: Both the percentage number and circle ring gauge are independently color-coded using a 3-tier health status: Healthy (>50%: Emerald Green `0.15, 0.85, 0.55`), Warning (20%–50%: Amber/Orange `1.0, 0.60, 0.15`), and Low (≤20%: Ruby Red `1.0, 0.35, 0.35`). Because the Percentage Number and Circle Ring Gauge metrics are decoupled, their colors independently reflect their respective quota fractions (e.g. Red 15% number with a Green 85% ring). Applies across all model selections (Active, Most Depleted, Gemini, Carbon, Argon, Claude).
   - **Crisp Spend Badge & Live Settings Preview**: `showMenuBarSpend` toggles a canvas-rendered spend badge (`MenuBarSpendSource`: `GCP Cloud Spend (Today)`, `Today's API Spend (All)`, `GCP Cloud Spend (Total)`) separated by a subtle 1px vertical divider and monochrome SF Symbol (`cloud.fill` or `dollarsign`) on the exact same 11pt bold rounded monospaced baseline. `SettingsTabView` includes a live **Menu Bar Preview** pill at the top.
   - **Hermetic Unit Tests & UserDefaults Isolation**: `AgyStatsViewModel` accepts dependency-injected `UserDefaults` (`init(userDefaults:)`). All unit tests must use isolated ephemeral suites (`UserDefaults(suiteName: "test-suite-\(UUID().uuidString)")`) via `makeIsolatedViewModel()` so tests never mutate or wipe live user preferences (`agy_gcpCreditPool`, active model, limits) during release builds.
   - **Production App Integrity Invariant**: Never leave an ad-hoc Xcode DerivedData build running on Sam's machine, and **never copy raw DerivedData builds into `/Applications/agy-usage-stats.app`**. Never use local builds to publish releases.
     - *Why*: Ad-hoc DerivedData builds have `CFBundleShortVersionString = 1.1.0`. The official GitHub rolling release is tagged with CI build sequences (e.g., `1.1.85`). When an ad-hoc or unstamped build is placed in `/Applications/agy-usage-stats.app`, `UpdateChecker.swift` would flag "New build available" in an infinite loop.
     - *Proper Release Protocol*: Use `scripts/deploy_release.sh -m "<message>"`. This runs hermetic unit tests, commits, pushes to `main`, waits for GitHub Actions to build the official DMG and update the rolling `latest` release, downloads the signed/official release, terminates any running processes, installs into `/Applications/agy-usage-stats.app`, records release metadata in UserDefaults, and verifies the running binary path and version.
     - *CI & Anti-Loop Safeguards*:
       1. `.github/workflows/release-dmg.yml` guards against recursive execution on rolling `latest` releases (`if: github.event_name != 'release' || (github.event.release.tag_name != 'latest' && startsWith(github.event.release.tag_name, 'v'))`), preventing duplicate runs from clobbering the DMG with `MARKETING_VERSION=latest`.
       2. `scripts/build-dmg.sh` sanitizes `MARKETING_VERSION` so it can never stamp the literal string `"latest"` into `Info.plist`.
       3. `UpdateChecker.swift` guards `isNewer` against non-numeric strings, checks `lastInstalledRollingTimestamp` ceiling even when semantic release names exist, and `SelfUpdater.swift` persists metadata immediately upon bundle replacement.

6. **Single-Instance & Test-Host Suppression Invariant**:
   - **Zero Test Host Status Items**: Whenever `xcodebuild test` runs, Xcode launches `agy-usage-stats.app` as a test runner host. `agy_usage_statsApp` binds `MenuBarExtra(isInserted: .constant(!isRunningTests))` so the test host NEVER creates a status item in the macOS menu bar during automated tests.
   - **NSRunningApplication Mutex**: `agy_usage_statsApp.init()` enforces strict single-instance execution via `NSRunningApplication.runningApplications(withBundleIdentifier:)`. If another non-terminated instance is already running with a different PID, duplicate launches immediately `exit(0)` to prevent duplicate or ghost status items in the menu bar.
   - **Release Deployment Cleanup**: [`deploy_release.sh`](file:///Users/sameerbajaj/PARA/Projects/dev/agy-usage-stats/scripts/deploy_release.sh) terminates all prior instances via `killall -9 agy-usage-stats` and explicitly targets `platform=macOS,arch=arm64` to avoid dual-architecture test runners.

9. **Sticky Consumer Subscription Quota, Dual-Box Isolation & Battery-Balanced Polling**:
   - **Persistent Consumer Subscription Quota (`AgyQuotaService`)**: Last verified non-empty Consumer Subscription `AgyQuotaInfo` is stored in `lastKnownSubscriptionQuota` and persisted to `UserDefaults` (`agy.lastKnownSubscriptionQuota`). `clearCache()` invalidates only the in-memory freshness TTL (`cachedQuota = nil`), never erasing the persisted fallback. When no live Consumer `agy` session is running or probes time out, `fetchQuota()` returns `lastKnownSubscriptionQuota?.normalizedForCurrentTime()`, which automatically promotes any bucket whose `resetTime <= now` to `1.0` (100% available) so the menu bar never drops to `"No active quota sessions detected"`.
   - **Dual-Box Process & Menu Bar Isolation**: `detectAgyPorts()` uses a 5s TTL cache and a single batched `ps -E` query to exclude `.agy-gcp-home` processes (`agy-gcp`). `AgyStatsViewModel.activeModelDisplayName` filters `recentQueries` strictly to Consumer queries (`!$0.isGcp`) so `agy-gcp` activity never hijacks the menu bar model or subscription display while still tracking GCP costs in the GCP Credit section.
   - **Battery-Balanced Adaptive Polling & APFS Bulk Scan**: `AgyStatsViewModel` coalesces background polling into a single adaptive timer with `tolerance = 5.0` (15s interval within 120s of query/file activity, backing off to 60s when idle) and immediately transitions from 60s to 15s on `AgyFileWatcher` events. `AgyFileWatcher` uses kqueue vnode watchers (300ms debounce) with a 15s fallback timer (`leeway: .seconds(3)`), and `AgyStatsService.directoryContentSignature` uses `FileManager.contentsOfDirectory` (`getattrlistbulk`) to avoid per-file `stat` loops.

10. **Multi-Subscription Account Detection**:
   - `AgyStatsService.resolveActiveConsumerEmail` resolves the active consumer subscription email from `antigravity-oauth-token` or the 256KB tail of `cli.log` / 3 newest `cli-*.log` files (any valid email domain), and `loadAuthTransitions` tracks all mid-session `/login` transitions.
   - `AgyQuotaService` sorts candidate ports newest-process-first via `parsePsElapsedSeconds` (`/bin/ps -E -o pid=,etime=,command=`), disambiguates multi-session ports against `expectedEmail`, invalidates stale `lastActivePort` on mismatch, and isolates offline fallbacks in `agy.persistedQuotasByEmail` so Account A never leaks onto Account B.
   - `AgyFileWatcher` watches `<cliDir>/log`, `cli.log` target, and `antigravity-oauth-token` via kqueue so `/login` refreshes `AgyStatsViewModel.activeConsumerEmail` and the UI within `<500ms`.
   - `SettingsTabView` & `OverviewTabView` surface per-account credit/usage differentiation (`SubscriptionAccountSummary`, `GOOGLE_ONE_AI` peak-delta credits, per-account credit pools, and single-email Subscription pill filtering with cached snapshots).

11. **Muse (`muse.ai`) Tracking & Optional GCP Toggle**:
   - `MuseQuotaService` (`nonisolated`, zero locks across `await`) fetches Meta Muse weekly usage, exact `resetsAt` timestamp, plan tier, renewal date, and non-expiring additional/top-up tokens via `POST https://muse.ai/` (`fetchSubscriptionAction` Next.js Server Action) using `Sec-Fetch-*` + `Accept: text/x-component` headers and React Flight row parsing.
   - Caches the `Next-Action` ID in `UserDefaults` (`agy_museActionId`) and automatically rediscovers it on any non-auth error or unparseable Flight response (400/404/405/409/422/500/parse failure) via tail-first concurrent streaming across all `/_next/static/(immutable/)?chunks/*.js` bundles (no 96-chunk or 8MB RAM cap), graph-guided lazy chunk traversal (`.A(id).then(...)` + `await x.A(id)`), and secondary route fallbacks (`/subscriptions`, `/settings`) without sending cookies to static chunks.
   - Resolves browser session cookies automatically off-main-thread via `agentcookie cookies --domain muse.ai --store <store> --json` with strict RFC 6265 domain/path scoping (`muse.ai`/`.muse.ai` only, rejecting `auth.muse.ai`), multi-store failover across valid `hatch_sess` profiles, 30-min in-memory cache with 1x auto-refresh on auth/error, or an optional manual `Cookie:` header override in Settings.
   - Independently toggleable via `showMuseTracking`, `showMuseInMenuBar`, `menuBarLayoutStyle` (`Compact Stacked` 2-row configurable micro-bars + pace ticks + `%` / `Bar + % + Time` / `% Only`, `Bars Only` ~22pt CodexBar-width dual bars, or `Classic Rings` with crisp 2-arch Muse `m` ring), `compactTopSlot`/`compactBottomSlot` (symmetric `MenuBarSlotSource` with `MenuBarBarPreset` quick presets and smart `5h`/`7d` dual-AGY row badges), `showMenuBarPaceIndicator`, `colorMenuBarByPacing`, and `showGcpTab`.

12. **Gemini Web Reset-Safe Ledger & Daily/Weekly Spend Trends**:
   - `GeminiWebCostLedger` adds backward-compatible `lastKnownWeeklyLimit`, `lastKnownFiveHourLimit`, and `sameDayFloorByDayKey` (explicit `init(from:)` preserves existing `agy_geminiWebCostLedger` JSON). Guards against 100% exhaustion drops, pool capacity resizes (e.g., 48.4k -> 19.2k GXU), and mid-day 5h window resets (persisted same-day floor; `resetGeminiWebCostLedger()` passes `recordSameDayFloor: false`).
   - `OverviewTabView` (`geminiWebCostEstimatorCard`) provides `Today` / `3d` / `Since Reset` / `7d` (default) / `30d` / `All` timeframe switching (`@AppStorage("agy_geminiWebTimeframe")`) with zero-filled interactive daily trend bars (`GeminiWebSpendChartView`) that dynamically recalculate USD from the active `$/1k GXU` calibration rate.

## Release & Deployment Workflow

To publish updates and install the official build without triggering update banners:
```bash
./scripts/deploy_release.sh -m "feat(scope): description"
```
Options:
- Default: runs unit tests, commits & pushes to `main`, monitors GitHub Actions CI, downloads official DMG, and installs into `/Applications`.
- `--install-latest`: skips building and installs the current GitHub `latest` release DMG into `/Applications`.
- Note: `--local-publish` is strictly disallowed to prevent local unstamped builds. All production releases must go through GitHub Actions CI.

## Testing Guidelines

- Run unit tests with:
  ```bash
  xcodebuild test -project agy-usage-stats.xcodeproj -scheme agy-usage-stats -destination 'platform=macOS' -only-testing:agy-usage-statsTests CODE_SIGN_IDENTITY="-"
  ```
- **Do not run the full UI test suite (`agy_usage_statsUITests`) for routine validation** unless specifically benchmarking launch performance or visual UI regressions. UI tests repeatedly launch the app 7+ times, toggle macOS light/dark appearance, and take ~2 minutes.
- `agy_usage_statsTests` uses Swift Testing (`import Testing`) with fast, deterministic fixture-only tests that do not hit live network ports or scan disk histories. It is annotated with `@Suite(.serialized)`.


