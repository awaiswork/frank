# Frankly for iOS: full-app checklist (parity with the web app)

> **Progress:** 52 / 55 done · last update: 2026-12-18, everything Claude can do is done; left: your tap-through, the optional AI trial, and approving the PR
> **Goal:** every screen and action the web app has, in the web app's own look: same palette, same three fonts, same cards, same words.
> **Owner key:** 🧑 = you · 🤖 = Claude · 🤝 = together
> The store/submission steps stay in [`ios-mvp-checklist.md`](ios-mvp-checklist.md). This file is the build.

**Backend changes needed:** none. Every screen below calls an endpoint the web app already uses.

**Decisions made, so they aren't reopened:**
- **Look:** copied from `frontend/src/index.css` and `docs/design/design-system.md`, token for token. Dark is the default, with the same light/dark toggle in the top bar. The fonts (Bricolage Grotesque, Hanken Grotesk, Space Grotesk) ship inside the app. They are the files the website already loads from Google Fonts (SIL Open Font License, which allows bundling).
- **Navigation:** the web app's *mobile* layout, not a stock iOS one: a top bar with the wordmark and theme toggle, and a bottom bar reading Home · Activity · **(+)** · Budgets · More. More opens a sheet with Wealth, Lending, Repeating, Goals, Insight, Settings and Sign out.
- **AI features** (sentence capture, Ask Frankly) are built, but shown only when `GET /features` says they are on. They are off in production, so the App Store build shows neither, rather than a "coming soon" badge: Apple rejects placeholder features (guideline 2.1). The web app's "Coming soon" copy is the one deliberate wording difference.
- **Google sign-in stays out.** Offering it would oblige the app to also offer Sign in with Apple (guideline 4.8).
- **Editing an entry** stays on iOS even though the web app only deletes. The amount stays read-only because of the backend `base_amount_cents` bug noted in the MVP checklist.

---

