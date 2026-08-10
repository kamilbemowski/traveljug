---
project: TravelJug
version: 2
status: draft
created: 2026-08-05
updated: 2026-08-10
prd_version: 2
main_goal: speed
top_blocker: decisions
---

# Roadmap: TravelJug Post-MVP

> Derived from `context/foundation/prd-v2.md` (v2) + existing codebase.
> Slices below are listed by priority (speed-first). The "At a glance" table is the index.

## Vision recap

TravelJug jest dziś kalkulatorem intensywności podróży — oblicza timeline, ale nie pomaga go zbudować. Post-MVP v2 dodaje dwie brakujące podstawy: pełną kontrolę nad danymi (edycja i usuwanie wszystkiego z UI) oraz wyszukiwanie miejsc na mapie (geocoding). Oba feature'y zamykają experience gaps z używania apki — użytkownik nie musi już akceptować "read-only" tripa ani ręcznie szukać współrzędnych.

## North star

**S-08: Map Search** — użytkownik wpisuje nazwę miejsca, apka znajduje je i ustawia pinezkę. To jest ten moment, w którym apka po raz pierwszy robi coś, czego nie da się zastąpić notatnikiem — aktywna pomoc w planowaniu. Umieszczony najwcześniej bo S-07 i S-08 są niezależne, a S-08 ma większy "wow factor".

> "Gwiazda przewodnia" — pierwszy, najmniejszy kawałek produktu, którego dostarczenie dowodzi, że apka wyszła z fazy kalkulatora i stała się narzędziem planowania.

## At a glance

| ID    | Change ID        | Outcome (user can …)                                          | Prerequisites | PRD refs                       | Status   |
| ----- | ---------------- | ------------------------------------------------------------- | ------------- | ------------------------------ | -------- |
| S-08  | map-search       | search for places by name in the map picker and pin results   | S-06          | FR-006, FR-007, FR-008         | done     |
| S-07  | edit-delete-everything | edit and delete every entity — trips, attractions, overrides — from the UI | —             | FR-001, FR-002, FR-003, FR-004, FR-005 | done     |
| S-07-bf | edit-delete-null-fields | fix 3 silent-revert bugs: clear-date, clear-location, travel-context null→city drift | S-07 | R1, R2, R3 (impl-review v2) | parked |
| S-09  | android-auto      | view today's travel plan on car dashboard via Android Auto | S-06, S-07 | shape-notes §Vision | implemented |
| DEP-01 | dependency-update | update all 30 packages + KGP fix + vulnerability scanner in CI | — | build quality | done |
| S-10  | gps-notifications | get proximity alerts when near saved attractions | S-08, S-09 | shape-notes §Vision | done |

## Streams

| Stream | Theme                | Chain                    | Note                                                      |
| ------ | -------------------- | ------------------------ | --------------------------------------------------------- |
| A      | Plan building tools  | `S-08`                   | ✅ Gwiazda przewodnia — wyszukiwanie na mapie, zależne od S-06. |
| B      | Data control         | `S-07`                   | Pełny CRUD w UI — zaimplementowany, zmergowany, review v2 z 6 findingami. |

## Baseline

What's already in place in the codebase as of 2026-08-05 (znane z projektu).

- **Frontend:** present — Flutter/Dart, MaterialApp, 4 ekrany, map picker (google_maps_flutter)
- **Backend / API:** absent by design — local-first mobile app, no server
- **Data:** present — Drift SQLite v4, 3 tabele, pełny CRUD w DAO, migracje v1→v4
- **Auth:** absent by design — local profile only, no login
- **Deploy / infra:** present — GitHub Actions (pr-check, deploy), Firebase App Distribution
- **Observability:** present — Firebase Crashlytics

## Foundations

