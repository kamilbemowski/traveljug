<!-- IMPL-REVIEW-REPORT -->
# Implementation Review: GPS Proximity Notifications

- **Plan**: context/changes/gps-notifications/plan.md
- **Scope**: Phase 1–4 of 4
- **Date**: 2026-08-09
- **Verdict**: NEEDS ATTENTION
- **Findings**: 0 critical, 3 warnings, 1 observation

## Verdicts

| Dimension | Verdict |
|-----------|---------|
| Plan Adherence | WARNING |
| Scope Discipline | PASS |
| Safety & Quality | WARNING |
| Architecture | PASS |
| Pattern Consistency | PASS |
| Success Criteria | PASS |

## Findings

### F1 — 'today' scope nie filtruje do dzisiejszych atrakcji

- **Severity**: ⚠️ WARNING
- **Impact**: 🔎 MEDIUM — real tradeoff
- **Dimension**: Plan Adherence
- **Location**: lib/services/geofence_service.dart:101-111
- **Detail**: Obie gałęzie if/else ładują wszystkie atrakcje tripu. Brak filtrowania po dzisiejszej dacie dla scope 'today'.
- **Fix**: W gałęzi 'today' użyj TimelineService.computeTimeline() i wyfiltruj dzisiejszy dzień.
- **Decision**: PENDING

### F2 — requestPermissions() nigdy nie wołane z UI

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW — quick decision
- **Dimension**: Plan Adherence
- **Location**: lib/services/geofence_service.dart:64-80
- **Detail**: Metoda istnieje ale SettingsScreen nie wywołuje jej przy włączaniu powiadomień.
- **Fix**: Dodaj `await GeofenceService.requestPermissions()` w SettingsScreen._save(enabled: true).
- **Decision**: PENDING

### F3 — _onGeofenceEvent: `return` zamiast `continue` w pętli

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW — quick decision
- **Dimension**: Safety & Quality
- **Location**: lib/services/geofence_service.dart:157
- **Detail**: `return` przerywa całą funkcję zamiast pominąć tylko jeden duplikat.
- **Fix**: Zamień `return` na `continue`.
- **Decision**: PENDING

### F4 — NotificationScope zduplikowany

- **Severity**: 💡 OBSERVATION
- **Impact**: 🏃 LOW — quick decision
- **Dimension**: Pattern Consistency
- **Location**: geofence_service.dart:14 + settings_screen.dart:7
- **Detail**: Ta sama klasa w dwóch plikach.
- **Fix**: Zostaw w geofence_service.dart, usuń duplikat z settings_screen.dart.
- **Decision**: PENDING
