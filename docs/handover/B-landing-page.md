# Handover B — OpenElsewhere product page on bozkovo.org (v2)

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> **v2 replaces the original "static site/ on GitHub Pages" plan.** The owner wants the page as a new subpage of his existing site **bozkovo.org**, built exactly like the Purser page at `https://www.bozkovo.org/purser`.
> Background on the app: `docs/handover/00-review.md` and `README.md` in the **OpenElsewhere** repo.

## 0. Ground rules

- **Work in the `LubosBury/bozkovo` repo**, not in OpenElsewhere. Find its local checkout on the Mac (likely `~/DEV/bozkovo`; otherwise `git clone https://github.com/LubosBury/bozkovo`). Read its `CLAUDE.md`/`.claude/skills` (there is a `bozkovo-design-system` skill) and follow them.
- Branch `feature/openelsewhere-page` from the latest `main` of bozkovo. Open a **pull request**. **Never push to `main`**: Vercel deploys `main` to production. The PR's Vercel preview URL is what Claude reviews.
- Don't touch the OpenElsewhere repo in this session. **Bundle ID `com.openelsewhere.app`** is only mentioned here for completeness. Never rename it anywhere.
- Don't change the Purser page's behaviour. You may refactor shared code, as long as Purser's tests and look stay identical.
- No analytics or third-party trackers. Commit only images the page actually uses, compressed (WebP, each under 300 KB, plus one `og.png`).

## 1. Goal

`https://www.bozkovo.org/openelsewhere`: a product page for OpenElsewhere with the same structure, quality and mechanics as `/purser`, reachable from the site's **Projects** menu, with a **Download for Mac** button that always serves the latest notarized DMG.

## 2. How the Purser page is built (copy this pattern)

| Piece | Purser file | What it does |
|---|---|---|
| Route | `src/App.tsx` → `<Route path="/purser" element={<Purser />} />`, lazy-loaded | Own route, so the rest of the site never loads it |
| Page | `src/pages/Purser.tsx` | Own header (`PurserHeader`), sections in `<main>`, then `SiteFooter`. Sets `document.title`. |
| Sections | `src/components/purser/*` (`HeroSection`, `ClaimsSection`, `PlanDemo`, `ScreensSection`, `FeatureGrid`, `ClaudeDemo`, `SafetySection`, `FinalCta`, `parts.tsx`, `motion.ts`) | Section components with a scoped stylesheet `purser.css` (`pu-` prefix, own tokens) |
| Download | `src/lib/purserRelease.ts` + `src/components/purser/useLatestRelease.ts` | Asks the GitHub API for the latest release and links the DMG directly. Falls back to the Releases page. Shows version and size. Tested in `src/lib/test_purserRelease.test.ts`. |
| Nav | `src/components/site/SiteNav.tsx` → `SPOTLIGHT` array | Entry in the Projects menu with icon and one-line note |
| Link preview | `src/lib/routeMeta.ts` (`PURSER_META`, `withRouteMeta`), `vite.config.ts` (`purserShell` plugin writes `dist/purser/index.html`), `vercel.json` rewrites `/purser` → `/purser/index.html` | Crawlers get the right title, description and OG image without running the SPA |
| OG image | `public/purser/og.png`, source `scripts/og/purser.html` (rendered with headless Chrome) | 1200×630 |
| Assets | `public/purser/` (`icon.png`, `*.webp` screenshots) | |

## 3. Work items

