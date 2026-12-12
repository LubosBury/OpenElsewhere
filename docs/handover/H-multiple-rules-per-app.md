# Handover H: rules grouped by app (default + site exceptions)

**Branch:** `feature/multi-rule-per-app` (from `main`, start only after handover G / release 1.1.3 is merged)
**Release:** 1.1.4
**Size:** medium. Settings → Rules tab is rebuilt as app cards. No storage format change, no resolver change.

## Goal

The user wants to manage routing **per source app**, the way the landing page (bozkovo.org/openelsewhere, `src/components/openelsewhere/RulesDemo.tsx` in `LubosBury/bozkovo`) suggests it works:

```
[Claude icon] Claude
   ├─ to  jira.com, atlassian.net   open in  [Chrome · Work]
   ├─ to  github.com                open in  [Arc]
   └─ all other links               open in  [Chrome · Personal]
   + Add sites
```

Today every rule is an independent row, and the app picker won't even let you pick an app twice. After this handover, an app appears once, as a card, and its site-specific exceptions live inside it.

## What already works (do not rewrite)

`RuleResolver.resolve` already picks, most specific first: (1) this app + matching site (longest site wins), (2) any app + matching site, (3) this app's app-only rule. `RoutingRule` and `RuleStore` already store app+site rules. **Do not touch `RuleResolver`, `RoutingRule` or the persisted format.** Grouping is purely a view over the existing flat `[RoutingRule]`.

## Mapping flat rules → cards

Pure function, new file `RuleGroups.swift`, unit-tested:

```swift
struct RuleGroup: Identifiable {
    let id: String              // bundle ID, or "any" for the any-app group
    let sourceAppBundleID: String?   // nil = any app
    var defaultRule: RoutingRule?    // app-only rule (first one; see duplicates)
    var siteRules: [RoutingRule]     // app + site rules, in stored order
    var duplicateDefaults: [RoutingRule] // extra app-only rules for the same app (legacy data)
}
enum RuleGroups { static func build(_ rules: [RoutingRule]) -> [RuleGroup] }
```

- One group per distinct `sourceAppBundleID`, ordered by the first appearance of any of its rules (stable, nothing jumps while editing).
- The any-app group (site rules with `sourceAppBundleID == nil`) is always **last**, titled "Any app". Hidden when empty.
- Inert rules (no app, no sites) go into the any-app group as site rules with an empty site chip, so the existing inert warning still shows.
- `duplicateDefaults`: shown as extra rows with the existing amber "never fires" warning and a delete button. Nothing new creates them.

## Card UI

One `OE` surface card per group (reuse `oeSurface`, `OE.Radius.row`, theme tokens from `DesignSystem.swift`; no new colours).

**Header row:** app icon (`OE.Size.ruleIcon`, globe tile for Any app) + app name in `OEFont.sentence` weight semibold. Trailing: a quiet `xmark` that deletes the whole group (all its rules). Undo isn't available, so the button is only shown on hover of the header, same style as today's delete.

**Exception rows** (one per `siteRules` entry): `to [SiteChip] open in [destination menu]` + row delete `xmark`. Reuse the existing `SiteChip` and `destinationMenu` exactly, keyed by rule id as today.

**Default row** (app groups only, always last): `all other links open in [destination menu]`.
- If the group has no `defaultRule`, the menu shows "Default browser" (dimmed). Choosing a destination creates the app-only rule; choosing "Default browser" again deletes it. Add a "Default browser" item at the top of the destination menu for this row only.
- Any-app group has no default row (that's the General tab's default browser).

**Branch connector:** rows hang off a thin vertical trunk on the left of the card body with a short curved elbow into each row, echoing the landing-page branches. Draw with a `Path` in `t.borderHairline`; 1pt; elbow radius ~8pt. Decorative only, `accessibilityHidden(true)`.

