# Handover H: several rules for the same app

**Branch:** `feature/multi-rule-per-app` (from `main`, start only after handover G / release 1.1.3 is merged)
**Release:** 1.1.4
**Size:** small. UI + one normalizer tweak. No model, storage or resolver changes.

## Goal

The user wants, for example:

- Links from **Claude** → open in Chrome, **Personal** profile (default for that app)
- Links from **Claude** to **jira.com** → open in Chrome, **Work** profile

## What already works (do not rewrite)

The data model and the resolver already support this. `RuleResolver.resolve` checks, most specific first:

1. app + site rules for this app (longest matching site wins)
2. any-app + site rules
3. the app-only rule for this app

So two rules `Claude → (any site) → Personal` and `Claude + jira.com → Work` already route correctly. `RuleResolverTests` covers it. **Do not touch `RuleResolver`, `RoutingRule`, `RuleStore`.**

## The actual bug: the UI blocks it

`SettingsView.takenAppBundleIDs(for:)` disables every app that already has an app-only rule whenever the rule being edited has no sites yet. A new rule (from "+") always starts with no sites, so the user can never pick Claude a second time. The only way around is the non-obvious order "add sites first, then pick the app", which nobody will find.

## Changes

### 1. App picker: never disable apps

- `AppPickerModel.rows(...)`: rename the `taken` parameter to `hasRule` and the row field `isDisabled` to `hasRule`. It is now a hint only: the row is selectable, keyboard-navigable and hoverable like any other.
- `AppPickerPopover.appRowView`: drop the disabled branch. Keep the trailing `"has a rule"` label (`OEFont.hint`, `t.textTertiary`) when `hasRule && !isSelected`; selected row still shows the checkmark. Full opacity icon and primary text colour for all rows.
- `AppPickerModel.navigableEntries`: include all app rows (nothing is skipped any more).
- `SettingsView.takenAppBundleIDs(for:)` → rename to `appsWithAppOnlyRule(excluding:)`, return app-only bundle IDs of *other* rules, **regardless of whether the edited rule has sites** (the hint is informative either way).

### 2. Picking an already-used app opens the site editor

In `SettingsView.appPicker` → `onSelectApp` (and the same in `onChooseOtherApp`): after setting `sourceAppBundleID`, if the rule has **no sites** and **another app-only rule for the same app exists**, call `openSites(for: current.id)`. The user's next step is obviously "which sites", so put the cursor there.

### 3. Clearer warning for an unfinished duplicate

If the user closes the site popover without adding a site, the rule is an app-only duplicate and `RuleResolver.isShadowed` is already true. Change the text in `ruleWarning` for that case to:

> "Claude already has a rule for all links. Add sites here to make this one an exception."

(App name via `appDisplayName(for:)`, as today.) Keep the inert-rule warning unchanged.

### 4. Accept a trailing `*` in sites

Users think in globs and will type `jira.com*` or `*.jira.com*`. In `SiteHost.normalize`, strip trailing `*` characters (before the existing trailing-dot trim). `*.` prefix is already handled. Matching semantics stay "host and all its subdomains"; paths are still ignored. No other wildcard support.

## Not in scope

- Path patterns (`jira.com/browse/*`). Host + subdomains is enough for this use case.
- Manual rule ordering / drag to reorder. Precedence stays automatic and the existing caption "Checked most specific first: app + site, then site, then app." already explains it.
- Grouping rules by app in the list.

## Tests

- `AppPickerModelTests`: replace `test_rows_marksTakenAppsDisabled_inBothBrowseAndSearch` with `test_rows_marksAppsWithRule_butKeepsThemNavigable` (rows carry `hasRule == true`, and `navigableEntries` contains them).
- `SiteHostTests`: `normalize("jira.com*") == "jira.com"`, `normalize("*.jira.com*") == "jira.com"`, `normalize("https://jira.com/*") == "jira.com"`, `normalize("*")` is `nil`.
- `RuleResolverTests`: add one explicit scenario test for the user's case (same app, app-only → profile A, app + `jira.com` → profile B; `https://foo.jira.com/x` from that app → B, `https://example.com` from that app → A, `https://jira.com` from another app → nil).

## Acceptance criteria

1. In Settings, with an existing rule `Claude → Chrome Personal`, press "+", open the app picker on the new row: Claude is selectable (shows "has a rule").
2. Picking Claude opens that row's site popover. Type `jira.com*`, confirm: the chip shows `jira.com`.
3. Set destination to Chrome Work. No warning on either row.
4. From Claude, a `https://yourco.jira.com/...` link opens in Work; any other link opens in Personal.
5. Close the site popover without a site: the row shows the new amber warning; adding a site clears it.
6. `xcodebuild test` passes; no changes outside the files named above plus tests.

Put the results of 1 to 6 in the PR description. Don't commit screenshots.