1. **Route and page:** `src/pages/OpenElsewhere.tsx`, lazy route `/openelsewhere` in `App.tsx`. Components go in `src/components/openelsewhere/` with a scoped stylesheet `openelsewhere.css` (`oe-` prefix). Reuse only generic, non-visual helpers from `components/purser/motion.ts` if useful. The visuals are OpenElsewhere's own.
2. **Visual identity (owner's explicit instruction):** Purser is **inspiration only**. Take the idea that the page is lively and animated, its heading style and typography scale, and its section layout and rhythm. **Design OpenElsewhere's own animations, telling its own story**: don't copy Purser's specific ones (word reveal, aurora, floating chips). For example, a link visibly travelling from an app icon and forking into the right browser window, the rule sentence typing itself, browser and profile chips swapping. Reusing a small generic helper (e.g. a scroll-progress hook) is fine. Take **the colour scheme from the OpenElsewhere app, never from Purser**. Use its blue accent and surfaces from `docs/design-system/design/colors.css` (plus `effects.css` for glass) in the OpenElsewhere repo, and the fork icon from `docs/design-system/icon/fork-master.svg`. Copy what you need into `public/openelsewhere/` and the scoped `oe-` CSS. No Purser `--pu-*` colour tokens in the OpenElsewhere page. Base the light/dark choice on the app's palette (the app supports both, so `prefers-color-scheme` support is welcome). Respect `prefers-reduced-motion`.
3. **Content** (English, like Purser), in order:
   - **Header** like `PurserHeader`: icon + "OpenElsewhere", Download button, GitHub link.
   - **Hero:** pill "Free macOS menu-bar app", headline along the lines of "Every link, in the right browser — and the right profile.", sub-line "Slack links in Chrome Work. Mail in Safari Personal. Everything else wherever you like.", Download button with version + size, and a line "macOS 26 or later · Free & open source (MIT)".
   - **Rules demo** (the PlanDemo equivalent, much simpler): an animated rule sentence "Links from [Slack] to [any site] open in [Safari · Work]" that cycles through 3–4 examples. Pure CSS/React, no real data.
   - **Screens:** 2–3 screenshots of the real app (Settings › Rules, the app picker, the menu-bar panel). Take them on the Mac from the installed OpenElsewhere 1.1.0, export them as WebP under 300 KB, and put them in `public/openelsewhere/`.
   - **Feature grid:** per-app rules; site rules (most specific wins); profiles for Safari, Chrome-family and Firefox; opens tabs in your existing window (Arc/Dia too); updates itself (word it as "coming soon" unless auto-update has shipped by the time you finish); free, open source, no account.
   - **Permissions and privacy** (the SafetySection equivalent): what each macOS prompt means (Default browser, Automation for Arc/Dia/Safari, Accessibility only for Safari profiles, explained plainly), plus "No analytics. Your rules stay on your Mac." Link to `PRIVACY.md` on GitHub.
   - **Final CTA:** Download + "Buy me a coffee" (`https://buymeacoffee.com/bozka`) + GitHub repo link.
   - `SiteFooter`.
4. **Download logic:** generalize `purserRelease.ts` into a small reusable module (e.g. `src/lib/githubRelease.ts` exporting `pickDownload(release, repo)` and `useLatestRelease(repo)`), keep Purser's exports working, and keep `test_purserRelease.test.ts` green. For OpenElsewhere (`LubosBury/OpenElsewhere`):
   - Prefer the asset named exactly `OpenElsewhere.dmg` (the stable name every release carries), then any `.dmg`.
   - Fallback href: `https://github.com/LubosBury/OpenElsewhere/releases/latest` (the Releases page), **not** the direct `latest/download/OpenElsewhere.dmg` URL. There may be no published release yet when the page ships, and that URL would 404.
   - Add tests for the OpenElsewhere case (stable-name preference, no-release fallback).
5. **Nav:** add an OpenElsewhere entry to `SPOTLIGHT` in `SiteNav.tsx` (`to: "/openelsewhere"`, note "Route links to the right browser", icon `/openelsewhere/icon.png`). Update `test_SiteNav.tsx` if it asserts the list.
6. **Link preview:** add `OPENELSEWHERE_META` to `routeMeta.ts`. Generalize the `purserShell` Vite plugin to write a shell for every route in a list (`[PURSER_META, OPENELSEWHERE_META]`), and add the matching two rewrites to `vercel.json` **before** the catch-all. Create `scripts/og/openelsewhere.html` and render `public/openelsewhere/og.png` (1200×630) the same way Purser's is rendered.
7. `npm run lint`, `npm test` and `npm run build` pass. `dist/openelsewhere/index.html` exists with the right OG tags, and `dist/purser/index.html` is unchanged in content.

## 4. Acceptance criteria

- [ ] `/openelsewhere` renders on the Vercel preview, looks at home next to `/purser`, and works at 375 / 768 / 1440 px.
- [ ] Projects menu lists OpenElsewhere with its icon. Purser is unchanged.
- [ ] Download button: with no release it opens the Releases page. With a release it links the DMG directly and shows version + size (prove it with the unit test).
- [ ] View-source of `/openelsewhere` (no JS) has OpenElsewhere's title, description and `og:image`.
- [ ] Lighthouse (mobile) ≥ 90 for Performance, Accessibility, Best Practices, SEO on the preview. Put the scores in the PR.
- [ ] No new runtime dependencies. All images compressed. No analytics.
- [ ] lint, tests and build are green. Purser tests are untouched or still passing.

## 5. How to verify

1. `npm ci && npm test && npm run lint && npm run build`
2. `npm run dev` and open `http://localhost:8080/openelsewhere` and `/purser` (regression check).
3. Push the branch, open the PR, and wait for the Vercel preview. Check view-source of `<preview>/openelsewhere` for the OG tags.
4. Describe the screenshots of the hero and the full page (desktop + mobile) in the PR description, or upload them as PR attachments. **Don't commit review screenshots.**

## 6. Order and dependencies

- Independent of handover C (auto-update). It can run in parallel, in a different repo.
- The download only becomes direct after the owner publishes the first OpenElsewhere release (`scripts/release.sh 1.1.0` in the OpenElsewhere repo). The fallback covers the gap.
- When done, open the PR and stop. Claude reviews it and the preview.
