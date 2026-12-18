# Frankly for iOS

A native SwiftUI client for the same API the web app uses. No third-party packages.

- **Bundle ID** `app.askfrankly.ios` · **iOS 17+** · iPhone, portrait · Swift 6 (strict concurrency)
- Open `ios/Frankly.xcodeproj`. Files dropped into `Frankly/` or `FranklyTests/` are picked up automatically (synchronised folders); there is no file list to maintain.

## Run it

```sh
./dev.sh                          # from the repo root: Postgres + API on :8000
open ios/Frankly.xcodeproj        # then ⌘R on an iPhone simulator
```

Debug builds talk to `http://localhost:8000`, which the Simulator can reach because it shares the Mac's network. Email is the console sender locally, so **sign-up codes appear in the API's log**.

Tests: ⌘U in Xcode, or

```sh
cd ios && xcodebuild test -scheme Frankly -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

The unit tests need no server. `LocalAPIIntegrationTests` drives every feature against `./dev.sh` through the same `API` calls the screens make, and is skipped unless you hand it a verified local account, **which it deletes at the end**:

```sh
TEST_RUNNER_FRANKLY_IT_EMAIL=throwaway@example.com TEST_RUNNER_FRANKLY_IT_PASSWORD=… \
  xcodebuild test -scheme Frankly -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:FranklyTests/LocalAPIIntegrationTests
```

### Debug launch hooks

Compiled out of Release. Pass them as `SIMCTL_CHILD_…` variables to `xcrun simctl launch`, or in the scheme's environment:

| Variable | Effect |
|---|---|
| `FRANKLY_DEBUG_EMAIL` / `FRANKLY_DEBUG_PASSWORD` | sign in on launch (when no session is restored from the cookie) |
| `FRANKLY_DEBUG_SCREEN` | open on a screen: `home`, `activity`, `budgets`, `wealth`, `lending`, `recurring`, `goals`, `insight`, `settings`, `advisor` |
| `FRANKLY_DEBUG_THEME` | `dark` or `light` |

## Structure

```
Frankly/
  App/        entry point, root view (auth → onboarding → shell), the shell: top bar,
              bottom bar with the (+) button, the More sheet, the one capture sheet
  Core/       APIClient (transport, auth, SSE) · API (every endpoint, typed) · Models ·
              Money · Ledger (pure rules ported from the web's lib/) · StatementCSV ·
              Dates · Session
  Design/     Theme (tokens, fonts, light/dark) · Primitives (Card, buttons, fields,
              FlowLayout, MonthSwitcher, tap targets) · MoneyViews · Brand (mark,
              wordmark, ambient field)
  Features/   one folder per screen, named as on the web
FranklyTests/ Money, Ledger, StatementCSV, and the local-API integration test
```

## The theme is the web's

The look is copied token for token from `frontend/src/index.css` and `docs/design/design-system.md`, not reinterpreted:

- **Colours** live in `Design/Theme.swift` as dark/light pairs named exactly as the CSS variables (`paper`, `surface`, `ink`, `ink2`, `muted`, `go`, `wait`, `over`, …). Change a colour on the web, change it here.
- **Fonts** are the web's three, bundled in `Resources/Fonts`: `.display` (Bricolage Grotesque), `.body` (Hanken Grotesk), `.num` (Space Grotesk, tabular). All scale with Dynamic Type through `relativeTo:`.
- **Shapes and motion**: card radius 16, input radius 11, `Animation.frankly` is the web's `--ease-frankly`. Everything that moves checks Reduce Motion.
- **Copy** is the web's own words. The one deliberate difference: features the server has switched off are absent rather than "Coming soon" (App Review guideline 2.1).

## Adding a screen

1. Port the web page into `Features/<Name>/<Name>View.swift` using `Card`, `SectionLabel`, `MoneyText`, `.buttonStyle(.primary/.secondary/.ghost)` and the colour tokens. No raw colours, no system fonts.
2. Add its endpoints to `Core/API.swift` and its types to `Core/Models.swift`. Query parameters go through `query:`, never into the path.
3. Add a case to `Screen` in `App/Shell.swift` (title, icon, destination). If it is AI-backed, gate it on `/features` in the same place the advisor is.
4. Any pure rule it needs goes in `Core/` with a unit test, sabotage-verified.
5. Screenshot it in both themes and at the largest text size.

## Configuration

| Build | `API_BASE_URL` | Used by |
|---|---|---|
| Debug | `http://localhost:8000` | ⌘R in the Simulator |
| Release | `https://api.askfrankly.app` | Archive → TestFlight / App Store |

The URL lives in `Config/Debug.xcconfig` / `Config/Release.xcconfig` and reaches the app through `Config/Info.plist`. Never write it into Swift (the same rule as `VITE_API_URL`). `NSAllowsLocalNetworking` exempts local addresses only; every internet host still needs HTTPS.

## How auth works without any backend change

`/auth/login` returns the access token in the body; the refresh token is the server's httpOnly cookie on `/auth`. `URLSession`'s cookie store keeps it across launches and sends it back by itself. Native apps are not subject to the browser rules that block third-party cookies, so the web's handoff workaround is not needed here. `APIClient` holds the access token **in memory only**, and on a 401 makes one shared `/auth/refresh` and retries once.

## Rules this client keeps (see the root CLAUDE.md for why)

- Money is `Int64` cents end to end; `Money.parseCents` never goes through `Double`. `Money.format` is a hand-written port of `frontend/src/lib/money.ts`, with currency **required**. Keep its table in step with the web's.
- Safe-to-spend is shown only when `income_known`; mood comes only from `/advisor/daily`.
- No response is cached. `URLCache` is off, and a failed reload replaces the figures with an error rather than leaving old ones on screen.
- Lists use the server's `total` / `has_more`.
- Every route to the code screen carries `retryAfter` from a send this app witnessed.
- One capture sheet, owned by the shell; screens open it with `@Environment(\.openCapture)`.
- AI features exist only when `/features` says so: no menu item, no placeholder.
- Amounts are drawn with the web's characters (U+202F grouping, U+2212 minus) but *spoken* through `Money.spoken`, the system's own phrasing of the exact decimal.
- Small controls keep the web's size; `.minimumTapTarget()` (and `.buttonStyle(.tap)`) grows only the touch area to 44×44pt.
- **Editing an entry does not change its amount.** `PATCH /transactions/{id}` writes `amount_cents` but not `base_amount_cents`, which every report sums, so allowing it would desynchronise the two. Delete and re-add instead, until the endpoint restates the base amount.

## Releasing

1. Bump `CURRENT_PROJECT_VERSION` (build number) for every upload; `MARKETING_VERSION` for each public version.
2. Product → Archive (uses Release → production API) → Distribute App → App Store Connect.