(Brak — wszystkie warstwy są obecne. Nowe slice'y nie potrzebują dodatkowej infrastruktury.)

## Slices

### S-08: Map Search (geocoding)

- **Outcome:** user can type a place name in the map picker, see matching autocomplete predictions with names and addresses, tap one to move the map and drop a pin. Places name is returned to the attraction form. Falls back to manual coordinate entry when offline.
- **Change ID:** map-search
- **PRD refs:** FR-006, FR-007, FR-008
- **Prerequisites:** S-06 (map picker must exist — ✅ done)
- **Parallel with:** S-07 (edit-delete-everything)
- **Blockers:** —
- **Unknowns:**
  - ~~Geocoding provider~~ → Resolved: `flutter_places_sdk` (native Google Places SDK). Free tier: 10k autocomplete + 10k details/month.
  - ~~Cache strategy~~ → Resolved: in-memory `LinkedHashMap`, 50 entries, LRU eviction.
- **Risk:** Niski — map picker już istnieje. Implementacja zmergowana na `develop`, wszystkie testy przechodzą (77). ✅ Manual verification done — potwierdzone na urządzeniu Android.
- **Status:** done

### S-07: Edit & Delete Everything

- **Outcome:** user can edit trip fields inline from the trip list, edit attraction fields inline from the timeline, delete trips and attractions with confirmation dialogs, and reset manual overrides for a day.
- **Change ID:** edit-delete-everything
- **PRD refs:** FR-001, FR-002, FR-003, FR-004, FR-005
- **Prerequisites:** — (DAO already supports all CRUD operations)
- **Parallel with:** S-08 (map-search)
- **Blockers:** —
- **Unknowns:** —
- **Risk:** Niski — czysta warstwa UI nad istniejącym DAO. Żadnych nowych zależności, żadnych zmian w schemie, żaden wpływ na timeline engine.
- **Status:** done (v2 review: 3 warnings parked as S-07-bf)

### S-10: GPS Proximity Notifications

- **Outcome:** user gets a local notification when near a saved attraction (500m default, configurable). Works in background/closed. One notification per attraction per day. Settings screen for scope (today/all), radius, and enable/disable.
- **Change ID:** gps-notifications
- **PRD refs:** shape-notes §Vision (GPS proximity alerts)
- **Prerequisites:** S-08 (attractions with coordinates), S-09 (TripSelectionService, isActive flag)
- **Parallel with:** —
- **Blockers:** —
- **Unknowns:**
  - ~~Flutter geofencing package~~ → Resolved: `native_geofence` v1.3.1 (MIT, 10.5k/week). Wraps native GeofencingClient/CLLocationManager.
  - ~~User settings storage~~ → Resolved: new `user_settings` Drift table, single-row pattern.
  - ~~Background location permissions~~ → Resolved: `ACCESS_FINE_LOCATION` + `ACCESS_BACKGROUND_LOCATION` with explanation dialog.
- **Risk:** Średni — background geofencing wymaga testów na realnym urządzeniu (emulator nie wyzwala eventów bez Google Maps). Android 15/16 może mieć regresje w killed-state delivery. `ACCESS_BACKGROUND_LOCATION` może opóźnić Play Store review.
- **Status:** done

## Backlog Handoff

*(S-10—S-11 zaparkowane. DEP-01 zaplanowany.)*

## Open Roadmap Questions

1. **S-05 i S-07 manual verification** — itemy 1.3, 1.4, 2.3, 2.4 z S-05 oraz itemy 1.4-1.6, 2.4-2.5, 3.3 z S-07 nigdy nie były formalnie zweryfikowane na urządzeniu. — Owner: dev. Block: no.

## Parked

- **S-07-bf (null-field silent-revert bugs)** — 3 warningi z impl-review v2: clear-date button cicho cofany przez `Value.absentIfNull`, to samo dla clear-location w edit attraction, travelContext null→city drift. Why parked: niski priorytet, nie dotyka danych, fixy kosmetyczne (usunięcie 3 buttonów + 1 fallback). Review: `context/changes/edit-delete-everything/reviews/impl-review-v2.md`.
- **S-11 (OpenRouter AI suggestions)** — Why parked: poza scope v2. Wymaga osobnego researchu API.
- **Cloud sync / multi-device** — Why parked: per PRD §Non-Goals.

## Done

- **S-01—S-06: MVP TravelJug** — Zarchiwizowane w oryginalnym roadmap.md (archiwum: `context/foundation/archive/2026-08-05-roadmap-mvp.md`). 9 slice'ów, 66 testów, wszystkie zrealizowane.
- **S-07: Edit & Delete Everything** — Pełny CRUD w UI. Edycja tripów i atrakcji, usuwanie z potwierdzeniem, reset dnia. 8 findingów z review załatanych. Commit `e29b066`.
- **S-08: Map Search** — Wyszukiwanie miejsc na mapie przez autocomplete Google Places SDK. Zweryfikowane na urządzeniu Android. 77 testów, 9 findingów z review załatanych. Commit `e29b066`.
- **S-09: Android Auto** — Widok dzisiejszego planu podróży na desce rozdzielczej samochodu. flutter_carplay, ListTemplate, isActive flaga. 90 testów. Wymaga Play Store Internal Testing do weryfikacji AA. Commit `938919e`.
- **S-10: GPS Proximity Notifications** — Powiadomienia lokalne gdy użytkownik jest blisko atrakcji. native_geofence, dedup dzienny, UserSettings z UI, fix R8 ProGuard na release crash. 98 testów. Commit `6971c9d`.
