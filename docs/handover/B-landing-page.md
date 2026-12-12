# Handover B — Landing page with DMG download

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Background: [`00-review.md`](00-review.md) (Czech) and the repo `README.md`.

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it. (The page doesn't need it, but don't touch it if you edit any app or config file.)
- Work on a branch `feature/landing-page` and open a **pull request** against `main`. Do not merge. Claude reviews it and sends it back with fixes.
- Keep it simple: **static HTML + CSS, no framework, no build step, no JS bundler, no analytics, no cookies, no third-party trackers or fonts from CDNs.** The product promises "no telemetry", and the page must too.

## 1. Goal

A one-page site where anyone can understand what OpenElsewhere does in 10 seconds and download the latest notarized DMG with one click.

## 2. Context

- OpenElsewhere is a free, MIT-licensed macOS menu-bar app (macOS 26+). It becomes the default "browser" and forwards each link to the browser **and profile** you choose, based on the source app and/or the site. Supports Safari, Chrome/Brave/Edge/Vivaldi/Opera, Firefox, Arc, Dia.
- After handover A, every GitHub release carries a stable asset, so this URL always serves the newest DMG:
  `https://github.com/LubosBury/OpenElsewhere/releases/latest/download/OpenElsewhere.dmg`
  If A hasn't shipped yet, build the page anyway and use this URL. It starts working with the first release.
- Visual language: `docs/design-system/` (tokens in `design/colors.css`, `typography.css`, `spacing.css`, `effects.css`; icon SVGs in `docs/design-system/icon/`). Reuse these tokens. Light and dark via `prefers-color-scheme`.
- Hosting: **GitHub Pages from this repo**, deployed by GitHub Actions from a `site/` folder. Default URL: `https://lubosbury.github.io/OpenElsewhere/`. A custom domain is optional and decided by the owner later. Support it by documenting how to add `site/CNAME`, but don't create one.

## 3. Work items

1. `site/index.html`, `site/styles.css`, and `site/assets/` (icon SVG/PNG, 1–2 screenshots, favicon, `og-image.png` 1200×630).
   - Copy the CSS tokens you need into `site/styles.css`. Don't link into `docs/`, because Pages only serves `site/`.
   - Screenshots: if none exist in the repo, leave clearly marked placeholders (`assets/screenshot-settings.png`) and list them in the PR as "owner to supply". Don't fake them.
2. Content, in this order:
   - **Hero:** icon, name, one-line pitch ("Open every link in the right browser — and the right profile."), a primary **Download for Mac** button (the URL above), and a small "macOS 26 or later · Free & open source" line under it.
   - **How it works:** 3 short points (pick a source app or site → pick a browser and profile → links go there; everything else falls back to your default).
   - **Supported browsers:** a simple list with a profile-support note per family (Safari profiles need Accessibility permission; Arc picks the active space).
   - **Install:** 3 steps (download → drag to Applications → open and click "Make it Default"). Mention the one-time permission prompts (Automation for Arc/Dia/Safari, Accessibility for Safari profiles) so users aren't surprised.
   - **Privacy:** "No accounts, no analytics. Rules stay on your Mac." Link to `PRIVACY.md` on GitHub. (After handover C, add: "checks GitHub for updates".)
   - **Footer:** GitHub repo link, releases/changelog link, GitHub Sponsors (`https://github.com/sponsors/LubosBury`), MIT license.
3. Meta: `<title>`, description, Open Graph + Twitter card tags, `theme-color`, favicon, `lang="en"`.
4. Accessibility: semantic landmarks, alt text, visible focus, WCAG AA contrast in both themes, works without JS.
5. Deployment: `.github/workflows/pages.yml` using the official `actions/configure-pages`, `actions/upload-pages-artifact` (path `site`) and `actions/deploy-pages`. Trigger on push to `main` touching `site/**`, plus `workflow_dispatch`. Permissions: `pages: write`, `id-token: write`, `contents: read`.
6. README: add the landing page link at the top, and make "Download" point to it.
7. A short `site/README.md`: how to preview locally (`python3 -m http.server -d site`) and how to add a custom domain (create `site/CNAME`, set DNS, enable HTTPS in repo settings).

## 4. Acceptance criteria

- [ ] `site/` is pure static files: no `package.json`, no build.
- [ ] The Download button points exactly to `…/releases/latest/download/OpenElsewhere.dmg`.
- [ ] Lighthouse (mobile) ≥ 95 for Performance, Accessibility, Best Practices, SEO.
- [ ] No external requests besides GitHub links the user clicks (check the DevTools Network tab: zero third-party requests on load).
- [ ] Looks right at 375 px, 768 px and 1440 px, in light and dark mode.
- [ ] The Pages workflow deploys successfully. The owner may first need to set **Settings › Pages › Source: GitHub Actions**; say so in the PR if the deploy fails for that reason.

## 5. How to verify

1. `python3 -m http.server -d site 8000`, then open `http://localhost:8000` and check both themes and all three widths.
2. Run Lighthouse in Chrome DevTools and paste the scores into the PR.
3. After merge: open the Pages URL and click Download. Once a release exists, it downloads `OpenElsewhere.dmg`.
4. Put desktop and mobile screenshots of the page in the PR.

## 6. Order and dependencies

- Needs the stable DMG URL defined in **handover A** (A6). It can be built in parallel with A; the link starts working at A's first release.
- Independent of **handover C**. When C ships, add the one-line privacy note about update checks.
- When done, open the PR and stop. Claude reviews it.
