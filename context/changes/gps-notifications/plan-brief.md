# GPS Proximity Notifications — Plan Brief

> Full plan: `context/changes/gps-notifications/plan.md`

## What & Why

Użytkownik zwiedza miasto z telefonem w kieszeni. Gdy znajdzie się w promieniu 500m od
zaplanowanej atrakcji, dostaje powiadomienie: "Luwr — jesteś 400m od zaplanowanej atrakcji".
Nie musi pamiętać co ma w planie ani sprawdzać apki — telefon sam przypomni.

To zamyka ostatni experience gap z shape-notes: "GPS notifications — geofencing alerty
gdy użytkownik jest blisko zapisanej atrakcji".

## Starting Point

- Apka ma atrakcje z koordynatami (S-08 Map Search) i aktywny trip (S-09 isActive flaga)
- `native_geofence` 1.3.1 (MIT, 10.5k/week) to jedyny aktywny Flutter wrapper nad
  GeofencingClient (Android) i CLLocationManager (iOS)
- Android limituje do 100 geofence'ów na apkę — wystarcza dla dzisiejszych atrakcji
- Background location wymaga `ACCESS_BACKGROUND_LOCATION` (osobny permission dialog)

## Desired End State

Użytkownik włącza powiadomienia GPS w ustawieniach. Apka rejestruje geofence'y dla
dzisiejszych atrakcji (domyślnie) lub całego tripu (konfigurowalne). Gdy użytkownik
wejdzie w promień 500m od atrakcji, dostaje lokalne powiadomienie. Jedno powiadomienie
dziennie na atrakcję. Działa gdy apka jest w tle lub zamknięta.

## Key Decisions Made

| Decision | Choice | Why (1 sentence) | Source |
|---|---|---|---|
| Geofencing | native_geofence (Flutter) | Jedyny aktywny MIT wrapper — zero natywnego kodu do utrzymania | Plan |
| Ustawienia — storage | Nowa tabela user_settings (Drift) | Spójne z resztą apki, łatwa rozbudowa | Plan |
| Ustawienia — UI | Nowy ekran SettingsScreen | Prosty start, możliwa rozbudowa w przyszłości | Plan |
| Domyślny scope | Dzisiejsze atrakcje | Minimalny szum, minimalna bateria | Plan |
| Domyślny radius | 500m | Standardowy miejski promień dla pieszych | Plan |
| Background | Zawsze (foreground + background) | Główny use-case: telefon w kieszeni | Plan |
| Powtórzenia | Max 1/dzień/atrakcję | Nie spamuje | Plan |
| Permissions UX | Wyjaśnienie + systemowy prompt | Transparentność — użytkownik rozumie powód | Plan |

## Scope

**In scope:**
- `native_geofence` integracja
- Nowa tabela `user_settings` + migracja schemy v6→v7
- `SettingsScreen` — scope (dzisiaj/trip), radius, enable/disable
- `GeofenceService` — rejestracja, monitoring, powiadomienia
- `ACCESS_BACKGROUND_LOCATION` permission flow
- Jednorazowe powiadomienia dziennie na atrakcję

**Out of scope:**
- iOS (chociaż native_geofence wspiera — tylko Android w tym slice)
- Nawigacja do atrakcji z powiadomienia (osobny feature)
- Powiadomienia dla wielu tripów naraz
- Geofence'y dla atrakcji bez koordynatów (automatycznie pomijane)
- Zaawansowane ustawienia (harmonogram, strefy czasowe, ciche godziny)

## Architecture / Approach

```
SettingsScreen ←→ UserSettingsDao (Drift)
                        ↓
GeofenceService
  ├─ Wczytuje ustawienia z DB
  ├─ Pobiera atrakcje z aktywnych tripów (TripSelectionService)
  ├─ Filtruje atrakcje z koordynatami
  ├─ Rejestruje geofence'y przez native_geofence
  └─ Przy ENTER evencie → flutter_local_notifications
```

## Phases at a Glance

| Phase | What it delivers | Key risk |
|---|---|---|
| 1. Settings schema | Tabela user_settings + migracja v6→v7 + DAO | Prosta migracja — niskie ryzyko |
| 2. Settings screen | Nowy ekran z scope/radius/enabled, dostępny z trip list | Nowy ekran = więcej kodu |
| 3. GeofenceService | native_geofence + rejestracja + background events | Background testy tylko na urządzeniu |
| 4. Permissions + notifs | Permission flow z wyjaśnieniem + lokalne powiadomienia | Background permission — Play Store scrutiny |

**Prerequisites:** S-08 (attractions with coordinates), S-09 (isActive flag, TripSelectionService)
**Estimated effort:** ~2-3 sesje across 4 fazy
**Independence:** Phases 1-2 (settings) are independent of geofencing — can be merged standalone.

## Open Risks & Assumptions

- `native_geofence` background behavior na Android 15/16 może wymagać dodatkowego testowania
- Emulator nie wyzwala geofence'ów bez Google Maps otwartego w tle — testy tylko na urządzeniu
- `ACCESS_BACKGROUND_LOCATION` może opóźnić review w Play Store

## Success Criteria (Summary)

- Użytkownik dostaje powiadomienie gdy wejdzie w 500m od atrakcji z dzisiejszego planu
- Powiadomienia działają gdy apka jest w tle/zamknięta
- Ustawienia (scope, radius, enabled) zapisują się i są respektowane
- Jedno powiadomienie dziennie na atrakcję — bez spamu
