# OpenElsewhere — produktové a architektonické review

**Datum:** 2026-12-11 · **Stav repa:** `main` @ `5bf9190`

## TL;DR

- Dvě verze jsou **jeden target se dvěma build konfiguracemi** (`Release` = Developer ID DMG, `ReleaseAppStore` = sandbox). Rozdíl drží `Capabilities.swift` přes flag `APP_STORE`.
- **Safari profily neumí ani jedna verze.** V kódu je Safari natvrdo „bez profilů“ (`BrowserFamily.safari` → `[]`). Přechod na DMG tohle sám nevyřeší. Safari nemá CLI ani AppleScript API pro profily, jediná cesta je UI scripting přes Accessibility, a ten v sandboxu nejde. Takže zrušení App Store verze je správný krok, ale Safari podporu je potřeba **dopsat** (handover A).
- **„Skript“** = helper `open.sh` v `~/Library/Application Scripts/com.openelsewhere.app/`, který sandboxovaná verze potřebuje pro předávání `--profile-directory` prohlížeči. Pro Safari by nepomohl nikdy, i kdyby šel nainstalovat.
- Pipeline na DMG v repu existuje (`scripts/build-dmg.sh` + `.github/workflows/release.yml`), ale **nikdy neběžela**: v repu není žádný tag, release ani běh Actions.
- Našel jsem pár bugů, které profily rozbíjejí i v DMG verzi (Firefox, Dia, verzování). Jsou zahrnuté v handoveru A.

## 1. Současná architektura

| Vrstva | Soubor | Co dělá |
|---|---|---|
| Vstup | `AppDelegate.swift` | Apple Event `kAEGetURL` → PID odesílatele → bundle ID |
| Pravidla | `RoutingEngine`, `RuleResolver`, `RuleStore`, `SiteHost` | app + site → site → app → default |
| Spuštění | `BrowserLauncher.swift` | strategie podle rodiny prohlížeče (Chromium CLI, Arc/Dia AppleScript, Firefox CLI, Safari `open`) |
| Profily | `BrowserProfile.swift` | discovery: Chromium `Local State`, Firefox `profiles.ini`, Safari nic |
| Sandbox cesta | `ProfileRoutingHelper.swift`, `HelperScriptSheet.swift`, `SetupTask.profileHelper` | `NSUserUnixTask` → `open.sh` → `exec "$@"` |
| App Store věci | `TipJar.swift`, `*.storekit`, `OpenElsewhere-AppStore.entitlements`, `scripts/build-appstore.sh`, `docs/APPSTORE-SETUP.md`, schéma `OpenElsewhere_appstore` |
| Build | `project.yml` (XcodeGen), konfigurace `Debug` / `Release` / `ReleaseAppStore` |

## 2. Proč vznikly dvě verze

Plán z `docs/superpowers/specs/2026-08-11-appstore-distribution-design.md`: App Store jako primární kanál, DMG přes Homebrew jako sekundární. App Store vyžaduje App Sandbox, a ten zakazuje:

1. spouštět binárky prohlížečů s argumenty (sandbox `arguments` **tiše zahodí**, `openApplication` přesto vrátí úspěch),
2. nastavit se jako výchozí prohlížeč,
3. vidět `~/Applications`,
4. externí donate odkaz (proto StoreKit tip jar).

Bod 1 se obcházel uživatelským skriptem. To je ta „jednorázová instalace“, která ti nejde.

## 3. Proč ti nejdou profily (root cause)

**a) Safari:** podpora v kódu vůbec není, v žádné verzi:

```swift
// BrowserProfile.swift
case "com.apple.Safari": return .init(family: .safari, userDataPath: nil)
...
case .safari, .unknown: return []        // žádné profily v UI
// BrowserLauncher.swift
case .safari, .unknown: await openURL(url, inAppAt: browserAppURL)   // vždy výchozí okno
```

Safari 17+ profily nemají CLI flag ani AppleScript (Apple feedback FB12320895 je pořád otevřený). Fungující řešení v komunitě (Finicky PR #564, `safari-profile`) mačkají přes Accessibility API položku menu **File › New Window › New ‹Profil› Window** a okna profilů poznávají podle prefixu titulku `Profil — `. Accessibility API sandboxovaná App Store appka mít nemůže, takže tohle jde jen v DMG verzi.

**b) Skript (`open.sh`)**, proč typicky selže:

- Složka se jmenuje podle bundle ID `com.openelsewhere.app`, končí na `.app`, a Finder ji proto považuje za aplikaci („damaged or incomplete“). Proto existuje ten krkolomný postup ⇧⌘G (poslední commit `5bf9190` to jen obchází). Bundle ID se podle tvého rozhodnutí nemění, takže tenhle problém zůstane, dokud existuje sandbox verze.
- Musí se ručně uložit přesně jako `open.sh` a pustit `chmod +x`. Když jedno chybí, `isInstalled` vrátí `false` a routing tiše spadne do výchozího profilu.
- I kdyby fungoval, řeší jen Chromium/Firefox. **Na Safari nemá vliv.**

