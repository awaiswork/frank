# Frankly for iOS: MVP checklist

> **Progress:** Day 1 of 5 · 32 / 74 done · last update: seeder and dev.sh fixed
> **Goal:** submit to App Review by Day 5 (live around Day 6–7, after review).
> **Owner key:** 🧑 = you · 🤖 = Claude · 🤝 = together

**Scope (in):** register → verify code → login · forgot/reset password · Home (daily note, safe-to-spend, month totals) · transactions (paged list, add/edit/delete) · budgets · settings (currency, income, timezone, log out, delete account, privacy link)

**Scope (out of the MVP):** now being built. See [`ios-full-app-checklist.md`](ios-full-app-checklist.md) for full parity with the web app, theme included.

**Backend changes needed:** none. The only web addition is `frontend/public/privacy.html`.

**Known backend bug, found while building this (not blocking):** `PATCH /transactions/{id}` changes `amount_cents` but not `base_amount_cents`, which every report sums, so an edited amount would leave totals wrong without any error. The web app never edits transactions, so it has never shown. The iOS app avoids it: editing an entry can't change the amount (delete and re-add instead). A proper fix is a small backend PR.

---

## Day 0: start the slow steps now
- [x] 🤖 Dev toolchain: Node 22, `gh`, Docker Desktop, backend and frontend packages; `./dev.sh` runs
- [ ] 🧑 Enroll in the **Apple Developer Program** as an *Individual* at developer.apple.com/programs ($99, Apple ID needs 2FA). Approval can take up to 48h.
- [x] 🧑 Install **Xcode** from the Mac App Store (~15 GB)
- [x] 🧑 After installing, run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` and `sudo xcodebuild -license accept`
- [x] 🤖 Download the iOS Simulator runtime
- [ ] 🧑 Xcode → Settings → Accounts → sign in with your Apple ID
- [ ] 🧑 iPhone: Settings → Privacy & Security → **Developer Mode** on
- [ ] 🧑 Start gathering store material: 1024×1024 app icon, subtitle, short description
- [ ] 🧑 **Confirm a support email that someone reads.** The app and privacy page currently say `support@askfrankly.app`; App Review checks it.

## Day 1: skeleton, networking, auth
- [x] 🤖 Create branch `feature/ios-app` and this checklist
- [x] 🤖 Swift sources in `ios/Frankly/` (App / Core / Features layout)
- [x] 🤖 `ios/.gitignore` (xcuserdata, DerivedData, *.xcuserstate)
- [x] 🤖 `Models.swift` mirroring `backend/app/schemas.py`
- [x] 🤖 `APIClient`: Bearer token, single-flight `/auth/refresh` on 401, then retry
- [x] 🤖 `Session`: access token in memory only, restore via `/auth/refresh` on launch, `remember_me: true`
- [x] 🤖 Auth screens: Login, Register, VerifyCode (countdown from `retryAfter`), Forgot → verify-reset-code → Reset
- [x] 🤖 Logout (`POST /auth/logout`)
- [x] 🤖 Xcode project generated at `ios/Frankly.xcodeproj` (bundle `app.askfrankly.ios`, iOS 17, Swift 6). **Builds with 0 errors, 0 warnings.** No "New Project" step needed.
- [x] 🤖 Build settings: `API_BASE_URL` from `ios/Config/*.xcconfig` (Debug → `http://localhost:8000`, Release → `https://api.askfrankly.app`), `NSAllowsLocalNetworking` (local addresses only)
- [x] 🤖 Test against `./dev.sh` through the app's own `Session`/`APIClient` (`LocalAPIIntegrationTests`): sign in, expired token renewed from the cookie, relaunch restores the session, delete account. Sabotage-verified.

## Day 2: core money screens
- [x] 🤖 `Money.swift`: port of `formatMoney` (NBSP before the symbol, U+202F grouping, U+2212 minus, currency required)
- [x] 🤖 `Money` unit tests (11/11 pass in the iOS Simulator), and amount string → cents parsing (never through `Double`)
- [x] 🤖 Root `TabView`: Home · Transactions · Budgets · Settings
- [x] 🤖 A single add-transaction sheet, owned at the root
- [x] 🤖 **Home**: `/advisor/daily` and `/insights/summary`, gated on `income_known`, pull to refresh
- [x] 🤖 **Transactions**: paged list (`has_more`/`total`), grouped by date, swipe to delete, tap to edit
- [x] 🤖 **Add/edit sheet**: kind, amount, category, account, date, note
- [x] 🤖 Loading, empty and error states, plus a "waking up the server…" message for cold starts
- [x] 🤖 API test: add and delete an entry, budget sees the spend, Home shows income known
- [ ] 🧑 Tap through the screens yourself in Xcode (⌘R) and check they look right. Local test account: `test@example.com` / `frankly-test-2026`

## Day 3: budgets, settings, Apple requirements
- [x] 🤖 **Budgets**: list with limit vs. spent, set (`PUT`) and remove (`DELETE`)
- [x] 🤖 **First-run onboarding**: currency and monthly income (the web asks for no account either; budgets are set in the Budgets tab)
- [x] 🤖 **Settings**: currency (locked when `currency_locked`), income, timezone, privacy link, support email, log out
- [x] 🤖 **Delete account**: confirmation, then `DELETE /me`, then sign out *(Apple 5.1.1(v))*
- [ ] 🤝 Accessibility check in the Simulator: Dynamic Type, VoiceOver on amounts, dark mode (built with system styles, so it needs a check, not a build)
- [x] 🤖 Draft `frontend/public/privacy.html`
- [x] 🧑 Approve pushing the privacy page to `main`, which deploys it to `askfrankly.app/privacy.html`
- [ ] 🤝 Check that the privacy URL loads in a browser *(pushed as 115ebb2 and CI is green, but Vercel was still serving the old build after 10 min: check the Vercel dashboard)*

## Day 4: App Store Connect and TestFlight
- [ ] 🧑 Confirm the Developer Program enrollment is approved
- [ ] 🤝 App icon (1024×1024) in the asset catalog
- [x] 🤖 Info.plist: `ITSAppUsesNonExemptEncryption = NO`
- [ ] 🧑 App Store Connect → My Apps → **+ New App** (bundle `app.askfrankly.ios`, SKU `frankly-ios`)
- [ ] 🧑 Xcode → Signing & Capabilities → choose your Team, automatic signing on
- [ ] 🧑 Product → Archive → Distribute → App Store Connect → Upload
- [ ] 🧑 Install from **TestFlight** on your iPhone (this runs against production with real data)
- [ ] 🤝 Listing: name, subtitle, description, keywords, category **Finance**, support URL, privacy URL, price Free
- [ ] 🧑 Age rating questionnaire
- [ ] 🧑 App Privacy answers: Email + Other financial info, linked to the user, used for app functionality, **no tracking**
- [ ] 🤝 Screenshots: 6.9" (1320×2868) from the iPhone Pro Max simulator, using the demo account
- [x] 🤖 Fix `seed_demo.py` (branch `fix/seed-demo-and-dev-logs`, with a test; PR pending your OK). Locally it seeds `demo@frankly.app` / `frankly-demo-2026`.
- [ ] 🧑 After that PR merges, run the seeder against production (`DATABASE_URL` → Neon) with a private `DEMO_PASSWORD`, not the default in the repo
- [ ] 🧑 Reviewer account: a **verified** `demo@frankly.app` on production with data, and a password you can share
- [ ] 🧑 Put the demo credentials in App Review Information

## Day 5: harden and submit
- [ ] 🤝 Device bug bash: airplane mode
- [ ] 🤝 Device bug bash: server cold start (~30s)
- [ ] 🤝 Device bug bash: access token expiry (wait 15+ min, then use the app)
- [ ] 🤝 Device bug bash: kill and relaunch, still signed in
- [ ] 🤝 Device bug bash: delete a throwaway account end to end
- [ ] 🧑 Bump the build number, archive, upload
- [ ] 🧑 **Submit for Review**
- [ ] 🤖 README `ios/` section and CLAUDE.md iOS notes
- [ ] 🧑 Approve opening the PR for `feature/ios-app`

## Before you submit: rejection risks
- [ ] Account deletion is reachable in the app (5.1.1(v))
- [ ] The reviewer can sign in with the demo account, which is verified and has data (2.1)
- [ ] The app feels native: tabs, sheets, swipe actions (4.2)
- [ ] The privacy URL is live and matches the App Privacy answers
- [ ] No AI/advisor UI and no placeholder text anywhere

## Rules the app must keep (from CLAUDE.md)
- [ ] Money is `Int64` cents. No `Double` anywhere in the money path.
- [ ] `formatMoney` takes a required currency and uses the hand-written table, not `NumberFormatter`
- [ ] Safe-to-spend is shown only when `income_known` is true
- [ ] Mood comes only from the server; nothing on the client computes it
- [ ] API responses are never cached to disk
- [ ] Lists use `total`/`has_more` from the server
- [ ] Every route to the code screen passes `retryAfter`
