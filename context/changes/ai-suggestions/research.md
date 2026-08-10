---
date: 2026-08-10T10:50:00+02:00
researcher: Claude
git_commit: 38183e85783418e3e7365c726ce7a5c8582044ca
branch: develop
repository: kamilbemowski/traveljug
topic: "S-11: OpenRouter AI Attraction Suggestions — API & Codebase Research"
tags: [research, ai-suggestions, openrouter, api-integration, s-11]
status: complete
last_updated: 2026-08-10
last_updated_by: Claude
---

# Research: S-11 OpenRouter AI Attraction Suggestions

**Date**: 2026-08-10T10:50:00+02:00
**Researcher**: Claude
**Git Commit**: `38183e8`
**Branch**: `develop`
**Repository**: kamilbemowski/traveljug

## Research Question

How to implement AI-powered attraction suggestions (S-11) using the OpenRouter API in a Flutter/Dart local-first travel planning app — from API integration through data context assembly to UI placement and testing strategy.

## Summary

**S-11 is viable with zero recurring cost for an MVP.** OpenRouter offers free-tier models (Gemma 4 31B, GPT-OSS 20B, Nemotron 3 Ultra 550B) accessible via a single OpenAI-compatible REST endpoint. The app has all the data needed for rich AI prompts (trip context, existing attractions, per-day free time), and a clean service pattern (`PlacesService`) to copy. The main design decisions are: (1) API key strategy — user-supplied vs CI-injected, (2) free-tier privacy constraint — no precise GPS in prompts, (3) structured output reliability — parse-and-repair JSON in Dart.

**Key numbers:**
- Free tier: 50 req/day (1,000/day with one-time $10 top-up), 20 req/min
- No official Dart SDK — plain `http` package, ~100 lines of Dart
- 3 free models with structured-output support: Gemma 4 31B, GPT-OSS 20B, Nemotron 3 Ultra
- One new direct dependency: `http` (already transitive, just needs to be direct)
- One new DB column: `openRouterKey` in `UserSettings` (only if user-supplied key approach)
- Integration point: `TripDetailScreen` — header or per-day section

## Detailed Findings

### 1. OpenRouter API

OpenRouter is a unified gateway to 300+ LLM models through a single API key and an OpenAI-compatible endpoint. It normalizes schemas across providers, supports automatic provider fallback, and bills in prepaid credits with no monthly fee.

**Integration basics:**
- Base URL: `https://openrouter.ai/api/v1`
- Endpoint: `POST /api/v1/chat/completions`
- Auth: `Authorization: Bearer sk-or-v1-...`
- Schema: OpenAI-compatible (same `messages`, `response_format`, `tools`, `stream`)
- Pre-flight check: `GET /api/v1/key` returns credits remaining + rate limits
- Model catalog: `GET /api/v1/models` returns live pricing + capabilities

**Free tier models (verified 2026-08-10 against live catalog):**

| Model | Context | Structured Output | Best For |
|---|---|---|---|
| `google/gemma-4-31b-it:free` | 262K | ❌ (prompt-based JSON only) | Primary generalist |
| `openai/gpt-oss-20b:free` | 131K | ✅ native strict JSON | Reliable structured output |
| `nvidia/nemotron-3-ultra-550b-a55b:free` | 1M | ❌ | Largest context |
| `openrouter/free` | N/A | varies | Last-resort auto-router |

**Rate limits (free tier):**
- Default: 20 req/min, **50 req/day**
- After $10 one-time credit top-up (permanent unlock): **1,000 req/day**
- 429 response with `Retry-After` header on exhaustion

**Key reliability features:**
- `models` fallback array: try model #1, if 429/5xx/error → model #2 → model #3
- `max_price`: hard ceiling on per-call token cost
- `providers.data_collection: "deny"`: skip providers that train on data
- `openrouter/auto-beta`: auto-classifies task and picks best model