Přesnou chybu na tvém Macu jsem neověřoval (kontejner je Linux, appku nespustím). Po přechodu na jednu DMG verzi se ale skript maže úplně, takže diagnostika není potřeba.

**c) Bugy, které rozbíjejí profily i v DMG verzi:**

| # | Bug | Kde | Dopad |
|---|---|---|---|
| 1 | Firefox: `directoryName` = `Path` z `profiles.ini` (např. `Profiles/abcd.default-release`), ale launcher posílá `-P <path>`. `-P` čeká **jméno** profilu. | `BrowserProfile.firefoxProfiles`, `BrowserLauncher.firefoxProfileArgs` | Firefox profil se nevybere (zobrazí se profile manager, nebo spadne do default) |
| 2 | Dia: launcher zná `company.thebrowser.dia` i `com.thebrowser.dia`, ale `BrowserCapabilities` mapuje jen `com.thebrowser.dia`. | `BrowserProfile.swift` | Dia se skutečným bundle ID skončí jako `.unknown` → popup místo tabu, bez profilů |
| 3 | Verze je natvrdo `1.0` / build `1` v `Info.plist`. CI bere verzi z tagu jen do názvu DMG. | `Info.plist`, `build-dmg.sh` | Appka hlásí špatnou verzi. Pro autoupdate (Sparkle) je to blocker. |
| 4 | CI runner `macos-15`, deployment target macOS 26 / Xcode 26.x | `release.yml` | Release workflow nejspíš neprojde, nikdy neběžel. Podle tvého rozhodnutí se maže a release jde lokálně. |
| 5 | Zbytky staré struktury: `OpenElsewhere/project.yml`, `OpenElsewhere/OpenElsewhere.xcodeproj`, `OpenElsewhere/README.md`, `LICENSE`, `.gitignore` | podsložka | Matoucí duplicita, žádná funkce |

**d) Migrace dat:** Sandboxovaná verze ukládá pravidla do `~/Library/Containers/com.openelsewhere.app/Data/Library/Preferences/com.openelsewhere.app.plist`. Nesandboxovaná čte `~/Library/Preferences/com.openelsewhere.app.plist`. Po přeinstalaci by tvoje pravidla „zmizela“. Handover A obsahuje jednorázový import.

## 4. Doporučená cílová architektura

- **Jedna konfigurace `Release`**: Developer ID, hardened runtime, bez sandboxu, notarizovaná DMG na GitHub Releases.
- `Capabilities.swift`, `APP_STORE` flag, skript, tip jar a StoreKit pryč. Buy Me a Coffee odkaz zůstává.
- Profily: Chromium (CLI, už funguje), Firefox (opravit na `--profile <abs path>`), **Safari (nové: Accessibility + AppleScript)**, Arc/Dia beze změny (Arc profil u běžící instance nejde, zůstává známé omezení).
- Release: lokálně `scripts/release.sh <verze>` (build, podpis, notarizace, appcast), GitHub jen pro tag a assety. CI build workflow se maže.
- Distribuce: landing page (GitHub Pages) → stabilní URL `releases/latest/download/OpenElsewhere.dmg`.
- Update: **Sparkle 2** (de facto standard pro non-App Store Mac appky), appcast jako release asset, EdDSA podpis.
- Homebrew cask může zůstat jako bonus, nic nestojí.

## 5. Plán prací a pořadí

| Session | Dokument | Závisí na |
|---|---|---|
| **A** jedna DMG verze + plné profily | [`A-single-dmg-build.md`](A-single-dmg-build.md) | — |
| **B** landing page | [`B-landing-page.md`](B-landing-page.md) | A (stabilní URL DMG, i když stránka jde stavět paralelně) |
| **C** autoupdate (Sparkle) | [`C-auto-update.md`](C-auto-update.md) | A (verzování + release pipeline) |

B a C jsou na sobě nezávislé. Doporučené pořadí: A → (B ∥ C).

## 6. Co musíš udělat ty (mimo kód)

- Developer ID certifikát i notarizační profil `purser-notary` (tým 78QQBJB52G) už na Macu máš, nic dalšího se nezakládá. Zbývá jen `brew install xcodegen create-dmg gh` a `gh auth login`. Build, podpis i notarizace běží lokálně, GitHub slouží jen pro tag a release. Do GitHubu nejdou žádné secrets.
- Před C: vygenerovat Sparkle EdDSA klíč (`generate_keys`), privátní klíč zůstane v klíčence, **zálohovat offline**. Jeho ztráta = konec autoupdatů.
- App Store verzi odinstalovat a v App Store Connect ji nepublikovat (nebo stáhnout z prodeje, pokud tam je).
- Volitelně: vlastní doména pro landing page (jinak `lubosbury.github.io/OpenElsewhere`).
