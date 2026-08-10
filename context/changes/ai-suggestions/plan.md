# S-11: OpenRouter AI Suggestions — Implementation Plan

## Overview

Add AI-powered attraction suggestions to the trip timeline. User taps "Suggest" on a day → app sends trip context (destination, dates, pace, existing attractions) to OpenRouter API → receives structured recommendations with AI-estimated visit durations → user picks which to add. Also includes "Recalculate day" to AI-optimize the order of existing attractions considering travel times.

This is the app's first direct HTTP integration. The pattern follows `PlacesService` (singleton + test seam + subclass fake).

## Current State Analysis

**What exists:**
- `PlacesService` (`lib/services/places_service.dart`) — the only external-API integration, wrapping native Places SDK (not HTTP). Singleton pattern with `getPlacesService()`/`setTestPlacesService()`/`clearTestPlacesService()` and a `@visibleForTesting` seam.
- `TripDetailScreen` (`lib/screens/trip_detail_screen.dart`, 905 lines) — displays per-day timeline via `_DaySection` cards. Header block at `_buildTimeline:319-359` shows destination/dates/pace. FAB at `:291-294` opens `_AddAttractionDialog`. Empty state at `:298-312`.
- `AttractionDao.createAttraction` (`lib/database/daos/attraction_dao.dart:14-36`) — takes name, durationMin, category, priority, position, lat/lng, placeName. Creates with `position: existing.length` pattern.
- `TimelineService.computeTimeline` (`lib/services/timeline_service.dart:15-102`) — pure function, returns `List<TimelineDay>` with per-day `totalMin`, `intensity`, and `overstuffed` flags.
- `PaceConfig` (`lib/services/pace_config.dart:65-76`) — `wakingMinutes` computed from `(sleepHour - wakeHour) * 60`. Intensive: 960min, Relaxing: 600min.
- `TimelineDay.intensity` (`lib/models/timeline_day.dart:61`) — `DayIntensity.low` means free time available for suggestions.
- Schema v7, no `http` package in pubspec.yaml (transitive only), no `dart:convert` usage in `lib/`.

**What's missing:**
- Any HTTP client in the app
- JSON parsing/repair logic
- OpenRouter API integration
- AI suggestion UI (button, results panel, add flow)
- Day recalculation logic
- `description` field on Attraction
- API key management for a second external service

**Constraints:**
- Free tier models may train on prompts → no precise GPS coordinates in AI context
- Only `gpt-oss-20b:free` has native strict JSON schema → must parse-and-repair in Dart
- 50 req/day free limit (1,000/day with $10 one-time top-up)
- No mock packages in the project — all fakes are hand-rolled subclass overrides
- Timeline engine must not change (per PRD guardrail)

## Desired End State

User opens a trip with at least one day of attractions → sees a "Suggest" button in the day section header → taps it → sees a loading indicator → gets a dialog with AI-recommended attractions (name, category, AI-estimated duration, reason, price tier) → selects which to add → attractions appear in the day plan with coordinates resolved via Places API.

User also sees a "Recalculate" button per-day → taps it → AI reorders existing attractions in that day for optimal travel time → timeline updates.

When API calls fail (network, rate limit, bad response), user sees an informative dialog explaining what went wrong and what to do next.

### Key Decisions (from planning session):

| Decision | Choice | Why |
|---|---|---|
| API key strategy | CI-injected via `--dart-define=OPENROUTER_API_KEY` | Zero user friction, matches Maps key pattern |
| Suggestion scope | Per-day only | Fills specific gaps in the timeline |
| Recalculate day | AI reorders existing attractions only | Low risk — doesn't invent new data |
| Description field | AI-generated only, not user-editable | Keeps UX simple, AI provides the value |
| AI durations | Only for new suggestions | Doesn't overwrite user-set durations |
| Suggestion count | Dynamic — fill free time | Contextual — won't suggest more than fits |
| Location detail in prompt | City + district/area context | Balances privacy with recommendation quality |
| Language | English prompts + output | Best AI quality |
| Streaming | Non-streaming (batch) | Simpler implementation, sufficient for suggestion UX |
| Coordinates | AI returns place name → resolve via Places API | No AI-hallucinated coordinates, uses existing Places SDK |
| Error UX | Informative error dialog | User understands what happened and what to do |
| UI placement | Per-day section button + header fallback for empty trips | Contextual + covers edge cases |

