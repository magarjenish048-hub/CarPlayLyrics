# AFTERGLOW — Zero-Cost Audit

_Ledger of every dependency, service, and account used by this project, per `AFTERGLOW_ZERO_COST_OPENCODE.md` §"ABSOLUTE REQUIREMENT: ZERO COST". Nothing is introduced that costs money or silently becomes paid._

## Summary: **$0 total** — no paid services, no subscriptions, no credit card anywhere in the stack.

## Software & toolchain (development)

| Item | Purpose | Cost | License / Terms | Account needed | Usage limits |
|---|---|---|---|---|---|
| Xcode (via GitHub Actions `macos-15`) | compile, test, archive | **$0** | Apple Xcode license; free GitHub-hosted runners | GitHub account (free) | Public repo → unlimited free Actions minutes (macOS minutes are normally paid but **free for public repositories**) |
| XcodeGen | generate `.xcodeproj` from `project.yml` (brew install in CI) | **$0** | MIT | no | none |
| GitHub + Actions | source hosting, CI, IPA artifacts, releases | **$0** | GitHub Free tier | GitHub account | Public repo: unlimited CI minutes. Private repo would consume 2,000 free min/month (this project is **public** by design) |
| Swift / SwiftUI / UIKit | app code | **$0** | Apple SDK license | no | none |
| Windows + PowerShell | development environment | **$0** | user's OS | no | none |

## Runtime services (app)

| Item | Purpose | Cost | License / Terms | Account needed | Usage limits | Verification |
|---|---|---|---|---|---|---|
| **LRCLIB** (`lrclib.net/api/get`) | synced lyrics (network) + disk-cached | **$0** | Open community API, no key, no billing tier; project states "no rate limits, be reasonable" | **no** | Fair-use only; no documented hard quota | Usage is cache-first (repeat plays hit local disk only). **Exact ToS for embedded display: UNVERIFIED** — see policy note below |
| **Spotify Web API** (`/v1/me/player/currently-playing`) | playback metadata + progress when Apple Music is idle | **$0** | Spotify Developer Terms — free tier, no payment method required to register an app | Free Spotify developer app (Client ID, PKCE — **no client secret, nothing secret in source**) | Standard Web API rate limits; app polls at most every **2 s** and caches | PKCE public-client flow; refresh tokens stored in `UserDefaults` on device only |
| **Apple MediaPlayer** (`MPMusicPlayerController`, `MPMediaQuery`) | now-playing metadata, artwork, library list | **$0** | Apple platform frameworks | Apple ID (free) | Library read requires user's on-device media authorization prompt | Official SDK; no server component |
| **Apple ActivityKit / WidgetKit** | Live Activity + widgets (iPhone, CarPlay dashboard) | **$0** | Apple platform frameworks | no (Apple ID for device) | System-imposed refresh budgets — respected (widget timeline is date-based, zero reload burn) | Official SDK |
| **Apple ASWebAuthenticationSession + CryptoKit** | Spotify PKCE sign-in | **$0** | Apple SDK | no | none | Official SDK |
| Fonts (SF / system rounded) | typography | **$0** | Apple system fonts | no | none | No embedded third-party fonts |

## Accounts summary

- **Required:** GitHub (free) for builds; Apple ID (free, already on the device); optional Spotify developer account (free) for Spotify detection; SideStore/Apple ID for install.
- **Never required:** credit card, paid API key, hosting, database, design assets, SDK subscription.

## Policy notes (honesty clauses)

1. **LRCLIB (UNVERIFIED for this exact use):** the API is free and keyless, but we have not legally verified that every lyric displayed via it is licensed for third-party display. Mitigations already in the architecture:
   - LRCLIB sits behind the provider-independent lyrics layer (`LyricsService`) — it can be switched off without touching the sync engine.
   - User-imported local `.lrc` files are the **spec-preferred, guaranteed-legal** path and are fully supported.
   - The app never scrapes Apple Music/Spotify/web pages, never invents lyrics or timestamps, and shows an explicit "unavailable" state when no lawful source exists.
   - **Action:** if LRCLIB's terms ever disallow this use, disable the provider; the app continues on local imports alone.
2. **Spotify synchronized lyrics are intentionally NOT implemented.** Spotify's current terms do not clearly permit displaying third-party synchronized lyrics alongside their metadata, and the spec forbids assuming permission. Spotify is used only for **metadata + playback position** (allowed by the free Web API); when Spotify is the source, the UI labels synchronization as best-effort.
3. **No silent limits:** GitHub Actions on a public repo is genuinely unlimited-free; the day this repo goes private, CI minutes become a 2,000 min/month free quota (build takes ~4 min, ~300 builds/month — still $0 within quota). This is documented rather than hidden.
4. **Apple/Spotify API changes** are the only realistic breakage risks; no service here can start charging this app without an explicit account/billing action by the user.
