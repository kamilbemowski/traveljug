# S-11: OpenRouter AI Suggestions — Plan Brief

> Full plan: `context/changes/ai-suggestions/plan.md`
> Research: `context/changes/ai-suggestions/research.md`

## What & Why

Dodajemy AI-powered sugestie atrakcji do timeline'u podróży. Użytkownik klika "Suggest" na dzień → apka wysyła kontekst (destynacja, data, pace, istniejące atrakcje) do OpenRouter API → dostaje rekomendacje z AI-oszacowanym czasem zwiedzania → klika które dodać. Dodatkowo "Recalculate day" optymalizuje kolejność istniejących atrakcji z uwzględnieniem travel time.

To pierwsza integracja HTTP w apce — do tej pory wszystkie dane były lokalne. Feature kosztuje **$0/month na darmowym tierze OpenRouter** (50 req/dzień).

## Starting Point

Apka ma bogaty kontekst podróży już na urządzeniu: destynacja, daty, pace, travel context, istniejące atrakcje z kategoriami i duration. `PlacesService` (`lib/services/places_service.dart`) daje gotowy wzorzec serwisu zewnętrznego z test injection. Brakuje HTTP clienta, JSON parsowania i jakiejkolwiek integracji z AI.

## Desired End State

User otwiera tripa → widzi przycisk "Suggest" w każdym dniu z wolnym czasem → klika → po 2-5s dostaje listę rekomendacji (nazwa, kategoria, duration, powód, cena) → wybiera które dodać → atrakcje lądują w planie z koordynatami rozwiązanymi przez Places API. Dzień z 3+ atrakcjami ma też "Recalculate" do AI-optymalizacji kolejności.

## Key Decisions Made

| Decision | Choice | Why | Source |
|---|---|---|---|
| API key strategy | CI-injected `--dart-define` | Zero user friction, matches Maps key pattern | Plan |
| Suggestion scope | Per-day only | Wypełnia konkretne luki w timeline | Plan |
| Recalculate day | AI reorders existing attractions | Niskie ryzyko — nie wymyśla nowych danych | Plan |
| Description field | AI-generated only | AI dostarcza wartość, UX prosty | Plan |
| AI durations | Only for new suggestions | Nie nadpisuje danych usera | Plan |
| Suggestion count | Dynamic — fill free time | Kontekstowe, nie sugeruje więcej niż się zmieści | Plan |
| Location detail | City + district only | Privacy — free modele mogą trenować na promptach | Research |
| Language | English prompts + output | Najlepsza jakość AI | Plan |
| Streaming | Non-streaming batch | Prostsza implementacja | Research |
| Coordinates | AI → place name → Places API | Zero halucynowanych współrzędnych | Plan |
| Error UX | Informative dialogs (network/rate limit/bad response) | User rozumie co się stało | Plan |
| JSON handling | Parse-and-repair in Dart | Tylko 1/3 darmowych modeli ma strict JSON | Research |

## Scope

**In scope:**
- OpenRouter HTTP service z model fallback (Gemma 4 → GPT-OSS → Nemotron → auto-router)
- JSON parser z repair (markdown fences, invalid categories, missing fields)
- Przycisk "Suggest" per-day + fallback dla pustego tripa
- Dialog wyników sugestii z możliwością dodania do planu
- Automatyczne rozwiązywanie placeName → współrzędne przez Places SDK
- "Recalculate day" — AI reordering istniejących atrakcji
- `description` kolumna na Attraction (nullable)
- Informacyjne dialogi błędów
- 12 nowych testów

**Out of scope:**
- User-supplied API key w Settings (deferred)
- Streaming/SSE (deferred)
- Per-trip suggestions (tylko per-day)
- AI-estymacja duration dla istniejących atrakcji
- Polskojęzyczne prompty
- Backend proxy dla klucza API

## Architecture / Approach

```
TripDetailScreen
  ├── _DaySection header: [Suggest] [Recalculate]   ← UI
  ├── _AiSuggestionsDialog                           ← UI (nowy)
  │     └── OpenRouterService.suggestForDay()        ← Service (nowy)
  │           ├── _buildDayContext()                  ← Prompt builder
  │           ├── _callApi()                          ← HTTP POST
  │           └── _parseAndRepair()                   ← JSON parser
  └── _recalculateDay()
        └── OpenRouterService.recalculateDay()        ← Service (nowy)
              └── returns reordered ID list
                    → TimelineOverrideDao             ← istniejący
                    → _loadTimeline()                 ← istniejący
```

Wzorzec: `PlacesService` — singleton z test injection (`get/set/clear`), constructor injection dla HTTP clienta i API key, `@visibleForTesting` seam.

## Phases at a Glance

| Phase | What it delivers | Key risk |
|---|---|---|
| 1. OpenRouterService + HTTP | Serwis, prompt builder, JSON parser z repair, CI wiring | JSON repair nie poradzi sobie z realnymi outputami modeli |
| 2. Database: description | Migracja v7→v8, kolumna w DAO | Standard migration risk — niski |
| 3. AI Suggestions UI | Przyciski per-day + empty state, dialog wyników, add-to-trip | Koordynacja stanów: loading → results → error w dialogu |
| 4. Day Recalculation | Przycisk "Recalculate", AI reorder przez override system | AI może zwrócić nieprawidłową kolejność (brakujące/zduplikowane ID) |
| 5. Error handling + tests | Dialogi błędów, rate limit handling, ~12 testów | Testy HTTP wymagają mock clienta — pierwszy raz w projekcie |

**Prerequisites:** GitHub secret `OPENROUTER_API_KEY` dodany do repo przed Phase 1 CI.
**Estimated effort:** ~3-4 sesje po 5 faz (fazy 1-2 w jednej sesji, 3-4 w drugiej, 5 w trzeciej).

## Open Risks & Assumptions

- **JSON repair effectiveness**: testowany tylko na hand-crafted broken JSON — realne outputy modeli mogą mieć nowe warianty uszkodzeń. Faza 1 powinna być zweryfikowana z prawdziwym API key przed fazą 3.
- **Free model availability**: katalog darmowych modeli rotuje bez ostrzeżenia. `GET /api/v1/models` na starcie apki + fallback do 4 modeli minimalizuje ryzyko.
- **50 req/dzień limit**: wystarczające dla pojedynczego deva, może być za mało dla testerów App Distribution. Rozwiązanie: jednorazowe $10 top-up → 1,000/dzień.
- **Place name resolution**: Places API może nie znaleźć atrakcji którą AI zasugeruje (np. mniej znane miejsce). Fallback: atrakcja tworzona bez współrzędnych, user może dodać ręcznie przez MapPicker.

## Success Criteria (Summary)

- User klika "Suggest" → widzi AI rekomendacje → dodaje wybrane → atrakcje mają poprawne duration i współrzędne
- User klika "Recalculate" na dniu z 3+ atrakcjami → kolejność się optymalizuje
- Brak sieci → informacyjny dialog błędu → Retry działa po reconnect
- Wszystkie istniejące testy + ~12 nowych przechodzą
