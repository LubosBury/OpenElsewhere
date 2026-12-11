# Handover E — Settings window background: hard bands through the UI

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> **Start only after handover C (Sparkle auto-update) is merged and the first release (1.1.0) is published.** This fix ships as the first update delivered through Sparkle (1.1.1), which also proves the update pipeline end to end.

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app`.** Team `78QQBJB52G`, notary profile `purser-notary`.
- Branch `fix/window-background` from the latest `main`. Open a PR and don't merge. Claude reviews it.
- Don't commit screenshots. Put them in the PR description only.

## 1. Bug

Owner's report (with screenshots): the window background looks fitted to the first tab only. On **General** and **About** there is a visible lighter rectangle with a hard horizontal bottom edge running across the window at roughly 340 pt from the top, plus a diagonal streak through the translucent rows (e.g. "Buy me a coffee"). On **Rules** the content covers it, so it looks fine there.

## 2. Likely root cause (verify first)

`OEBackground` in `OpenElsewhere/Sources/DesignSystem.swift`:

```swift
RadialGradient(colors: [accent.opacity(bloom), .clear], center: .center, startRadius: 0, endRadius: 380)
    .frame(width: 760, height: 520)      // 520 < 2 × 380 → circle is cut off
    .offset(x: -180, y: -180)            // hard edge lands at y = 520 − 180 = 340
...
RadialGradient(..., endRadius: 340)
    .frame(width: 680, height: 460)      // 460 < 2 × 340 → same problem, bottom-right
```

Each bloom's frame is shorter than its gradient's diameter, so the radial gradient is clipped mid-fade. That leaves a hard horizontal edge, which the translucent `oeSurface` rows then show as streaks.

## 3. Do

1. Reproduce: Debug build, open Settings › General and › About in dark and light mode, and screenshot them ("before").
2. Fix `OEBackground` so the blooms fade out completely inside their frames. Either make each frame at least `2 × endRadius` in both dimensions, or use an `EllipticalGradient` that matches its frame. Keep the intended look (top-left and bottom-right accent glow). Make the background independent of the content height: it must look identical on every tab and at every window size.
3. Check whether any other surface (`oeSurface`, `oeInsetRow`, material backgrounds, the ScrollView's edge effect on macOS 26) adds its own band. If so, fix that too and explain it in the PR.
4. Check the onboarding window and the helper sheets that use `OEBackground` too.

## 4. Acceptance criteria

- [ ] No hard edges or bands on General, Rules or About, in light and dark mode, at the minimum and at a large window size (after screenshots described in the PR).
- [ ] The glow look is visually the same as before apart from the missing edge.
- [ ] Tests pass. Bundle ID unchanged.

## 5. Release

After merge, ship it as **1.1.1** with `scripts/release.sh 1.1.1`, run on the owner's go-ahead. Then confirm that an installed 1.1.0 offers 1.1.1 through "Check for Updates…" and installs it. That is the real-world proof for handover C.
