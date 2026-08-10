<!-- IMPL-REVIEW-REPORT -->
# Implementation Review: Dependency Update + KGP Fix + Vuln Scanner

- **Plan**: context/changes/dependency-update/plan.md
- **Scope**: Phase 1–4 of 4
- **Date**: 2026-08-07
- **Verdict**: APPROVED
- **Findings**: 0 critical, 4 warnings, 1 observation — all fixed

## Verdicts

| Dimension | Verdict |
|-----------|---------|
| Plan Adherence | PASS |
| Scope Discipline | PASS |
| Safety & Quality | PASS |
| Architecture | PASS |
| Pattern Consistency | PASS |
| Success Criteria | PASS |

## Findings

### F1 — builtInKotlin=true not applied (documented drift)

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW
- **Dimension**: Plan Adherence
- **Location**: android/gradle.properties
- **Detail**: Plan called for builtInKotlin=true; implementation kept false with comment explaining KGP incompatibility.
- **Decision**: FIXED — plan updated to document the adaptation.

### F2 — Progress 2.1 checked but KGP warning persists

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW
- **Dimension**: Success Criteria
- **Location**: Plan Progress 2.1
- **Detail**: KGP warning from Flutter CLI cannot be silenced without plugin migration.
- **Decision**: FIXED — plan Progress updated with adaptation note.

### F3 — vuln-scan.yml missing permissions

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW
- **Dimension**: Safety & Quality
- **Location**: .github/workflows/vuln-scan.yml
- **Detail**: Missing `permissions: issues: write` — issue creation would silently fail.
- **Decision**: FIXED — permissions block added.

### F4 — Hardcoded firebase_app_distribution version in CI

- **Severity**: ⚠️ WARNING
- **Impact**: 🏃 LOW
- **Dimension**: Safety & Quality
- **Location**: .github/workflows/pr-check.yml:32
- **Detail**: sed patch hardcodes version 1.3.0 — will break on version bump.
- **Decision**: FIXED — changed to wildcard path.

### F5 — pubspec.lock.bak not gitignored

- **Severity**: 💡 OBSERVATION
- **Impact**: 🏃 LOW
- **Dimension**: Pattern Consistency
- **Location**: pubspec.lock.bak
- **Detail**: Backup file untracked but not gitignored — could be accidentally committed.
- **Decision**: FIXED — deleted + *.bak added to .gitignore.