**Add sites:** a `+ Add sites` text button at the bottom of every card. It appends an app+site rule for that app (destination = the group's default destination if any, else the global default), then calls `openSites(for:)` so the site popover opens immediately. If the popover closes with no site, delete that empty rule instead of leaving an inert row.

**Card order caption:** replace "Checked most specific first: app + site, then site, then app." with "Site rules win over an app's other links. Any-app site rules apply when the app has none for that site." in `OEFont.rowSubtitle`, `t.textTertiary`.

## Adding an app

- Top-right button becomes `+ Add app`. It opens the existing `AppPickerPopover` anchored to the button.
- Picking an app with **no group**: append an app-only rule with the global default destination (same as today's `addEmptyRule`), new card animates in.
- Picking an app that **already has a group**: don't create anything; scroll that card into view (`ScrollViewReader`) and briefly highlight it (accent border for ~1s).
- "Any app" in the picker: append an any-app rule and open its site popover (same as today).
- Picker rows: rename `isDisabled` → `hasRule`, it's a hint only ("has rules" trailing label), every row is selectable and keyboard-navigable. Rename `taken` param to `hasRule`.
- Menu bar "New rule…" (`SettingsRoute.wantsNewRule`) opens this same picker.

Remove `addEmptyRule`'s "next uncovered app" auto-pick and `takenAppBundleIDs`; they don't make sense with cards.

## Menu bar: "New Rule…" and Settings opens General

- In `MenuBarView`, add an action row **"New Rule…"** (shortcut ⌘N) directly above "Settings…". It calls `SettingsRoute.shared.requestNewRule()`, opens the settings window, activates the app and dismisses the panel (same as Settings…).
- On the Rules tab, a pending `wantsNewRule` opens the `+ Add app` picker anchored to that button (see above), instead of inserting a rule.
- "Settings…" now always opens on the **General** tab: set `SettingsRoute.shared.requestedTab = .general` before `openWindow`. The `@SceneStorage` default for `selectedTab` changes to `.general`. Onboarding's "first rule" step keeps going to Rules via `requestNewRule()`.
- The menu bar's rule list follows the grouping: one line per app ("Claude → Chrome · Personal, +1 site rule"), any-app site rules as one line each. Clicking stays as today.

## Small extra: trailing `*` in sites

Users type globs like `jira.com*`. In `SiteHost.normalize`, strip trailing `*` characters before the trailing-dot trim. `*.` prefix is already handled. Matching stays "host and all subdomains"; paths are still ignored.

## Not in scope

- Path patterns (`jira.com/browse/*`).
- Manual reordering, drag and drop.
- A live "try a link" tester that highlights the branch that would fire. Good follow-up (it would make the landing animation literally true), separate handover.

## Tests

- `RuleGroupsTests` (new): grouping and order; any-app group last; app with only site rules has `defaultRule == nil`; duplicate app-only rules land in `duplicateDefaults`; inert rule lands in any-app group.
- `AppPickerModelTests`: replace the disabled test with one that checks `hasRule` is set and those rows are in `navigableEntries`.
- `SiteHostTests`: `"jira.com*"` → `"jira.com"`, `"*.jira.com*"` → `"jira.com"`, `"https://jira.com/*"` → `"jira.com"`, `"*"` → `nil`.
- `RuleResolverTests`: one scenario for the user's case (Claude app-only → Personal; Claude + `jira.com` → Work; `https://x.jira.com/a` from Claude → Work; `https://example.com` from Claude → Personal; `https://jira.com` from Mail → nil).

## Acceptance criteria

1. Existing users' rules appear grouped, nothing lost: app-only rule becomes the card's "all other links" row; their app+site rules appear inside the same card; any-app site rules sit in the "Any app" card at the bottom.
2. `+ Add app` → Claude creates a Claude card. `+ Add sites` in it opens the site popover; typing `jira.com*` shows `jira.com`; set destination Chrome · Work.
3. From Claude, `https://yourco.jira.com/...` opens in Work, any other link in the card's default.
4. `+ Add app` → Claude again scrolls to and highlights the existing card, creates nothing.
5. Setting "all other links" to Default browser removes the app-only rule; the card stays while it has site rules, and disappears when its last rule is deleted.
6. `+ Add sites` then closing the popover empty leaves no inert row.
7. Light and dark mode both look right; window at minimum width doesn't clip rows (clauses wrap via `OEFlowLayout` as today).
8. Menu bar "New Rule…" opens Settings on Rules with the app picker open; "Settings…" opens on General.
9. `xcodebuild test` passes. Settings JSON on disk is byte-compatible with 1.1.3 (same keys, same shape).

Put the results of 1 to 9 in the PR description. Don't commit screenshots.
