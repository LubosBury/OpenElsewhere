# Handovers

| # | Dokument | Pro koho | Pořadí |
|---|---|---|---|
| 0 | [00-review.md](00-review.md) | pro tebe (CZ): review a root cause | — |
| A | [A-single-dmg-build.md](A-single-dmg-build.md) | implementační agent | **první** |
| B | [B-landing-page.md](B-landing-page.md) | implementační agent | po A (nebo paralelně, odkaz začne fungovat s prvním releasem) |
| C | [C-auto-update.md](C-auto-update.md) | implementační agent | po merge A, nezávisle na B |
| G | [G-security-hardening.md](G-security-hardening.md) | implementační agent | bezpečnostní audit 2026-12-11, kdykoli po F |
| H | [H-multiple-rules-per-app.md](H-multiple-rules-per-app.md) | implementační agent | po merge G (1.1.3), pravidla seskupená podle aplikace, vydat jako 1.1.4 |

Handovery jsou anglicky, protože repo, kód i commity jsou anglicky a agentovi to sedí líp.

## Jak spustit session v Antigravity CLI

V kořeni repa, na aktuálním `main`, vlož jako první prompt (pro B/C vyměň písmeno a název souboru):

```
Read docs/handover/A-single-dmg-build.md completely, then docs/handover/00-review.md for background.
Implement exactly what handover A specifies, on branch feature/single-dmg-build.
Rules: bundle ID stays com.openelsewhere.app; don't merge; open a pull request against main
when the acceptance criteria are met, with the verification results in the PR description.
If something in the handover is impossible or wrong, stop and explain it in the PR instead of improvising.
```

Až bude PR otevřený, pošli odkaz sem do threadu. Projdu ho a vrátím k opravám.
