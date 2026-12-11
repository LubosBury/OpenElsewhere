# Handover D — UI polish: setup strip glitch + searchable app picker

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Context: handover A is merged (`main` @ `e85db17`). Owner feedback after the manual test: everything works, but two UI details need fixing.

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it.
- Branch `feature/ui-polish` from the latest `main`. Open a **pull request** against `main`. Do not merge. Claude reviews it.
- Small commits. `xcodebuild test -scheme OpenElsewhere -destination 'platform=macOS'` passes before you push.
- Reuse the existing design system (`DesignSystem.swift`: `OETheme`, `OE.Radius`, `OEFont`, `oeSurface`, button styles). No new dependencies.
- Signing/notarization only if you build a DMG: team `78QQBJB52G`, notary profile `purser-notary`.

## 1. Bug: Accessibility setup strip renders as a glitchy rectangle / thick line

**Owner's report:** while the "Allow Accessibility" info box was showing in Settings, there was something like a rectangle or a thick line in the middle of it. A graphics glitch.

**Where:** `SettingsView.setupStrip(_:)` (`OpenElsewhere/Sources/SettingsView.swift`). Handover A added a `Dismiss` text button next to the filled CTA, plus long body copy for `.accessibility` in `SetupTask.stripBody(usesSafariProfiles:)`.

**Likely cause (verify, don't assume):** the right-hand `VStack` (Dismiss + "Open Accessibility Settings" with `.fixedSize()`) takes its full ideal width. The middle text `VStack` has no layout priority, and its body uses `.fixedSize(horizontal: false, vertical: true)`, so it gets squeezed into a very narrow column. Another possibility is the `accessibility` SF Symbol or `OETextButtonStyle`'s hover background drawing a stray shape.

**Do:**
1. Reproduce first: `tccutil reset Accessibility com.openelsewhere.app`, run the Debug build, open Settings, and take a screenshot. Attach the "before" screenshot to the PR.
2. Fix the root cause. Expected direction: give the text column `layoutPriority(1)` and a sensible `minWidth`. Let the button column wrap under the text when the window is narrow (e.g. `ViewThatFits` with an HStack and a VStack layout). Shorten the `.accessibility` copy to at most 2 lines at the default Settings width. Suggested copy: title "Use Safari profiles?", body "Allow Accessibility so OpenElsewhere can see your Safari profiles. Optional."
3. Check every setup-strip variant (default browser, automation, accessibility required, accessibility optional with Dismiss) in light and dark mode, at the minimum and default Settings window width. Put "after" screenshots of each in the PR.

## 2. Feature: searchable app picker instead of the long dropdown

**Owner's report:** picking an app from the current dropdown is painful. They want something clearer, with search.

**Where:** `SettingsView.appMenu(_:)` builds an `OEChipMenu` (a native `Menu`) holding "Any app" plus every installed app. With 100+ apps it's an endless unsearchable menu.

**Do:** replace it with a chip that opens a **popover**, following the same pattern as `SiteChip` / `SiteListPopover.swift` (chip looks identical to `OEChipMenu`, popover anchored to it).

Popover contents, top to bottom:
1. **Search field**, focused when the popover opens. Filters as you type, case- and diacritics-insensitive, matching app name and bundle ID.
2. **"Any app"** row (globe icon), always first. Keep the current behaviour: choosing it opens the sites editor when the rule has no sites.
3. **Running apps** section (apps from `NSWorkspace.shared.runningApplications` with `.regular` activation policy that are in `allApps`), then an **All apps** section, both sorted by name. An app appears only once. When the search text isn't empty, show one flat filtered list without sections.
4. Each row: 18 pt icon + name. Apps that already have an app-only rule are shown **disabled** with the secondary text "has a rule" (keep `hasOtherAppOnlyRule` semantics). The current selection shows a checkmark.
5. **"Choose another app…"** row at the bottom: `NSOpenPanel` limited to `.app` bundles (start in `/Applications`). Reads the bundle ID and uses it, so apps that discovery missed can still be picked.
6. Empty search result: "No apps match ‘xyz’" + the "Choose another app…" row.

Interaction:
- Keyboard: ↑/↓ move the highlight (skipping disabled rows), Return picks, Esc closes. Typing always goes to the search field.
- Picking closes the popover and updates the rule immediately (same binding as today).
- Size about 300 × 380 pt with a scrollable list. The list stays smooth with 300 apps (use `List` or `LazyVStack`; icons come from the already-loaded `AppInfo.icon`).
- Accessibility: rows have labels ("Slack" / "Slack, has a rule, unavailable"), and the search field has a label.

Put the picker in its own file (`AppPickerPopover.swift`). Keep the filtering/sorting as a pure function (`AppPickerModel.rows(apps:running:query:taken:)`) and add unit tests for it to `OpenElsewhereTests`: diacritics (`"cas"` matches `"Čas"`), bundle-ID match, running-first ordering, de-duplication, and disabled flags. Add the new pure file to the test target's `sources` in `project.yml` and run `xcodegen generate`.

Remove `appMenu`'s old `OEChipMenu` usage. Don't change the browser/destination picker in this session.

## 3. Acceptance criteria

- [ ] Before/after screenshots of the setup strip (all variants, light and dark) in the PR. No stray shapes, text never squeezed into a narrow column.
- [ ] App picker: popover with focused search, Running/All sections, disabled "has a rule" rows, checkmark on the current app, keyboard navigation, "Choose another app…".
- [ ] Typing "sla" shows Slack as the first row. Return selects it and the rule updates.
- [ ] New unit tests pass, and so does the whole suite.
- [ ] No behaviour change in routing. Bundle ID unchanged.
- [ ] A short screen recording or a set of screenshots of the picker in the PR.

## 4. Order and dependencies

- Builds on handover A (merged). Independent of B (landing page) and C (auto-update), but do it before C so the next release ships with it.
- When done, open the PR and stop. Claude reviews it.
