# Releasing Frankly for iPhone — through a friend's Apple Developer account

Tick each box as you go. Who does it is in **bold**: **You**, **Friend** (the account holder), or **Both**.

## 0 · What is already done in the code

- [x] Release build points at `https://api.askfrankly.app`; the debug sign-in and screen hooks are compiled out (checked in the archived binary)
- [x] Bundle ID `app.askfrankly.ios`, version 1.0 (build 1), iPhone only, portrait, iOS 17+
- [x] App icon (1024, opaque), launch colour, bundled fonts with their licences
- [x] `ITSAppUsesNonExemptEncryption = NO`, so there's no export-compliance question on upload
- [x] Privacy manifest (`PrivacyInfo.xcprivacy`): no tracking; `UserDefaults` declared with reason CA92.1
- [x] In-app account deletion, privacy policy link and support link (guideline 5.1.1(v))
- [x] Support page written (`frontend/public/support.html`). **It goes live when PR #36 merges.**
- [x] Six 6.9″ screenshots (1320 × 2868) in `~/Desktop/Frankly App Store screenshots/`
- [x] A Release archive builds clean: `xcodebuild … -configuration Release archive`

## 1 · Blockers to clear before submitting

- [ ] **You** — **make `support@askfrankly.app` receive mail.** `askfrankly.app` has no MX record today, so that address (in the app, the privacy policy and the support page) bounces. Apple's reviewers do write to it. You have two options:
  - **Hostinger** (where the DNS is): hPanel → Emails → set up a forwarder from `support@askfrankly.app` to your inbox, if your plan includes it.
  - **Or** a free forwarder such as ImprovMX: add the two MX records and the SPF TXT record it gives you in Hostinger's DNS zone for the root domain.
  - The root domain is free for this: Resend's records sit on `send.askfrankly.app` and stay untouched.
  - Then send a test email from another account and confirm it arrives.
- [ ] **You** — merge **PR #36** (the iOS app plus the support page). Afterwards, open `https://askfrankly.app/support.html` and check it shows the support page, not the app.
- [ ] **You** — merge **PR #37**. The demo seeder is broken on `main` until it lands.
- [ ] **You** — **create the reviewer account on production.** From `backend/`, with `DATABASE_URL` pointed at Neon:
  `DEMO_PASSWORD='<a new password>' uv run --no-dev python -m app.seed_demo`
  - Use a **new** password. The default is printed in a public repo, so anyone could sign in, or delete the account mid-review.
  - The account is created already verified, so the reviewer needs no email code.
  - It's real production data, which is intended.
  - If it reports the account **already exists**, it keeps its old password, which is the public default. Sign in to the website with that, delete the account in Settings, then run the command again.
- [ ] **You** — sign in to the website as `demo@frankly.app` and check that Home shows a safe-to-spend figure and the month looks populated.

## 2 · Getting you onto your friend's team

> Never use his Apple ID password or his 2FA codes. Sharing them breaks Apple's terms, and a sign-in from a new country can lock his account. Apple has proper roles for this.

- [ ] **Friend** — check his membership type: developer.apple.com → Account → Membership details → *Entity type*.
- [ ] **Friend** — App Store Connect → **Users and Access** → **+**: invite your Apple ID with role **App Manager** (or **Admin**). Under *Developer resources*, tick **Access to Certificates, Identifiers & Profiles**, if the option is shown.
- [ ] **You** — accept the email invite, then in **Xcode → Settings → Accounts**, add your Apple ID. His team should appear under it.
  - **If his team appears:** you can sign and upload from your own Mac (section 4).
  - **If it doesn't** (usually an *Individual* membership, which can't share signing), he does section 4 on his Mac instead. He clones the repo, opens `ios/Frankly.xcodeproj` and follows the same steps. Everything else in this guide can still be done by you in App Store Connect.

**What using his account means — decide this knowingly:**
- The store page lists **his name, or his company's**, as the seller, and he's the legal publisher. The privacy policy says "we"; that is now him and you together, so tell him what it promises.
- In the EU, the App Store requires a **trader status** declaration. If he declares himself a trader, his address and phone number are shown publicly on the EU store page. He answers this, not you.
- You can move the app to your own account later with Apple's **App Transfer**, once you're enrolled. Ratings and reviews come with it. Use the same bundle ID throughout.

## 3 · Creating the app record