## What We're NOT Doing

- **NOT** implementing a backend proxy for API key — stays local-first
- **NOT** adding a user-supplied API key field in Settings (deferred)
- **NOT** streaming/SSE — batch only for MVP
- **NOT** AI-generated coordinates directly — always resolve via Places API
- **NOT** per-trip suggestions — per-day only
- **NOT** AI estimation of existing attraction durations
- **NOT** Polish-language prompts (English for best model quality)
- **NOT** changing the timeline engine algorithm

## Implementation Approach

Follow the `PlacesService` pattern exactly: instance class with constructor injection → module-level singleton getter → `@visibleForTesting` seam → test subclass fakes. New files: `lib/services/open_router_service.dart` (~150 lines), `lib/widgets/ai_suggestions_dialog.dart` (~250 lines). Modifications: `lib/screens/trip_detail_screen.dart` (add suggest/recalculate buttons), `lib/database/tables.dart` + `app_database.dart` + DAOs (description column), `pubspec.yaml` (http dependency).

Phases are ordered by dependency: service before UI, database before description rendering.

## Critical Implementation Details

- **JSON repair required**: Only 1 of 3 free models supports native strict JSON schema. The Dart parser must handle markdown-fenced JSON (` ```json ... ``` `), stray text around the JSON block, invalid category values (map to `other`), and missing required fields (drop the entry). This is the highest-risk component — test with real model outputs, not just hand-crafted JSON.
- **Privacy in prompt building**: The prompt builder must NEVER include `Attraction.latitude`/`Attraction.longitude` values. Use only `trip.destination` (city name) and attraction names/categories. The `placeName` field is safe to include (it's a Google Places name, not a coordinate).
- **`wakingMinutes` for free-time calculation**: `PaceConfig.wakingMinutes` is computed in a const initializer — `(sleepHour - wakeHour) * 60`. Free time per day = `wakingMinutes - day.totalMin`. Only suggest for days where free time ≥ 60 minutes (less than that is noise).

## Phase 1: OpenRouterService + HTTP Infrastructure

### Overview

Create the core AI service: HTTP client, API key management, prompt builder, response parser with JSON repair, model fallback handling. This phase establishes the foundation that Phases 3-4 build on.

### Changes Required:

#### 1.1: Add `http` as direct dependency

**File**: `pubspec.yaml`

**Intent**: Promote `http` from transitive to direct dependency so the app can make REST calls to OpenRouter.

**Contract**: Add `http: ^1.6.0` to `dependencies` section.

#### 1.2: Create `OpenRouterService`

**File**: `lib/services/open_router_service.dart` (new)

**Intent**: Core service wrapping the OpenRouter chat completions API. Follows `PlacesService` pattern: instance class with constructor injection, module-level singleton, `@visibleForTesting` seam for the HTTP call.

**Contract**:
- Class `OpenRouterService` with constructor `OpenRouterService({String? apiKey, http.Client? client})` — falls back to `kOpenRouterApiKey` and `http.Client()` if not provided
- Method `Future<SuggestionsResult> suggestForDay({required Trip trip, required TimelineDay day, required List<Attraction> existingAttractions, required PaceConfig pace})` — builds prompt, calls API, parses response
- Method `Future<List<int>> recalculateDay({required Trip trip, required TimelineDay day, required PaceConfig pace})` — sends existing attractions for AI reordering, returns reordered attraction IDs
- Class `SuggestionsResult` with fields: `List<SuggestionAttraction> attractions` where `SuggestionAttraction` has `String name`, `String category`, `int estimatedDurationMin`, `String reason`, `String priceTier`, `String? placeName`
- Private method `Future<Map<String, dynamic>> _callApi(String systemPrompt, String userMessage, String jsonSchema)` — HTTP POST to `https://openrouter.ai/api/v1/chat/completions` with model fallback array, error handling, rate limit detection
- Private method `List<Map<String, dynamic>> _parseAndRepair(String rawContent)` — extract JSON from potentially markdown-fenced text, validate against schema, drop malformed entries, map invalid categories to `other`
- Private method `String _buildDayContext(Trip trip, TimelineDay day, List<Attraction> existing, PaceConfig pace)` — assemble the user message with trip destination, day date, free time, existing attractions, pace context
- Top-level `const String kOpenRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');`
- Module-level singleton: `OpenRouterService? _instance;`, `getOpenRouterService()`, `setTestOpenRouterService(OpenRouterService)`, `clearTestOpenRouterService()`

#### 1.3: Wire API key in CI

**File**: `.github/workflows/pr-check.yml`

**Intent**: Pass OpenRouter API key during CI builds so tests that exercise the service constructor can resolve the compile-time constant.

**Contract**: Add `--dart-define=OPENROUTER_API_KEY=${{ secrets.OPENROUTER_API_KEY }}` to the `flutter analyze` and `flutter test` steps. Add `OPENROUTER_API_KEY` to the `env` block alongside MAPS_API_KEY.

**File**: `.github/workflows/deploy.yml`

**Intent**: Same for deploy builds.

**Contract**: Add `--dart-define=OPENROUTER_API_KEY=${{ secrets.OPENROUTER_API_KEY }}` to the build step.

#### 1.4: Add `kCrashlyticsDisabled` guard for OpenRouter key warning

**File**: `lib/main.dart`

**Intent**: If `OPENROUTER_API_KEY` is empty at startup and Crashlytics is enabled, record a non-fatal so we know the feature won't work.

**Contract**: After `GeofenceService.initialize()` block (line ~45), add a check: `if (kOpenRouterApiKey.isEmpty && !kCrashlyticsDisabled) { FirebaseCrashlytics.instance.recordError(...) }`

### Success Criteria:

#### Automated Verification:
- `flutter analyze` passes (no new issues)
- `flutter test test/services/open_router_service_test.dart` — prompt builder, JSON parser (including repair cases), API error handling
- `dart run build_runner build` succeeds (no schema changes yet)

#### Manual Verification:
- Construct `OpenRouterService` with a test API key, call `suggestForDay` with a real trip context, verify a valid response is parsed
- Verify JSON repair handles: markdown-fenced JSON, extra text, invalid category, missing required field

---

## Phase 2: Database — description field on Attraction

### Overview

Add nullable `description` text column to the Attractions table so AI-generated descriptions can be stored when a suggested attraction is added to the trip.

### Changes Required:

#### 2.1: Add `description` column to Attractions table

**File**: `lib/database/tables.dart`

**Intent**: Allow storing AI-generated one-line descriptions per attraction. Nullable — existing attractions and manually-created ones won't have it.

**Contract**: Add `TextColumn get description => text().nullable()();` to the `Attractions` table class (after `placeName` at line 87). Bump comment noting schema v7→v8.

#### 2.2: Bump schema version and add migration

**File**: `lib/database/app_database.dart`

**Intent**: Apply the new column to existing databases.

**Contract**: Change `schemaVersion` from 7 to 8. Add migration block: `if (from < 8) { await m.addColumn(attractions, attractions.description); }`

#### 2.3: Update AttractionDao

**File**: `lib/database/daos/attraction_dao.dart`

**Intent**: Accept optional `description` parameter in `createAttraction` so AI-suggested attractions can store their description.

**Contract**: Add `String? description` named parameter (nullable, defaults to null) to `createAttraction` signature. Add `description: Value(description)` to the `AttractionsCompanion.insert(...)` call.

**File**: `lib/database/daos/attraction_dao.dart`

**Intent**: Support optional `description` in `updateAttraction` for consistency.

**Contract**: Add `String? description` named parameter to `updateAttraction`. Add `description: Value.absentIfNull(description)` to the `AttractionsCompanion(...)` call.

#### 2.4: Update seed test schema version

**File**: `test/integration/seed_integration_test.dart`

**Intent**: Match new schema version in the integration test that validates the database creation.

**Contract**: Update expected `schemaVersion` from 7 to 8.

### Success Criteria:

#### Automated Verification:
- `flutter analyze` passes
- `dart run build_runner build` regenerates DAO code without errors
- `flutter test test/database/` — all DAO tests pass, including new test for creating attraction with description
- `flutter test test/integration/seed_integration_test.dart` — schema version matches

#### Manual Verification:
- Launch app on device, add an attraction — no crash (migration applied)
- Attraction with description displays correctly in timeline

---

## Phase 3: AI Suggestions UI

### Overview

Add per-day "Suggest" button to the `_DaySection` header, a suggestion results dialog, and the add-to-trip flow. When the trip has no attractions (empty state), show a "Suggest attractions" button in the placeholder.

### Changes Required:

#### 3.1: Add `onSuggest` callback to `_DaySection`

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: Wire the suggest action from the per-day card to the screen-level handler that calls `OpenRouterService`.

**Contract**: Add `final VoidCallback? onSuggest;` to `_DaySection` constructor. In `_DaySectionState.build`, add an `IconButton(Icons.auto_awesome, tooltip: 'Suggest attractions')` in the day header row (after the lock toggle at line ~474). Only visible when `day.intensity != DayIntensity.high` (day has free time).

#### 3.2: Create `_AiSuggestionsDialog`

**File**: `lib/screens/trip_detail_screen.dart` (new private class, after `_EditAttractionDialog`)

**Intent**: Dialog that calls `OpenRouterService.suggestForDay`, shows loading state, renders AI suggestions as selectable list items, and adds selected ones to the trip.

**Contract**:
- Widget `_AiSuggestionsDialog` (StatefulWidget) takes: `tripId` (int), `trip` (Trip), `day` (TimelineDay), `existingAttractions` (List<Attraction>), `pace` (PaceConfig)
- State fields: `_loading` (bool, starts true), `_error` (String?), `_suggestions` (list of parsed AI results), `_selected` (Set<int> of indices)
- `initState` fires `_fetchSuggestions()` which calls `getOpenRouterService().suggestForDay(...)`, sets `_suggestions` or `_error`, sets `_loading = false`
- build: loading → `CircularProgressIndicator` with "Asking AI for suggestions..."; error → error message with "Retry" and "Cancel" buttons; results → `ListView` of checkable suggestion tiles (name, category chip, duration, reason, price tier), with "Add selected (N)" button
- `_addSelected()`: for each selected suggestion, call `AttractionDao.createAttraction` with AI-provided name, category, duration, description. After all created, `Navigator.pop(true)`
- AI-suggested duration: use the AI-provided value, clamped to ≥15 and ≤480 minutes
- Category validation: map AI category string to `AttractionCategory` enum (case-insensitive, unknown → `other`)

#### 3.3: Add coordinate resolution after adding

**File**: `lib/screens/trip_detail_screen.dart` (inside `_AiSuggestionsDialogState._addSelected`)

**Intent**: After creating an attraction, if the AI returned a `placeName`, call `PlacesService.autocomplete` then `details` to get lat/lng, then `AttractionDao.updateAttraction` to set coordinates.

**Contract**: After creating all selected attractions, collect place names. For each with `suggestion.placeName != null`: call `getPlacesService().autocomplete(suggestion.placeName!)`, take first result. Then resolve all details in parallel via `Future.wait(detailsFutures)` — avoids sequential RTT latency (~2.5s serial → ~500ms parallel for 5 attractions). Update each attraction with its resolved lat/lng/placeName. If Places API returns no results, leave coordinates null.

#### 3.4: Wire `_suggestForDay` in `_TripDetailScreenState`

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: Screen-level method that opens the AI suggestions dialog and reloads the timeline on success.

**Contract**: Add method `Future<void> _suggestForDay(int dayIndex)` — extracts the day's existing attractions from `_timeline[dayIndex].slots`, opens `_AiSuggestionsDialog`, on `true` result calls `_loadTimeline()`. Pass `onSuggest: () => _suggestForDay(dayIndex)` to each `_DaySection`.

#### 3.5: Empty-state "Suggest" button

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: When trip has 0 attractions, user should still be able to get AI suggestions.

**Contract**: In `_buildPlaceholder`, when `_error` contains 'attractions' AND the trip has dates (`trip.startDate != null && trip.endDate != null`), add an `ElevatedButton.icon(Icons.auto_awesome, 'Suggest attractions')` that opens a simplified `_AiSuggestionsDialog` with empty `existingAttractions` + all days free. Without dates, AI suggestions are meaningless — don't show the button.

### Success Criteria:

#### Automated Verification:
- `flutter analyze` passes
- `flutter test test/screens/trip_detail_screen_test.dart` — existing widget tests still pass
- New widget test: suggestion dialog renders loading → results → selection → adds attractions
- New widget test: empty state shows suggest button
- Test with `MockOpenRouterService` that returns canned suggestions

#### Manual Verification:
- Open trip with attractions → tap "Suggest" on a day → see loading → see AI suggestions → select some → they appear in the day plan with coordinates
- Open trip with 0 attractions → see suggest button in empty state → tap → see suggestions
- Verify AI-estimated durations appear correctly in the timeline

---

## Phase 4: Day Recalculation

### Overview

Add "Recalculate" button per-day. Tapping it sends existing attractions to OpenRouter which returns an optimized ordering considering travel distances. The timeline then reapplies the new order.

### Changes Required:

#### 4.1: Add `onRecalculate` callback to `_DaySection`

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: Wire the recalculate action from the day card to the handler.

**Contract**: Add `final VoidCallback? onRecalculate;` to `_DaySection` constructor. In `_DaySectionState.build`, add an `IconButton(Icons.auto_fix_high, tooltip: 'Recalculate day')` next to the suggest button. Only visible when day has ≥2 attractions (reordering 1 item is meaningless).

#### 4.2: Wire `_recalculateDay` in `_TripDetailScreenState`

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: Call `OpenRouterService.recalculateDay`, apply the reordered positions as timeline overrides so the change is persisted via the existing override system.

**Contract**: Add method `Future<void> _recalculateDay(int dayIndex)`:
1. Extract current attractions from `_timeline[dayIndex].slots` (ordered by current position)
2. Call `getOpenRouterService().recalculateDay(...)` which returns a reordered list of attraction IDs
3. **Write overrides for ALL attractions in the day** (not just changed ones) — `reapplyOverrides` sorts overridden items first, then non-overridden items in original order. Partial overrides produce wrong ordering. Wrap all upserts in a `db.transaction` (matching `_handleReorder` pattern at trip_detail_screen.dart:94-106).
4. Show a brief `SnackBar` "Day recalculated" on success, or error dialog on failure
5. Call `_loadTimeline()` to refresh

**Contract**: The AI request sends: destination, the day's date, each existing attraction (name, category, position, durationMin, lat/lng if available). Response is an ordered array of attraction IDs. The `recalculateDay` method in `OpenRouterService` parses this response.

### Success Criteria:

#### Automated Verification:
- `flutter analyze` passes
- Widget test: recalculate button hidden when day has 0-1 attractions, visible with ≥2
- Service test: `recalculateDay` parses reordered ID list correctly

#### Manual Verification:
- Day with 3+ attractions → tap "Recalculate" → see timeline update with new order
- Verify travel times between reordered attractions are recalculated correctly
- Day with 1 attraction → no recalculate button visible

---

## Phase 5: Error Handling, Polish & Tests

### Overview

Comprehensive error dialogs, rate-limit detection, loading states, and the full test suite. This phase hardens everything from Phases 1-4.

### Changes Required:

#### 5.1: Error dialog helper

**File**: `lib/widgets/error_dialogs.dart` (new)

**Intent**: Reusable error dialog that explains AI failures to the user. Avoids duplicating error UI across suggest and recalculate flows.

**Contract**: Function `Future<void> showAiErrorDialog(BuildContext context, AiError error)` where `AiError` is an enum: `network`, `rateLimited`, `badResponse`, `noFreeModels`. Each enum value maps to: title, user-facing message, and retry action label. Dialog has "Retry" and "Cancel" buttons.

#### 5.2: Integrate error dialogs into suggest and recalculate flows

**File**: `lib/screens/trip_detail_screen.dart`

**Intent**: Replace generic SnackBar errors with informative dialogs.

**Contract**: In `_AiSuggestionsDialog._fetchSuggestions`, on error set `_error` to the appropriate `AiError` value. The dialog's error state uses `showAiErrorDialog` pattern (title + message + retry). Same for `_recalculateDay`.

#### 5.3: Rate limit handling in OpenRouterService

**File**: `lib/services/open_router_service.dart`

**Intent**: Detect 429 responses and surface them as actionable errors.

**Contract**: In `_callApi`, check `response.statusCode`: 429 → throw `AiRateLimitException` with `retryAfter` from `Retry-After` header. Non-200 → throw `AiApiException` with status code and body. Network error → throw `AiNetworkException`. The dialog layer catches these and maps to `AiError` variants.

#### 5.4: Comprehensive tests

**File**: `test/services/open_router_service_test.dart` (new)

- Prompt builder: trip + day context → correct system/user message structure
- Prompt builder: GPS coordinates NOT leaked into prompt
- Prompt builder: free time calculation (wakingMinutes - totalMin)
- JSON parser: valid JSON with all fields → correct list
- JSON parser: markdown-fenced JSON → stripped and parsed
- JSON parser: extra text around JSON → extracted and parsed
- JSON parser: invalid category → mapped to `other`
- JSON parser: missing required field → entry dropped
- Service integration: mock HTTP client → `suggestForDay` returns parsed result
- Service integration: 429 → `AiRateLimitException`
- Service integration: network error → `AiNetworkException`

**File**: `test/screens/trip_detail_screen_test.dart` (append)

- Suggest button visible on day with free time (intensity != high)
- Suggest button hidden on overstuffed day
- Recalculate button visible with ≥2 attractions
- Recalculate button hidden with 0-1 attractions
- Empty state shows suggest button when no attractions
- AI dialog adds selected attractions and timeline reloads

**File**: `test/database/trip_dao_test.dart` (append)

- Create attraction with description → description stored and retrieved

### Success Criteria:

#### Automated Verification:
- `flutter analyze` passes with no issues
- All 98 existing tests + ~12 new tests pass
- `flutter test test/services/open_router_service_test.dart` — all parser and integration cases pass
- `flutter test test/screens/trip_detail_screen_test.dart` — all widget cases pass

#### Manual Verification:
- Kill network → tap "Suggest" → see "No internet connection" dialog with Retry
- Exhaust daily rate limit (or mock 429) → see rate limit dialog
- Verify all buttons show correct loading states (spinner + disabled)
- Verify description text displays in attraction details

---

## Testing Strategy

### Unit Tests (new):

1. `test/services/open_router_service_test.dart` — prompt builder, JSON parser (6+ cases), API error mapping (11 tests)
2. `test/database/trip_dao_test.dart` — description field roundtrip (1 test)

### Widget Tests (new/modified):

3. `test/screens/trip_detail_screen_test.dart` — suggest/recalculate button visibility, empty state button, AI dialog flow (6 tests)

### Integration Tests:

4. `test/integration/seed_integration_test.dart` — updated schema version check (modified existing)

### Manual Testing Steps:

1. Create a trip with 2-3 days, add some attractions → tap "Suggest" on a low-intensity day → verify AI returns relevant suggestions → add 2 → verify they appear with coordinates
2. Tap "Recalculate" on a day with 3+ attractions → verify order changes sensibly
3. Turn off network → tap "Suggest" → verify error dialog appears → turn on network → tap "Retry" → verify suggestions load
4. Create trip with no attractions → verify "Suggest attractions" button appears in empty state → tap → verify suggestions work

## Migration Notes

- **Schema v7→v8**: `description` column added to `attractions` table. Nullable — no data migration needed. Existing attractions get `NULL`.
- **Build pipeline**: New CI secret `OPENROUTER_API_KEY` must be added to GitHub repo secrets before Phase 1 CI steps pass. Without the secret, the key compiles as empty string and the service gracefully degrades (no AI features, no crash).
- **`http` package**: Already transitive (from flutter_places_sdk/Firebase). Adding as direct dependency may resolve to the same version — verify with `dart pub deps` after adding.
- **`dart:convert`**: Phase 1 introduces the app's first use of `dart:convert` (JSON encoding/decoding). This is a standard library — no dependency to add — but it's a new capability in the codebase alongside `http`.

## References

- Research: `context/changes/ai-suggestions/research.md`
- Service pattern: `lib/services/places_service.dart:15-122`
- Integration point: `lib/screens/trip_detail_screen.dart:314-381` (header), `:399-529` (day section), `:597-714` (add dialog)
- Schema: `lib/database/tables.dart:58-95` (Attractions), `:27-55` (Trips)
- DAO pattern: `lib/database/daos/attraction_dao.dart:14-36` (createAttraction)
- Pace config: `lib/services/pace_config.dart:65-92`
- Timeline model: `lib/models/timeline_day.dart:46-70`
- Test injection: `test/screens/map_picker_screen_test.dart:9-64`

## Progress

> Convention: `- [ ]` pending, `- [x]` done. Append ` — <commit sha>` when a step lands.

### Phase 1: OpenRouterService + HTTP Infrastructure

#### Automated
- [x] 1.1 `flutter analyze` passes after Phase 1 changes — a981e7e
- [x] 1.2 `flutter test test/services/open_router_service_test.dart` — prompt builder, parser, error handling all pass — a981e7e
- [x] 1.3 `dart run build_runner build` succeeds (no schema changes yet) — a981e7e

#### Manual
- [x] 1.4 `OpenRouterService.suggestForDay` returns valid parsed response with real API key — a981e7e
- [x] 1.5 JSON repair handles markdown-fenced, extra text, invalid category, missing field — a981e7e

### Phase 2: Database — description field

#### Automated
- [x] 2.1 `flutter analyze` passes after Phase 2 changes — 2dd4f11
- [x] 2.2 `dart run build_runner build` regenerates DAO code without errors — 2dd4f11
- [x] 2.3 `flutter test test/database/` — all DAO tests pass including description field — 2dd4f11
- [x] 2.4 `flutter test test/integration/seed_integration_test.dart` — schema version v8 — 2dd4f11

#### Manual
- [x] 2.5 Launch app — no crash (migration applied) — 2dd4f11
- [x] 2.6 Attraction with description displays in timeline — 2dd4f11

### Phase 3: AI Suggestions UI

#### Automated
- [x] 3.1 `flutter analyze` passes after Phase 3 changes
- [x] 3.2 Existing `test/screens/trip_detail_screen_test.dart` tests still pass
- [x] 3.3 New widget test: suggestion dialog flow (loading → results → select → add)
- [x] 3.4 New widget test: empty state shows suggest button

#### Manual
- [ ] 3.5 Tap "Suggest" on a day — see AI suggestions — add selected — they appear with coordinates
- [ ] 3.6 Empty trip shows suggest button in placeholder — tap — suggestions work

### Phase 4: Day Recalculation

#### Automated
- [x] 4.1 `flutter analyze` passes after Phase 4 changes
- [x] 4.2 Widget test: recalculate button visibility (≥2 vs 0-1 attractions)
- [x] 4.3 Service test: `recalculateDay` parses reordered ID list

#### Manual
- [ ] 4.4 Day with 3+ attractions — tap "Recalculate" — order changes, travel times update
- [ ] 4.5 Day with 1 attraction — no recalculate button visible

### Phase 5: Error Handling, Polish & Tests

#### Automated
- [x] 5.1 `flutter analyze` passes with no issues
- [x] 5.2 All ~129 tests pass (98 existing + ~31 new)
- [x] 5.3 `flutter test test/services/open_router_service_test.dart` — all parser and integration cases pass
- [x] 5.4 `flutter test test/screens/trip_detail_screen_test.dart` — all widget cases pass

#### Manual
- [ ] 5.5 Network off → "Suggest" → informative error dialog → Retry after reconnect → works
- [ ] 5.6 Rate limit dialog shows when 429 received
- [ ] 5.7 Loading states show spinner with disabled buttons
- [ ] 5.8 Description text visible in attraction details
