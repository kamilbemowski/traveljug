<!-- PLAN-REVIEW-REPORT -->
# Plan Review: S-11 OpenRouter AI Suggestions

- **Plan**: `context/changes/ai-suggestions/plan.md`
- **Mode**: Deep
- **Date**: 2026-08-10
- **Verdict**: REVISE → SOUND (after fixes)
- **Findings**: 1 critical 3 warnings 2 observations

## Verdicts

| Dimension | Verdict |
|-----------|---------|
| End-State Alignment | FAIL → PASS (after F1 fix) |
| Lean Execution | PASS |
| Architectural Fitness | PASS |
| Blind Spots | WARNING → PASS (after F3,F5 fix) |
| Plan Completeness | WARNING → PASS (after F2,F4,F6 fix) |

## Grounding
13/13 paths ✓, 6/6 symbols ✓, brief↔plan ✓

## Findings

### F1 — Phase 4.2 "only changed attractions" strategy produces wrong day ordering

- **Severity**: ❌ CRITICAL
- **Impact**: 🔬 HIGH — architectural stakes; think carefully before deciding
- **Dimension**: End-State Alignment
- **Location**: Phase 4.2 — Wire `_recalculateDay`
- **Detail**: Plan says write overrides only for attractions whose position changed. But `reapplyOverrides` sorts ALL overridden items first by position, then non-overridden items in original order. Partial overrides produce wrong ordering.
- **Fix A ⭐ Recommended**: Write overrides for ALL attractions in the day (matching `_handleReorder` pattern at trip_detail_screen.dart:94-106). Wrap in transaction.
- **Decision**: FIXED via Fix A

### F2 — `SuggestionsResult` return type never defined

- **Severity**: ⚠️ WARNING
- **Impact**: 🔎 MEDIUM — real tradeoff; pause to reason through it
- **Dimension**: Plan Completeness
- **Location**: Phase 1.2 — Create `OpenRouterService`
- **Detail**: Phase 1.2 defines `Future<SuggestionsResult> suggestForDay(...)` but `SuggestionsResult` is never defined anywhere in the plan. Implementer needs to infer the DTO from Phase 3.2 dialog code.
- **Fix A ⭐ Recommended**: Define SuggestionsResult inline in Phase 1.2 — class with `List<SuggestionAttraction> attractions`.
- **Decision**: FIXED via Fix A

### F3 — Places API coordinate resolution: sequential latency unaddressed

- **Severity**: ⚠️ WARNING
- **Impact**: 🔎 MEDIUM — real tradeoff; pause to reason through it
- **Dimension**: Blind Spots
- **Location**: Phase 3.3 — Coordinate resolution
- **Detail**: Plan resolves coordinates per-attraction via sequential `autocomplete`→`details` calls. For 5 suggestions: ~1-2.5s added latency after user taps "Add selected". `details()` is not cached.
- **Fix A ⭐ Recommended**: Run details calls in parallel via `Future.wait`. Cuts latency to ~one RTT.
- **Decision**: FIXED via Fix A

### F4 — `recalculateDay` contract contradicts between Phase 1 and Phase 4

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW — quick decision; fix is obvious and narrowly scoped
- **Dimension**: Plan Completeness
- **Location**: Phase 1.2 vs Phase 4.2
- **Detail**: Phase 1.2 says `Future<List<Attraction>>`, Phase 4.2 says "returns a reordered list of attraction IDs".
- **Fix**: Change Phase 1.2 to `Future<List<int>>` returning reordered IDs.
- **Decision**: FIXED

### F5 — Empty-state suggestion under-specified when trip has no dates

- **Severity**: ℹ️ OBSERVATION
- **Impact**: 🏃 LOW — quick decision; fix is obvious and narrowly scoped
- **Dimension**: Blind Spots
- **Location**: Phase 3.5 — Empty-state "Suggest" button
- **Detail**: Plan adds suggest button when `_error` contains 'attractions', but doesn't guard against the no-dates empty state.
- **Fix**: Only show button when trip has dates (startDate/endDate not null).
- **Decision**: FIXED

### F6 — Current State Analysis says "no dart:convert" but doesn't call out Phase 1 introduction

- **Severity**: ℹ️ OBSERVATION
- **Impact**: 🏃 LOW — quick decision; fix is obvious and narrowly scoped
- **Dimension**: Plan Completeness
- **Location**: Current State Analysis
- **Detail**: Current State lists "no `dart:convert` usage in `lib/`" as a gap. Phase 1 introduces it alongside `http`.
- **Fix**: Add note in Migration Notes that Phase 1 introduces `dart:convert` as a new standard-library capability.
- **Decision**: FIXED