- [ ] **Friend or You** — developer.apple.com → Certificates, Identifiers & Profiles → **Identifiers → +** → App IDs → App:
  - description *Frankly*;
  - explicit bundle ID `app.askfrankly.ios`;
  - no capabilities.
  - (Xcode's automatic signing can also create this on the first archive.)
- [ ] **Either** — App Store Connect → Apps → **+ New App**:
  - platform iOS;
  - name **Frankly** (if taken: *Frankly: Honest Money*);
  - primary language English (U.K.);
  - bundle ID `app.askfrankly.ios`;
  - SKU `frankly-ios`;
  - user access Full.

## 4 · Building and uploading

- [ ] Open `ios/Frankly.xcodeproj`, select the **Frankly** target → **Signing & Capabilities**:
  - tick *Automatically manage signing*;
  - Team: **his team**.
- [ ] In the scheme menu at the top, choose **Any iOS Device (arm64)**, not a simulator.
- [ ] **Product → Archive.** The Organizer opens when it finishes.
- [ ] **Distribute App → App Store Connect → Upload.** Keep the defaults: automatic signing, upload symbols.
- [ ] Wait for the "has completed processing" email (15–30 minutes). The build then appears in App Store Connect → the app → **TestFlight**.
- [ ] For every later upload, bump **Build** (target → General → Identity: 1 → 2 → 3 …). App Store Connect refuses a repeated number. Bump **Version** (1.0 → 1.1) only for a new public release.

## 5 · Testing on a real phone first (TestFlight)

- [ ] TestFlight → **Internal Testing → +**: create a group and add yourself. Internal testers need no Apple review.
- [ ] Install **TestFlight** from the App Store on your iPhone, accept the invite and install Frankly.
- [ ] On the phone, against production:
  - sign up with a fresh email (does the code arrive?);
  - sign out and back in;
  - force-quit and reopen (are you still signed in?);
  - log an expense, then check it on the website;
  - delete that throwaway account from Settings.
- [ ] Sign in as `demo@frankly.app` with the new password and check every tab. This is exactly what the reviewer will do.

## 6 · Store listing (App Store Connect → the app → version 1.0)

- [ ] **Screenshots** — upload the six from `~/Desktop/Frankly App Store screenshots/` into the 6.9″ display slot. Smaller sizes are generated from it.
- [ ] **Promotional text** (170 max): `See what's safe to spend today, where this month went, and what you own — told straight, never guessed.`
- [ ] **Subtitle** (30 max): `Money, told straight`
- [ ] **Keywords** (100 max): `budget,spending,expense tracker,safe to spend,money,finance,savings,net worth,budgeting,goals`
- [ ] **Description:**

  ```
  Frankly tells you, honestly, where you stand with money.

  • Safe to spend — what you can still spend this month once budgets, bills and goals are covered. With no income on file, Frankly says so instead of guessing.
  • A daily note on how the month is going, and why.
  • Log a spend in seconds: amount, category, done. Frankly remembers how you usually file things.
  • Budgets that show whether you're ahead of pace, not just over or under.
  • Activity: every entry, searchable, grouped by day.
  • Your month: what came in, what went out, where it went.
  • Wealth: accounts, investments and things you own, with net worth over time.
  • Goals, repeating bills and money lent to friends — tracked, not forgotten.
  • Works in your currency, and logs foreign spending at the rate on the day.
  • Your data is yours: export everything, or delete your account in the app.

  Frankly does not connect to your bank and never moves money. It works from what you tell it.
  Same account on the web at askfrankly.app.
  ```

- [ ] **Support URL:** `https://askfrankly.app/support.html` · **Marketing URL:** `https://askfrankly.app`
- [ ] **App Information:**
  - category **Finance** (secondary: Productivity);
  - content rights: no third-party content;
  - age rating questionnaire: answer *None* or *No* throughout.
- [ ] **Pricing and Availability:** Free; all countries, or start with your own.
- [ ] **App Privacy** → Privacy Policy URL `https://askfrankly.app/privacy.html`, then *Data collection: Yes*, with these four types. Each one is:
  - used for **App Functionality** only;
  - **Linked to the user**;
  - **not** used for tracking.

  | Data type | Why it's collected |
  |---|---|
  | Contact Info → **Email Address** | sign-in, codes, the weekly email |
  | Financial Info → **Other Financial Info** | everything entered in the ledger |
  | User Content → **Other User Content** | questions asked in Ask Frankly |
  | Identifiers → **User ID** | the account ID |

  - Nothing else: no analytics, crash SDK, advertising or location.
  - These answers must match `privacy.html`. If the app changes what it collects, update both.

## 7 · Information for App Review

- [ ] **Sign-in required: Yes.** User name `demo@frankly.app`, password: the new one from section 1.
- [ ] **Ask Frankly** — decide before submitting. Guideline 2.3.1 forbids features hidden from review, and Ask Frankly is switched on per account.
  - **Recommended:** add the demo account's ID to `AI_ALLOWED_USERS` on Render for the review, comma-separated after yours. Render restarts the service on its own; nothing to redeploy. The reviewer then sees it, including the consent screen. Remove it after approval if you like.
  - Find the ID in Neon's SQL editor: `SELECT id FROM users WHERE email = 'demo@frankly.app';`
- [ ] **Notes** — paste:

  ```
  Frankly is a personal budgeting app. It does not connect to banks, hold funds or move money; users record their own entries.

  The review account is pre-verified and holds two months of sample data.

  "Ask Frankly" (More tab) is an AI assistant in a closed trial, switched on per account. It is enabled for this review account. Before the first question it asks for consent and explains that the question and a summary of the user's budgets are sent to Anthropic, as the privacy policy states.

  Account deletion: Settings → Delete account.
  Contact: support@askfrankly.app
  ```

- [ ] **Version release:** choose *Manually release this version*, so you decide the moment it goes live.

## 8 · Submitting

- [ ] Version 1.0 → **Build → +** → choose the processed build → **Add for Review → Submit**.
- [ ] Review usually takes one to two days. Watch the email; replies arrive in App Store Connect → **App Review**.
- [ ] **If rejected:** read the cited guideline and reply in the Resolution Center, or fix and upload a new build (bump Build). Likely questions:
  - **5.1.1(ix)** (regulated financial services): reply that it's a self-entry budget tracker with no bank connection, payments or lending.
  - **2.1** (couldn't sign in): check the demo password still works on the website.
- [ ] **Once approved:** press *Release*, then open the App Store listing on your phone and install it from there.

## 9 · Afterwards

- [ ] Tick the release items in `docs/ios-mvp-checklist.md`.
- [ ] For each new version: bump Version, archive, upload, attach the build to a new version, submit.
- [ ] v1.1 candidates: Google sign-in (which then requires Sign in with Apple, guideline 4.8), and moving the app to your own developer account (App Transfer).
