# Site rules: route links by URL, not only by source app — design

Date: 2026-12-04 · Status: draft for approval · Mockup: [mockups/2026-12-04-url-rules-approaches.html](mockups/2026-12-04-url-rules-approaches.html) (Option 1)

## Why

On Petr's work Mac, Google Drive only works in Brave. Drive and Docs links arrive mostly from native apps (WhatsApp, Claude) and today land in whatever browser the *source app's* rule says, or the default browser. That is not a preference problem but an access problem: a Drive link in the wrong browser is a link that does not open.

OpenElsewhere routes only by source app today. This feature lets a rule match on the link's **site** as well, so "anything on drive.google.com or docs.google.com → Brave · Work" holds no matter which app the link came from.

## Goals

- A rule can match on **app only** (today's rules), **site only** ("any app"), or **app + site**.
- **Precedence is fixed, most specific first:** app + site → site only → app only → default browser. No per-rule override toggle, no user-managed order.
- One rule can hold **several sites** (Drive is really `drive.google.com` *and* `docs.google.com`).
- A site matches **itself and all its subdomains**.
- Existing rules keep working after upgrade, with no user action.
- Works the same in the App Store (sandboxed) and Developer ID builds. No new entitlements, no new permissions.

## Non-goals (v1)

- **Links clicked inside a browser.** A Drive link clicked in Gmail-in-Safari never leaves Safari, and macOS never hands it to OpenElsewhere. Fixing that needs a browser extension: a separate project.
- **Unwrapping redirect links** (Outlook Safe Links, `google.com/url?q=…`). Petr's sources (WhatsApp, Claude) send plain links. Later, if a source that wraps links matters.
- "URL contains", path matching, regex.
- Safari profile targeting (separate feature; see the feasibility notes in the conversation that produced this spec).
- Drag-to-reorder or any user-controlled rule order.

## Anti-goals: what would make this a failure even if it "works"

- **A site rule that silently doesn't fire.** A Drive link going to Arc because an app rule won, because a pasted URL was stored verbatim, or because a `www.` mismatch broke matching. Matching must be forgiving about how sites are typed and strict about precedence.
- **Upgrading wipes someone's rules.** `RoutingEngine.loadRules` treats a decode failure as corruption and starts empty. A schema change that fails to decode old data would wipe every existing user's configuration.
- **Simple app rules get heavier.** "Slack → Arc" must stay one row and one sentence.

## Approaches considered

1. **Extend the existing rule** (chosen). The rule gets an optional site list, and its app becomes optional. It stays one list of sentence rows: "Links from [app] to [sites] open in [destination]".
2. **Separate "Sites" section** above "Apps". This makes precedence visible as layout, but app + site combos read backwards ("Links to github.com from WhatsApp") and need a "from" chip on every site row. It also means two lists in the code and in the menu-bar panel.
3. **Conditions builder** (source app is / site is / …, match all/any). Open-ended, but it is the biggest UI to build, rules stop reading as sentences, and it is overkill for the need.

Petr picked **1** after seeing all three in the real Settings window (mockup linked above). Precedence option "most specific wins" was picked over a per-rule "override other rules" toggle: nobody could name a real case for switching the override off.

## Design

### Data model (`Models.swift`)

`RoutingRule` gains a site list, and its app becomes optional:

| Field | Type | Meaning |
|---|---|---|
| `sourceAppBundleID` | `String?` | `nil` = any app |
| `siteHosts` | `[String]` | normalized hosts; empty = any site |
| `targetBrowserBundleID`, `profileDirectoryName` | unchanged | |

**Storage and older builds.** *Builder's call, made here.* This matters in practice, not only in theory: the Debug build and the Developer ID release share bundle ID `com.openelsewhere.app` and are both unsandboxed. So on a dev Mac they read and write the same `UserDefaults`, and running an Xcode build next to the Homebrew install means an older build reads the new data.

The full rule list moves to a **new key, `routingRules.v2`**, and the legacy `routingRules` key keeps getting written with **only the app-only rules**, in today's format. As a result, an older build:
- decodes cleanly, so its corruption-recovery path never fires and never wipes anything;
- routes app-only rules exactly as before;
- never sees site rules, so an app + site rule (WhatsApp + github.com → Chrome) can't be misread as "all WhatsApp links → Chrome", and its `addRule` can't delete site rules.

On load: if `routingRules.v2` exists, use it; otherwise decode the legacy key, which is today's format and migrates to rules with no sites. Corruption recovery stays as it is, applied to whichever key is being read. When v2 can't be read, app rules come back from the legacy key, v2 is rewritten from them (so the same broken blob isn't backed up again on every launch), and the Rules tab shows a dismissable notice that the site rules couldn't be read and were kept as a backup. Known, accepted cost: an edit made in an older build after v2 exists is ignored when the user goes back to the new build.

**Encoding.** Write a hand-written `Codable` for v2: decode `siteHosts` with `decodeIfPresent ?? []`, and represent "any app" as `nil` (an absent key). The legacy writer only ever sees rules that have an app and no sites, so it needs no special case.

**Validity.** A rule with *any app* **and** *any site* is meaningless; that is the default browser. The router ignores such a rule, and the editor flags it (see UI).

### Site normalization

Sites are normalized **when entered**, and only the normalized host is stored:

1. Trim whitespace. If it parses as a URL with a scheme, take its host; otherwise strip any `scheme://`, then cut at the first `/`, `?` or `#`.
2. Drop any port, a leading `*.`, a leading `www.`, and a trailing `.`.
3. Lowercase it.
4. Strip leading dots too (`.google.com` → `google.com`, cookie-domain notation). Reject anything that isn't a well-formed ASCII hostname — at least two labels of letters, digits, `-` or `_`, no empty labels, `-` not at a label's edge — with an inline message in the editor. This refuses inputs like `foo..com`, `<x.com>` or a hand-typed `bücher.de` that would otherwise be stored and never match (an internationalized site works when pasted as a URL, which yields the punycode form links arrive in).

So `https://drive.google.com/drive/u/0/my-drive`, `www.drive.google.com` and `*.drive.google.com` all store as `drive.google.com`. Duplicate hosts within one rule are dropped.

*Builder's call:* converting internationalized domain names to punycode is not needed for v1. ASCII hosts cover the need.

### Matching (`RoutingEngine`)

`destination(forSourceApp:)` becomes `destination(forSourceApp:url:)`. `AppDelegate.dispatch` already has the URL and passes it in.

- Take the URL's host, lowercased, without a trailing dot. A site **matches** when `host == site` or `host.hasSuffix("." + site)`. Only `http`/`https` URLs are checked against sites. Anything else skips site rules and goes straight to app-only rules, then the default.
- Tiers, first tier with a match wins:
  1. rules with this source app **and** a matching site
  2. rules with any app **and** a matching site
  3. the app-only rule for this source app
  4. default browser and profile (unchanged)
- **Ties within a tier** (two rules both match): the rule whose matching site is **longest** wins (`drive.google.com` beats `google.com`), then the earlier rule in the list. *Builder's call, made here:* this is deterministic and matches "most specific wins" one level down.
- When routing is paused (`isEnabled == false`), behaviour is unchanged: everything goes to the default browser.

Put the matching in a pure function (rules + bundle ID + URL in, destination out) so it can be unit-tested without the singleton or `UserDefaults`.

### Rule uniqueness

`addRule` today deletes every other rule for the same app. That has to go, because one app can now have several app + site rules. *Builder's call, made here:* **nothing in the editor ever deletes a rule except its ✕ button.**

- **Aim:** at most one app-only rule per app.
  - In an app-only row, the app menu **disables** apps that already have an app-only rule (shown greyed, with "has a rule").
  - "+ Add rule" picks the next app without an app-only rule. When every app has one, it adds an "Any app" row with the site popover open, instead of today's fallback to `allApps.first`, which silently deleted that app's rule.
- **Duplicates that still happen** (e.g. removing the last site from WhatsApp + github.com while a WhatsApp app-only rule exists) are allowed, not blocked:
  - The earlier rule in the list wins.
  - The later one gets the warning tone, plus the hint "Another rule for WhatsApp already covers this — this one never fires."
  - The same goes for the menu-bar panel, which dims a shadowed rule.
- **App + site and site-only rules** can coexist freely. Overlaps between them are resolved by the tie-break above, not prevented or flagged.

### Rules tab UI (`SettingsView`)

The row stays a sentence, with one new chip (see the Option 1 mockup):

> [icon] Links from **[app ▾]** to **[sites ▾]** open in **[destination ▾]** ✕

- **Icon:** the app's icon, or a globe glyph in an accent tile for "Any app". Mockup uses SF-Symbol-like `globe`; use `Image(systemName: "globe")`.
- **App chip:** "Any app" as the first menu item, then a divider, then the app list as today.
- **Site chip:**
  - Empty: a faded/dashed "any site".
  - One site: the host.
  - Several: the first host plus a "+N" count pill.
  - Clicking it opens a **popover** with:
    - the site list, each with a remove ✕
    - a text field, "Add a site". Return adds it, after normalization; a pasted list separated by commas, semicolons or line breaks adds each site (spaces don't separate — `drive google.com` is a typo, not two sites). Escape cancels: it clears the typed text and closes. Clicking away keeps a valid typed site.
    - a footnote: "Also matches anything under each site."
  - An invalid entry stays in the field with a short inline error and is not added; from a pasted list, only the invalid parts stay.
- **Invalid row** (any app + any site): the row gets the warning tone, and the hint "Pick an app or add a site — until then this rule does nothing."
- **Picking "Any app"** on a row that has no sites opens the site popover straight away. That keeps users from creating the invalid row by accident.
- **"+ Add rule"**: see *Rule uniqueness*. It points the new rule at the default destination, as today.
- **A hint line** under the "Routing rules" eyebrow: "Checked most specific first: app + site, then site, then app."
- **Order on screen:** rules show in their stored order and **do not re-sort while editing**. *Builder's call:* live sorting would make a row jump away the moment you change its app chip. The hint line carries the precedence instead.
- Chips truncate long names (`OEChipMenu.maxTitleWidth`), so a row fits the 620 pt minimum window width. Give the site chip roughly 150 pt.

### Other touch points

- **Menu-bar panel (`MenuBarView.ruleRow`):** the label gains the site, e.g. "WhatsApp · github.com → Chrome", "Any app · drive.google.com +1 → Brave · Work". Use the globe icon for any-app rules.
- **Copy:**
  - General tab fallback text "Used when no rule matches the app a link came from." becomes "Used when no rule matches."
  - Empty state "Add a rule to send links from one app somewhere else." becomes "Add a rule to send links from one app, or to one site, somewhere else."
- **README:** the Features list gains site rules; "How it works" step 4 mentions sites and the precedence order; and the "links clicked inside a browser" limit goes under Limitations or FAQ.

### Testing

The project has no test target today. *Builder's call, made here:* add a small unit-test target (`OpenElsewhereTests`, via `project.yml`) covering:
- site normalization (the examples above, plus rejections)
- matching and tiers, including the tie-break and the non-http skip
- **decoding a saved blob in today's format** (fixture JSON) into rules with no sites
- the two-key storage: v2 round-trips every rule, the legacy key gets only the app-only rules, and with v2 missing the app falls back to the legacy key
- the shadowed-duplicate case: the earlier rule wins

UI is checked by hand in the built app, at minimum width, in light and dark:
- add a site-only Drive rule
- open a Drive link from WhatsApp, and from Claude, and confirm it lands in the chosen browser while an app rule for that app exists

## Left to the builder

- Exact SwiftUI structure of the popover and the invalid-row styling, within the design system (`DesignSystem.swift`, `docs/design-system`).
- Whether normalization lives on `RoutingRule` or in a small `SiteMatcher` type.
- Accessibility labels for the new chip and popover controls.