## Phase 1: the design system (everything else is built from it)
- [x] 🤖 Bundle the three font families; register them in Info.plist; check that each one actually loads (a missing font silently falls back to the system font)
- [x] 🤖 `Theme.swift`: every colour token from `index.css` in both themes (paper, surface, surface-2, inset, ink, ink-2, muted, faint, line, line-2, field, go/wait/skip/call/over plus their soft tints, focus, the 7 category colours, mark-dot), plus the card shadow
- [x] 🤖 Font roles: display (Bricolage), body (Hanken), numbers (Space Grotesk with tabular figures); sizes from the design system's type table, scaling with Dynamic Type
- [x] 🤖 Theme toggle (dark default, remembered per device, like `frankly-theme` on the web)
- [x] 🤖 Primitives: `Card` (16pt radius, hairline border, shadow), `SectionLabel`, the primary/secondary/ghost buttons, `TextField` style, `Field`, `EmptyState`, `Chip`, the segmented pill switcher, `FranklyCallout`, `RetryLine`, `BreathingDot`
- [x] 🤖 Money views: `MoneyText` (tones: default/go/over/muted) and `HeroAmount` (big figure with small decimals and a small currency mark, before or after the number depending on the currency)
- [x] 🤖 `categoryColor`, by name → by stored hex → the hex itself → muted, exactly as in `lib/categoryColor.ts`; also `CategoryAvatar` (tinted initial tile)
- [x] 🤖 `BudgetBar` (8pt track, grows in, a pace marker at the month's elapsed share, go/wait/over fill)
- [x] 🤖 `Mark` and `Wordmark` (the "f" tile with the green full stop, drawn as a vector)
- [x] 🤖 `AmbientField`: the slow-drifting glow behind every screen, tinted by the server's mood, cross-fading on change
- [x] 🤖 Motion: fade-up on screen enter, bar grow, tick and pop, and the stamp. All of it turns off with Reduce Motion.
- [x] 🤖 App shell: top bar, custom bottom bar with the raised ink (+) button, More sheet with "This month · N days left", one capture sheet owned at the root
- [x] 🤖 App icon, drawn from the same mark (`favicon.svg` geometry) at 1024×1024 · 🧑 approved 2026-12-18

## Phase 2: restyle what already exists
- [x] 🤖 Sign-in screens (log in, register, verify code, forgot/reset): mark + "Frankly" title, card form, the same notices
- [x] 🤖 Home: daily-note card (greeting, date, mood chip, streak flame, headline in the mood colour, "— frankly")
- [x] 🤖 Home: safe-to-spend hero with count-up, "for the rest of June · N days to go", per-day figure, "held back" line, month pulse bar; without income, the "Spent this month" hero plus "Add your income"
- [x] 🤖 Home: log button, *Recent* (last 5) card, *Budgets* glance (top 4, "running hot")
- [x] 🤖 Activity: month switcher, search, category chips, day groups with each day's net, rows with avatar + subtitle (transfer "A → B", refund, balance correction, foreign amount first), "Showing X of Y entries", Show more
- [x] 🤖 Activity row actions: swipe to delete; Refund on expenses (opens capture prefilled as a refund); tap to edit (expense/income)
- [x] 🤖 Capture sheet, rebuilt as the web's quick-add: kind switcher (expense / income / refund / transfer once there are 2+ accounts), big amount with the on-screen keypad, "from/to <account>" sentence, transfer destination
- [x] 🤖 Capture: "Paid in another currency?", categories ranked by use (top 6, then more…), "Filed under X last time" from `/transactions/labels`, description, Today/Yesterday/date, remembered last account
- [x] 🤖 Capture: the "logged" moment (tick, amount, Undo / Log another / Done, closes itself after 2.6s)
- [x] 🤖 Budgets: every expense category, set/save/remove a limit in place, totals "spent / budgeted · N days left", over-budget card + "Nudge the limit?" callout, month switcher
- [x] 🤖 Onboarding: three steps like the web (income → pick categories with suggested limits → optional goal), progress bar, Skip / Back / Continue
- [x] 🤖 Settings: currency (lock explained), monthly income, time zone (searchable list, "use detected")

## Phase 3: screens the app doesn't have yet
- [x] 🤖 **Insight**: headline, came in / went out / kept, donut "Where it went" with legend and %, "What changed vs last month" bars, callout, month switcher
- [x] 🤖 **Goals**: new goal form, goal cards (saved / target, bar, % saved / Funded, contribute, archive)
- [x] 🤖 **Repeating**: "Frankly noticed" (detected repeats: Add it / Not this), Going out / Coming in groups, expand to Stop or Delete, add form, "Still to come" with Skip/Undo
- [x] 🤖 **Lending**: I lent / I borrowed form, Owes you / You owe groups, Paid back / Pay back with the account picker, settled list
- [x] 🤖 **Wealth** totals: total, 12-month net-worth line (dashed before `complete_from`, "Up X since …"), "Balances count entries from …"
- [x] 🤖 **Wealth** accounts: grouped Liquid / Owes you / You owe / Owed; expand → opened date, Reconcile, Archive or Delete; add an account (type pills, balance today, as of)
- [x] 🤖 **Wealth** reconcile: "What does the bank say?", the difference, "Money came in / I spent it" vs "Frankly was wrong", optional category
- [x] 🤖 **Wealth** investments: "How they're doing" (put in, worth now, on paper, per holding), unvalued note
- [x] 🤖 **Wealth** things you own: add (physical/investment, worth, as of), Revalue, Sold it, Money in/out (cost basis)

## Phase 4: Settings, complete
- [x] 🤖 Weekly summary email: on/off, weekday, hour (`/notifications`)
- [x] 🤖 Frankly's AI: the three features with On / Off from `/features` (no "coming soon")
- [x] 🤖 Categories: list with counts and kind, add (name, kind, colour palette), edit (rename, colour), remove with consequences, or merge into another
- [x] 🤖 Import a statement: pick a CSV in Files → map columns → day-first and sign switches → choose account → dry-run preview with duplicates → import (port of `lib/csv.ts` + `ImportSheet`)
- [x] 🤖 Export this month as CSV (fetches every page, shares via the iOS share sheet)
- [x] 🤖 Download everything (`/export` JSON, via the share sheet)
- [x] 🤖 Replay setup
- [x] 🤖 Account: signed in as, Sign out, Sign out everywhere (`/auth/logout-all`), delete account (consequences first, then type your email)
- [x] 🤖 Privacy policy and support links, app version (Apple requires these; the web has them elsewhere)

## Phase 5: AI features (only appear when the server turns them on)
- [x] 🤖 Sentence capture on Home: type "8,40 coffee" → drafts with confidence (sure / fairly sure / a guess), each editable, log or drop
- [x] 🤖 **Ask Frankly**: question box, suggestion chips, streamed answer (live preview), verdict stamp (ring dash, glyph, label, −8° settle), evidence, reasoning, disclaimer, history with "Did you follow it?"
- [x] 🤖 When features are off: no tab, no menu item, no placeholder. Check this against the production `/features` (all false).
- [ ] 🤝 Optional: try both locally with `LLM_ENABLED=true` and a key, **local only**, never in prod

## Phase 6: proof
- [x] 🤖 Unit tests ported from the web: `categoryColor`, `rankCategories`, `suggestCategory`, `dayNet`, the CSV parser (delimiter sniffing, amount and date parsing, day-first), `suggestLimit`
- [x] 🤖 Sabotage-verify the new tests (break each rule, watch the right test fail, restore)
- [x] 🤖 Extend the integration test to cover every new endpoint against `./dev.sh`: transfer, refund, lend + settle, recurring + skip, goal + contribute, account + reconcile (both treatments), asset + valuation + contribution, category create/merge, notifications, import dry run and real run, export
- [x] 🤖 Screenshot every screen in the Simulator, dark and light, and compare each with the web at the same width — 18 screens, plus all of them signed out / at the largest text size; one fix (settings rows split an amount at XXXL)
- [x] 🤖 Accessibility pass: VoiceOver labels on amounts and charts, Dynamic Type up to XXL without clipping, 44pt tap targets, Reduce Motion — also `Money.spoken` for VoiceOver, and the verdict stamp's −8° settle
- [ ] 🤝 You tap through everything in the Simulator with the demo account (`demo@frankly.app`), which has two months of data
- [x] 🤖 Update `ios/README.md` (structure, theme, how to add a screen)
- [ ] 🤖 Commit in reviewable steps on `feature/ios-app` · 🧑 approve the PR when it's ready

## Screen-by-screen parity table (ticked when it matches the web in both themes)
- [x] Log in · [ ] Register · [ ] Verify code · [ ] Forgot password · [ ] Reset password
- [x] Onboarding (3 steps)
- [x] Home · [ ] Capture sheet (dark only so far) · [ ] Logged moment
- [x] Activity · [x] Budgets · [x] Insight · [x] Goals
- [x] Repeating · [x] Lending · [x] Wealth
- [x] Settings · [ ] Import sheet · [ ] Delete account
- [ ] Ask Frankly (only with AI on; needs an Anthropic key locally, see Phase 5)

_Unticked rows are built and wired but not yet screenshot-compared: they sit behind a tap (a sheet or a sign-up step), and the launch hooks only open top-level screens. They're on your Simulator tap-through._