**Critical privacy constraint:** Free endpoints may train on user prompts. Do **NOT** send precise GPS coordinates to free models — use city/district-level context instead. For paid models with `data_collection: "deny"`, this constraint is relaxed.

**Recommendation for MVP prompt structure:**
```dart
'models': [
  'google/gemma-4-31b-it:free',           // primary
  'openai/gpt-oss-20b:free',              // fallback (strict JSON)
  'nvidia/nemotron-3-ultra-550b-a55b:free', // fallback 2
  'openrouter/free',                      // last resort
],
'response_format': {
  'type': 'json_schema',
  'json_schema': {
    'name': 'attractions',
    'strict': true,
    'schema': {
      'type': 'object',
      'properties': {
        'attractions': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
              'category': {'type': 'string', 'enum': ['museum', 'restaurant', 'nature', 'landmark', 'other']},
              'reason': {'type': 'string'},
              'price_tier': {'type': 'string', 'enum': ['free', 'cheap', 'expensive']},
            },
            'required': ['name', 'category', 'reason'],
          },
        },
      },
    },
  },
},
```

Since strict JSON enforcement varies across free models, the Dart client must parse-and-repair the response (strip markdown fences, validate categories against the app's enum, drop malformed entries) rather than trusting the schema.

### 2. Codebase Integration Points

**Primary integration point: `TripDetailScreen`** (`lib/screens/trip_detail_screen.dart`)

This 905-line screen is the natural home for suggestions because:
- It already assembles all trip context (destination, dates, pace, travel context)
- It renders the per-day timeline with intensity/overstuffing indicators
- It has the existing add-attraction flow (dialog → DAO write → `_loadTimeline()`)

Three specific placement options, ordered by natural fit:
1. **Header block** (line ~314 `_buildTimeline`): "Suggest attractions" button near destination/dates — most visible, best for "trip-level" suggestions
2. **Per-day section** (line ~399 `_DaySection`): "Fill this day" affordance for low-intensity days with free time — more contextual
3. **Empty state** (line ~298): when trip has 0 attractions, suggestions are most valuable

**Data available for AI prompts (all already on-device):**

| Data | Source | Prompt Use |
|---|---|---|
| Trip destination + dates | `lib/database/tables.dart:28-34` | Location context |
| Travel pace (intensive/relaxing) | `tables.dart:37-38` | How many attractions to suggest |
| Travel context (city/roadTrip) | `tables.dart:41-42` | Suggestion relevance |
| Existing attractions (name, category, duration) | `tables.dart:58-95` | Avoid duplicates, fill gaps |
| Per-day free time | Derived: `wakingMinutes - day.totalMin` from `PaceConfig` (`services/pace_config.dart:79-92`) | Whether the day needs suggestions |
| Day intensity (low/medium/high) | `TimelineDay.intensity` (`models/timeline_day.dart:46-70`) | Only suggest for low-intensity days |

**Service pattern to copy: `PlacesService`** (`lib/services/places_service.dart`)

This is the only existing external-API integration and the exact pattern for `OpenRouterService`:
- Instance class with constructor injection (`PlacesService({String? apiKey})`, line 25)
- `@visibleForTesting` seam for the network call (line 58)
- Module-level singleton with test injection: `getPlacesService()` / `setTestPlacesService()` / `clearTestPlacesService()` (lines 109-122)
- Graceful failure: try/catch → `debugPrint` → null/empty (lines 47-50, 78-85)
- Key from `String.fromEnvironment` (line 105)

### 3. Architecture: No HTTP Client Yet

**This is the app's first direct HTTP integration.** Key findings:
- No `http`/`dio` in `pubspec.yaml` — `http 1.6.0` is transitive only (from flutter_places_sdk/Firebase)
- No `dart:convert`/`jsonDecode` usage anywhere in `lib/` — the app has never parsed a JSON response
- No `.env` files, no `flutter_dotenv`, no `flutter_secure_storage`
- No `mockito`/`mocktail` — all mocking is hand-rolled subclass fakes

**API key strategy decision — two viable options:**

| Option | How | Pros | Cons |
|---|---|---|---|
| **A: CI-injected** | `--dart-define=OPENROUTER_API_KEY=...` (same as Maps key) | Simple, fits existing pattern, no new UI | Key in APK binary (extractable), all users share one key, rate limits shared |
| **B: User-supplied** | New column `openRouterKey` in `UserSettings`, UI field in `SettingsScreen` | Per-user key, no shared rate limits, user controls cost | New UI, new migration, user friction (must create OpenRouter account) |

**Recommendation:** Option A for MVP (zero user friction, $0 cost on free tier). Option B as a follow-up for users who want to bring their own key for higher limits. The code should support both from the start: constructor takes optional `apiKey`, falls back to `String.fromEnvironment` constant.

**New dependencies needed:**
- `http` — add as direct dependency (already transitive, just formalize it)
- No AI/ML/OpenAI SDK needed — plain HTTP is simpler and fewer deps to audit

**Database migration (only if Option B is chosen):**
- Schema v7 → v8
- `m.addColumn(userSettings, userSettings.openRouterKey)` — nullable text column
- Follow existing `UserSettingsDao.updateSettings` pattern with `Value.absentIfNull`

### 4. Testing Strategy

The app uses no mock packages — all fakes are hand-rolled subclass overrides. For `OpenRouterService`:

```dart
// test/services/open_router_service_test.dart
class MockOpenRouterService extends OpenRouterService {
  MockOpenRouterService() : super(apiKey: 'test-key');

  @override
  @visibleForTesting
  Future<Map<String, dynamic>> callApi(String prompt) async {
    return {'attractions': [...]}; // canned response
  }
}
```

Injected via `setTestOpenRouterService(mock)` in `setUp`, cleared in `tearDown`. Following existing patterns in `test/screens/map_picker_screen_test.dart:9-34`.

Widget tests for the suggestion UI follow `test/screens/trip_detail_screen_test.dart` — seed trip + attractions via DAO, pump the screen, tap the suggest button, assert the suggestions list renders.

**Test categories needed (estimated 6-8 tests):**
1. Prompt builder: trip context → API payload (pure function, no HTTP)
2. Response parser: JSON → validated `SuggestionAttraction` list (including malformed JSON repair)
3. Service integration: mock HTTP → parsed result
4. Widget: suggestion panel renders results
5. Widget: user can add suggested attraction to trip (DAO write + list refresh)
6. Edge: empty trip (no attractions) prompt
7. Edge: model fallback on 429
8. Edge: JSON that doesn't match schema (category validation)

## Code References

- `lib/database/tables.dart:27-55` — Trips table schema
- `lib/database/tables.dart:58-95` — Attractions table schema (categories enum at :4-10)
- `lib/database/tables.dart:99-110` — UserSettings table (to add openRouterKey if needed)
- `lib/database/app_database.dart:22` — schemaVersion=7, to bump to 8
- `lib/database/app_database.dart:29-44` — onUpgrade migration blocks
- `lib/database/daos/attraction_dao.dart:39,45` — listAttractionsByTrip query
- `lib/database/daos/user_settings_dao.dart:14-49` — getSettings + partial update pattern
- `lib/services/places_service.dart:15-122` — canonical service pattern to copy
- `lib/services/timeline_service.dart:15-102` — computeTimeline, per-day structure for AI context
- `lib/services/pace_config.dart:79-92` — PaceConfig wakingMinutes (960 intensive, 600 relaxing)
- `lib/models/timeline_day.dart:46-70` — TimelineDay model with intensity
- `lib/screens/trip_detail_screen.dart:314-359` — _buildTimeline header (suggest button spot)
- `lib/screens/trip_detail_screen.dart:399-529` — _DaySection (per-day suggest spot)
- `lib/screens/trip_detail_screen.dart:597-714` — _AddAttractionDialog (to copy for suggestion results)
- `lib/screens/settings_screen.dart:26-136` — SettingsScreen (API key field spot if Option B)
- `test/screens/map_picker_screen_test.dart:9-64` — test injection + subclass fake pattern
- `test/services/trip_selection_service_test.dart:13-22` — in-memory Drift DB setup
- `pubspec.yaml` — no http, no AI packages, no flutter_secure_storage
- `android/app/build.gradle.kts:29-39` — Maps API key injection pattern (to copy for OpenRouter key)

## Architecture Insights

1. **This is a genuinely new capability for the app.** Every previous feature manipulated local data; this is the first time the app *calls an external service to generate new content*. The architectural shape is closer to PlacesService (external API, singleton, test seam) than to TimelineService (pure stateless computation).

2. **Privacy is the binding constraint on free-tier prompts.** Free models may train on inputs. The prompt must send city/district-level context only — never precise coordinates. This means the AI won't know the user's exact location, which is acceptable for "what's in Warsaw?" but limits "what's 500m from here?" — the latter should wait for the geofence + location integration.

3. **JSON repair is required, not optional.** Since free model support for strict `json_schema` varies (only `gpt-oss-20b:free` has it natively), the Dart client must handle: markdown-fenced JSON, extra text around the JSON block, invalid category values, missing required fields. This is the biggest implementation risk — plan for it explicitly.

4. **The `models` fallback array is a reliability superpower.** Unlike calling OpenAI directly, OpenRouter's automatic failover means the feature works even when individual providers are down or rate-limited. The MVP should always use the 4-model fallback chain.

5. **The app has no async-network test infrastructure yet.** Every existing test runs against local data (in-memory SQLite or hand-rolled fakes). HTTP tests will need a pattern for mocking network responses — either the `http` package's `MockClient` or a custom `FakeHttpClient` following the PlacesService subclass-fake pattern.

## Historical Context (from prior changes)

- `context/foundation/roadmap.md:114` — S-11 was parked as "poza scope v2. Wymaga osobnego researchu API."
- `context/foundation/shape-notes.md:60` — Original shaping: "user clicks 'Suggest attractions' for a trip → app sends context to OpenRouter → gets recommendations → can add selected ones to the plan"
- `context/foundation/prd-v2.md:105` — Guardrail: timeline engine must not change; AI suggestions are an additive domain rule
- `context/foundation/tech-stack.md` — Declares `has_ai: false`, local-first, "no backend overhead" — the OpenRouter integration must stay within these constraints (no backend proxy required)
- `context/changes/places-service/` — PlacesService implementation, the closest prior art in both technical pattern and external-API integration scope

## Open Questions

1. **Should the AI also suggest coordinates?** The free-tier privacy constraint says "no precise GPS in prompts," but the AI could return place names that the app then resolves via Places autocomplete (existing feature). This would keep coordinates out of AI prompts entirely.

2. **Per-day or per-trip suggestions?** The shape-notes say "Suggest attractions for a trip," but per-day could be more actionable (fills specific gaps). The implementation should support both — the API call is the same, just the context differs.

3. **Localized suggestions?** The app is Polish-language (PL). Should prompts be in Polish? Free models handle Polish well; output schema is language-agnostic (structured JSON). System prompt in Polish, response schema in English is a reasonable hybrid.

4. **How to handle the 50 req/day free limit?** For a single-device MVP this is fine. For App Distribution testers, it could exhaust quickly. The one-time $10 top-up to unlock 1,000/day should be part of the MVP plan if there are >1 testers.

5. **Streaming or non-streaming for MVP?** Non-streaming is simpler (no SSE parsing) and fits the suggestion UX (user taps, waits 2-3s, sees results). Streaming adds polish (results appearing one by one) but is a separate implementation effort — defer to post-MVP.
