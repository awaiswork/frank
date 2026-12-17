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
cd ios && xcodebuild test -scheme Frankly -destination 'platform=iOS Simulator,name=iPhone 17'
```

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
- One capture sheet, owned by `MainTabView`; screens open it with `@Environment(\.openCapture)`.
- **Editing an entry does not change its amount.** `PATCH /transactions/{id}` writes `amount_cents` but not `base_amount_cents`, which every report sums, so allowing it would desynchronise the two. Delete and re-add instead, until the endpoint restates the base amount.

## Releasing

1. Bump `CURRENT_PROJECT_VERSION` (build number) for every upload; `MARKETING_VERSION` for each public version.
2. Product → Archive (uses Release → production API) → Distribute App → App Store Connect.
