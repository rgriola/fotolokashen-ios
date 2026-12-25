# fotolokashen iOS v1.6.3

iOS companion app for fotolokashen — a camera-first location scouting app for photographers and film crews.

**Production URL**: https://fotolokashen.com  
**Status**: ✅ Active Development | Build: Passing  
**Last Updated**: December 25, 2026

---

## Overview

The fotolokashen iOS app allows users to quickly capture photos with GPS coordinates, automatically geocode addresses, and upload locations to the fotolokashen platform. Designed for field use by photographers, videographers, and location scouts.

---

## Feature Summary by Version

### Unreleased
- 📍 **Location Web Parity (Phases 1–6, implementation complete)** — iOS now matches the web contract for create/edit fields, photo management, owner/public/follower detail projections, visibility, and temporary share links. Live cross-platform and device acceptance remains in Phase 7.
- 📝 **Location Editing** — Create/edit payloads preserve false, zero, cleared nullable fields, legacy values, separate save/location IDs, and assessment omission semantics.
- 📷 **Photo Management** — Native editor supports camera/library additions, captions, primary selection, staged removal, partial-save recovery, and uncertain-write refresh.
- 🔎 **Location Detail** — Owner, public, and follower projections are separated and refreshed safely; legacy `details` is restored as Location Details; unsupported friend-only contacts remain blocked on the server contract.
- 🔗 **Location Sharing** — Create, list, revoke and open temporary links, with preview/full authorization separation and signed-photo expiry handling.
- ♿ **Accessibility & Dynamic Type (in progress)** — Icon controls now have accessible labels; the map has a region description; large-text login content scrolls and wraps; map controls scale and permission rows reflow. Login text and action reachability were verified at `.accessibility3` and `.accessibility5`; VoiceOver and the remaining screen audits are still open.
- 🐛 **Auth Fix** — A single 401 no longer logs the user out; `APIClient` refreshes the access token and retries once before invalidating the session
- 🐛 **People Search Fix** — Discover search was silently failing on every query (unauthenticated request + a response model mismatch); both are corrected and search now returns results
- 🐛 **Photo Gallery Fix** — Inline and full-screen selection stays valid as photos are removed or reloaded
- ⚙️ **Release Configuration** — The app target now reads its local Release xcconfig, with built-app configuration checks

### v1.6 — Camera & Upload Pipeline Hardening (May 2026)

- 🎞️ **EXIF Preservation** — Camera captures raw `Data` (not re-encoded `UIImage`), preserving ISO, aperture, lens, and GPS metadata through the upload pipeline
- 📷 **Flip Camera** — Front/back camera toggle button next to the shutter
- ⚡ **Flash Control** — Auto/On/Off flash toggle in top bar (Apple-style, yellow when active)
- 🔄 **Transition Overlay** — Smooth "Preparing photos…" overlay prevents abrupt Library-from-Camera dismissal
- 🚀 **Concurrent Photo Loading** — `TaskGroup`-based parallel photo loading in `PhotoPickerView` (replaces sequential I/O)
- 🛑 **Race Condition Fix** — Deferred picker dismissal + full-screen blur overlay prevents premature UI teardown
- 🐛 **Edit Details Fix** — `details` field (from Create form) now correctly round-trips to Edit view via `UpdateLocationRequest`
- 🔧 **Photo Pipeline** — `PhotoPickerViewModel` compresses selected photos through `PhotoCompressionService`

### v1.5.1 (April 2026)

- 🐛 **OAuth Loop Fix** — `prefersEphemeralWebBrowserSession = true` eliminates Safari cookie contamination; unified `redirect_uri` to `fotolokashen://oauth-callback`

### v1.5.0 (April 2026)

- ⚙️ **Profile & Settings Restructure** — App Settings (Preferences + Permissions) surfaced directly on Profile tab
- 📱 **About Screen** — Dedicated `AboutView` with version, build, legal links
- 🔒 **Account & Security** — Personal Details card; Edit Profile sheet
- 📝 **Create Location Overhaul** — Required Name + Details fields with char limits; postal address format; real-time validation; URL injection prevention
- 🔐 **Auto-login after email verification** — Deep link `fotolokashen://email-verified?token=` triggers auto-login

### v1.4.1 (February 2026)

- 🔧 **Unified `LocationDetailView`** — Single view handles owner mode and read-only mode
- 🎨 **`AppIcons.swift`** — 45+ centralized SF Symbol constants
- 🗺️ **Address → Map Tab** — Tapping address navigates to in-app Map instead of Apple Maps

### v1.4.0 (February 2026)

- 👥 **People Search** — Discover/Following/Followers tabs with typeahead search
- 🤝 **Follow System** — Follow/unfollow users, public profiles, followers/following lists
- 🗺️ **Friends' Locations** — Purple markers on map for people you follow
- 🔗 **Deep Linking** — Custom URL scheme + Universal Links

### v1.3.0 (February 2026)

- ✏️ **Full Location Editing** — All fields including production notes, entry point, parking, access
- ⭐ **Personal Enrichment** — Favorites, ratings, tags, captions
- 🗑️ **Photo Deletion** — Mark for deletion on save
- 🏷️ **Type Filtering** — Horizontal filter chips on location list

### v1.2.0 (February 2026)

- 👤 **Profile & Settings** — Avatar/banner upload, privacy controls, full profile editing

### v1.0–v1.1 (January–February 2026)

- ✅ Core camera capture, GPS tagging, auto-geocoding
- ✅ OAuth2 + PKCE authentication
- ✅ Google Maps with custom markers and clustering
- ✅ Secure server-mediated photo upload (virus scan, HEIC/TIFF conversion, EXIF sanitization)

---

## Tech Stack

| Technology        | Purpose                                        |
| ----------------- | ---------------------------------------------- |
| SwiftUI           | Declarative UI framework                       |
| Swift Concurrency | async/await + TaskGroup for networking and I/O |
| AVFoundation      | Camera capture and raw photo data              |
| PhotosUI          | PHPickerViewController for library             |
| Google Maps SDK   | Map display and clustering                     |
| Apple CLGeocoder  | Address lookup (primary)                       |
| ImageKit          | Cloud image storage                            |
| SwiftData         | Local caching (iOS 17+)                        |
| Keychain          | Secure token storage                           |
| os.Logger         | Structured logging (debug builds)              |

---

## Project Structure

```
fotolokashen-ios/
├── fotolokashen/
│   └── fotolokashen/
│       ├── fotolokashenApp.swift           # App entry point
│       ├── ContentView.swift               # 5-tab layout
│       ├── Views/
│       │   ├── CameraView.swift            # Camera: zoom, focus, exposure, flip, flash, GPS
│       │   ├── Camera/
│       │   │   └── CameraHUDComponents.swift  # Focus square, exposure slider, zoom dial, GPS badge
│       │   ├── CameraPreview.swift         # AVCaptureVideoPreviewLayer wrapper
│       │   ├── CreateLocationView.swift    # Create form: photos, location info, production date
│       │   ├── EditLocationView.swift      # Full location edit form (incl. details field fix)
│       │   ├── MapView.swift               # Google Maps + friends' locations toggle
│       │   ├── LocationListView.swift      # Searchable list with type filter chips
│       │   ├── LocationDetailView.swift    # Unified view (owner + read-only modes)
│       │   ├── LocationRow.swift           # List row with share button
│       │   ├── LocationClusterItem.swift   # GMUClusterItem + renderer
│       │   ├── ProfileView.swift           # Profile hub + App Settings (Preferences, Permissions)
│       │   ├── PublicProfileView.swift     # Other users' profiles
│       │   ├── PeopleSearchView.swift      # Discover/Following/Followers tabs
│       │   ├── FollowListView.swift        # Paginated followers/following list
│       │   ├── AboutView.swift             # App version, build, legal links
│       │   ├── AccountSecurityView.swift   # Personal details + Edit Profile
│       │   ├── PhotoPickerView.swift       # PHPicker wrapper (concurrent TaskGroup loading)
│       │   ├── PhotoPickerViewModel.swift  # Photo loading, compression, pipeline ingestion
│       │   ├── PhotoGridView.swift         # Horizontal thumbnail strip with stage overlays
│       │   ├── PhotoSpreadMapView.swift    # GPS distribution map (LocationDetailView)
│       │   ├── LocationDetailSubviews.swift # PhotoGallery, SectionHeader, DetailRow
│       │   └── ProfileHeaderComponents.swift # Banner, Avatar, StatItem, FormField, ImagePicker
│       ├── Services/
│       │   ├── AppColors.swift             # Semantic color tokens
│       │   ├── AppIcons.swift              # 45+ SF Symbol constants
│       │   ├── Networking/
│       │   │   └── DebugLog.swift          # dlog() → os.Logger routing
│       │   ├── Camera/
│       │   │   ├── CameraService.swift     # AVFoundation: capture, flip, flash, raw Data output
│       │   │   └── CameraSessionViewModel.swift  # Multi-capture session, disk writes
│       │   ├── Photo/
│       │   │   ├── PhotoUploadQueue.swift          # Concurrent retry-capable upload queue
│       │   │   ├── PhotoCompressionService.swift   # Batch compression
│       │   │   ├── SessionCapture.swift            # Disk-backed photo + raw EXIF extraction
│       │   │   ├── EXIFExtractor.swift             # EXIF parsing from raw Data
│       │   │   └── GPSSpreadAnalyzer.swift         # GPS spread analysis for multi-photo
│       │   ├── Locations/
│       │   │   ├── LocationStore.swift             # Shared state + mapFocusLocation
│       │   │   ├── LocationService.swift           # CRUD + updates
│       │   │   ├── LocationRepository.swift
│       │   │   └── GeocodingService.swift          # Dual geocoding (Google → Apple fallback)
│       │   ├── CreateLocation/
│       │   │   └── CreateLocationViewModel.swift
│       │   ├── EditLocation/
│       │   │   └── EditLocationViewModel.swift     # incl. details field round-trip
│       │   ├── LocationTypeColors.swift            # 15 type→color mappings
│       │   ├── MarkerIconGenerator.swift           # Custom + social markers
│       │   ├── UserService.swift                   # Profile CRUD + avatar/banner upload
│       │   ├── SyncService.swift                   # Download + upload queued photos
│       │   ├── FollowService.swift                 # Follow/unfollow, profiles, social locations
│       │   ├── DeepLinkManager.swift               # Deep link routing
│       │   ├── NetworkMonitor.swift                # NWPathMonitor connectivity
│       │   ├── StaticMapHelper.swift               # Static map image generation
│       │   └── DataManager.swift                   # SwiftData container (iOS 17+)
│       └── Models/
│           ├── Location.swift              # Location + UserSave models + UpdateLocationRequest
│           ├── Photo.swift                 # Photo models + PipelinePhoto
│           ├── User.swift                  # User + privacy/profile request types
│           ├── Social.swift                # PublicUser, FollowStatus, MapSocialLocation, etc.
│           └── OAuthToken.swift
├── Config.plist                            # API config (gitignored)
├── CHANGELOG.md                            # Version history
├── README.md                               # This file
└── docs/
    ├── API.md                              # ⚠️ Partially stale — see notes in file
    ├── AUTHENTICATION_FLOW.md              # OAuth2 + PKCE flow details
    ├── IOS_PHOTO_UPLOAD_SECURITY_REVIEW.md # Upload security audit
    ├── PRODUCTION_DATE_API.md              # Production date field spec
    ├── APP_ICON_SETUP.md                   # App icon configuration
    └── archive/                            # Historical docs (do not delete)
```

---

## Getting Started

**CI notes updated:** December 23, 2026, 1:20 PM EST

### GitHub checks

The iOS CI workflow builds and runs the unit-test target on an iPhone simulator.
It uses ad-hoc simulator signing so Keychain tests have their required
entitlements; no signing certificate is needed. It does not run UI tests or
exercise production services. CI uses placeholder Maps configuration and an
invalid backend address; no application credentials are required.

The Swift CodeQL workflow performs a separate, manually specified simulator
build. Before using it, switch this repository from CodeQL default setup to
advanced setup: default setup blocks uploads from custom CodeQL workflows.
Confirm successful scans on the integration branch and `main` before requiring
the check or relying on pull-request alert comparisons. The existing default
setup has no active language and its Swift autobuild did not succeed.

### Prerequisites

- macOS 26.6+ for Xcode 27.2
- Xcode 27.2 (validated; earlier versions have not been evaluated for this build)
- iOS 18.6+ deployment target
- fotolokashen account
- Google Maps API key (Maps SDK for iOS enabled)
- SwiftLint (optional): `brew install swiftlint`. Run
  `swiftlint lint --no-cache` from the repository root to apply `.swiftlint.yml`.
  With Xcode's user-script sandbox enabled, the build phase warns and skips
  linting because it cannot reliably read app sources; use the terminal
  command for lint results.

### Setup

1. **Clone the repository**

   ```bash
   git clone https://github.com/rgriola/fotolokashen-ios.git
   ```

2. **Configure API Keys**

   ```bash
   cp Config.example.plist fotolokashen/fotolokashen/Config.plist
   ```

   Edit `fotolokashen/fotolokashen/Config.plist`:
   - `backendBaseURL` — HTTPS fallback when the build setting below is empty
   - `googleMapsAPIKey` — your restricted Google Maps API key
   - `oauth.clientId` and `oauth.redirectUri` — OAuth client configuration
   - `features.enableDebugLogging` — `true` for development, `false` for release

   Create `fotolokashen/Debug.xcconfig` and `fotolokashen/Release.xcconfig`
   locally, with the appropriate values for each environment:

   ```xcconfig
   BACKEND_BASE_URL = https:/$()/api.example.com
   GOOGLE_MAPS_API_KEY = YOUR_RESTRICTED_IOS_MAPS_KEY
   ```

   The `$()` keeps `//` from being interpreted as an xcconfig comment.
   The build setting supplies `BackendBaseURL` in the app's Info.plist and
   takes precedence over the plist fallback. `backendStagingURL` in the example
   plist is not automatically selected: set the desired backend in each
   xcconfig and verify the intended HTTPS host before signing a Release build.
   The Maps key in the xcconfig must match `googleMapsAPIKey` in `Config.plist`,
   which the app loads for the SDK.

   Both xcconfigs and `Config.plist` are gitignored; provision them securely
   for each developer or CI runner and never commit credentials. Client Maps
   keys are extractable from the app: restrict them to authorized APIs and app
   identifiers where supported, and protect build logs and artifacts.

3. **Open in Xcode**

   ```bash
   open fotolokashen/Fotolokashen.xcodeproj
   ```

4. **Build and Run** — ⌘+R

---

## Photo Upload Pipeline (v1.6)

```
Camera Path:
  AVFoundation raw Data → CameraSessionViewModel → disk temp file
  → SessionCapture (EXIF from raw Data) → PhotoPickerViewModel
  → PhotoCompressionService

Library Path:
  PHPickerViewController → TaskGroup parallel load → PipelinePhoto[]
  → PhotoPickerViewModel → PhotoCompressionService

Save:
  CreateLocationViewModel → create location with first photo
  → PhotoUploadService (remaining photos, sequential) → /api/photos/upload

Server:
  /api/photos/upload → ClamAV scan → Sharp HEIC/TIFF→JPEG → ImageKit CDN
  → /api/locations/{id}/photos (associate)
```

There is one client photo pipeline; the `useNewPhotoPipeline` flag was removed.
`PhotoUploadQueue` is unit-tested but not yet used by the create-location save flow.

---

## Location Types

15 types matching the web app:

| Type          | Color             |
| ------------- | ----------------- |
| BROLL         | Blue (#3B82F6)    |
| STORY         | Green (#22C55E)   |
| INTERVIEW     | Yellow (#EAB308)  |
| LIVE ANCHOR   | Orange (#F97316)  |
| REPORTER LIVE | Orange (#F97316)  |
| STAKEOUT      | Red (#EF4444)     |
| DRONE         | Purple (#8B5CF6)  |
| SCENE         | Pink (#EC4899)    |
| EVENT         | Indigo (#6366F1)  |
| BATHROOM      | Cyan (#06B6D4)    |
| OTHER         | Gray (#6B7280)    |
| HQ            | Emerald (#10B981) |
| BUREAU        | Teal (#14B8A6)    |
| REMOTE STAFF  | Sky (#0EA5E9)     |
| STORAGE       | Amber (#F59E0B)   |

---

## API Endpoints

See [docs/API.md](./docs/API.md) for full reference.

> ⚠️ **Note**: `docs/API.md` documents the legacy request/upload/confirm flow. The active upload flow uses `POST /api/photos/upload` (server-mediated). The `PUT /api/locations/{id}` shown in API.md is now `PATCH`. Full updated endpoint table is in the README backend table below.

| Endpoint                             | Method           | Purpose                       |
| ------------------------------------ | ---------------- | ----------------------------- |
| `/api/auth/oauth/token`              | POST             | Exchange code for tokens      |
| `/api/auth/oauth/revoke`             | POST             | Revoke tokens on logout       |
| `/api/auth/delete-account`           | DELETE           | Delete account                |
| `/api/photos/upload`                 | POST             | Secure photo upload           |
| `/api/v1/users/me`                   | GET/PATCH        | Current user profile          |
| `/api/auth/avatar`                   | POST/DELETE      | Avatar upload/delete          |
| `/api/auth/banner`                   | POST/DELETE      | Banner upload/delete          |
| `/api/locations`                     | GET/POST         | List / create locations       |
| `/api/locations/{id}`                | GET/PATCH/DELETE | Location detail/update/delete |
| `/api/locations/{id}/photos`         | GET              | List photos for location      |
| `/api/photos/{id}`                   | DELETE           | Delete a photo                |
| `/api/v1/users/{username}`           | GET              | Public profile                |
| `/api/v1/users/{username}/follow`    | POST             | Follow user                   |
| `/api/v1/users/{username}/unfollow`  | POST             | Unfollow user                 |
| `/api/v1/users/{username}/followers` | GET              | Paginated followers           |
| `/api/v1/users/{username}/following` | GET              | Paginated following           |
| `/api/v1/users/{username}/locations` | GET              | User's public locations       |
| `/api/v1/locations/public`           | GET              | All public locations (bounds) |
| `/api/v1/locations/friends`          | GET              | Friends' locations            |
| `/api/v1/search/users`               | GET              | User search                   |
| `/api/v1/search/suggestions`         | GET              | Username autocomplete         |

---

## Third-Party Acknowledgements

Updated October 30, 2026, 13:30 EDT. Open **About → Legal → Licenses &
Acknowledgements** from the app's profile/support navigation. Google Maps'
open-source notices come directly from `GMSServices.openSourceLicenseInfo()`;
the package licenses are bundled under
[`Resources/Licenses`](fotolokashen/fotolokashen/Resources/Licenses).
Texts are selectable and split into paragraphs for accessible reading.

The bundled files are unmodified copies from the resolved Google Maps package
10.8.0, Google Maps Utils 7.1.0, and Kingfisher 8.8.1 checkouts. When updating
these dependencies, refresh the corresponding license files from that version,
check for additional NOTICE/attribution requirements, and run
`AcknowledgementTests`. SDK notices and on-map attribution are not replaced by
the package licenses. No KeychainAccess acknowledgement is included because it
is no longer distributed with the app.

## Debug Logging

Updated October 30, 2026, 12:48 EDT. Apple unified logging uses subsystem
`com.fotolokashen.app`, centralized in
[`DebugLog.swift`](fotolokashen/fotolokashen/Services/Networking/DebugLog.swift).
Categories: `App`, `Auth`, `Network`, `Photos`, `Persistence`, `Locations`,
and `DeepLink`.

Enable DEBUG breadcrumbs with the existing **case-sensitive**
`features.enableDebugLogging` setting in the local `Config.plist`:

```xml
<key>features</key>
<dict>
    <key>enableDebugLogging</key>
    <true/>
</dict>
```

Edit the existing `features` dictionary; do not add a duplicate dictionary.
Release builds do not evaluate DEBUG breadcrumb messages, regardless of that
setting. Sanitized notice/error/fault events remain available in both builds.
Expected network cancellation is a DEBUG breadcrumb, not an error.

For new logging, import `OSLog` and use native interpolation for reviewed fields:

```swift
import OSLog

Log.debug("Starting secure upload", logger: Log.photos)
Log.network.error("HTTP request rejected; status=\(statusCode, privacy: .public)")
Log.photos.error("Upload failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
```

`Log.failure` returns only allowlisted classifications, never error descriptions
or associated server text. `notice` records meaningful completion/recovery;
`error` records failure; `fault` is reserved for unrecoverable internal failures.
For native DEBUG interpolation, use `#if DEBUG` and `if Log.debugEnabled`.
`Log.debug` and the transitional `dlog` helper keep entire messages private;
`dlog` maps existing service tags to the shared categories and now honors the
same configuration flag.

Never pass credentials, OAuth codes/state, emails, coordinates, user content,
full URLs, request/response bodies, file paths or raw errors into logs, even
with private redaction. Public interpolation is only for reviewed, nonsensitive
metadata such as HTTP status, state counts/presence, and failure classifications.
Request timing is DEBUG-only; no endpoint or payload is recorded.

**Viewing logs:** connect the iPhone to a Mac, select it in Console.app, start
streaming, and filter by subsystem `com.fotolokashen.app` and category. Enable
Info/Debug messages for DEBUG breadcrumbs and reproduce the issue. Native events
also appear in Xcode's console. Private legacy text may appear as `<private>`.
Retention is controlled by the OS: this is not a permanent log file or an
in-app export system. No remote logging service or diagnostic UI is added.

Earlier logging validation passed 42 focused Debug tests and six Release
logging-policy tests. A subsequent Release API test exposed a missing built
`BackendBaseURL`; Phase 7 wires the app target to `Release.xcconfig` and adds
Release configuration checks. Release simulator tests use
`ENABLE_TESTABILITY=YES` without defining DEBUG. OAuth callback test methods
that require DEBUG-only hooks compile only in Debug; hook-free cases remain
available in Release.

---

## Known Issues / Next Steps

- [ ] **Device testing**: Camera flip/flash and `PhotoUploadQueue` retry logic need on-device validation
- [ ] **Back-end EXIF sync**: Verify `exiftool` server jobs are picking up raw JPEG EXIF from new pipeline
- [ ] **Monitor** `PhotoUploadQueue` error rates in production for edge case retry behavior
- [ ] **Future**: Consolidate `CameraView` HUD layout if more controls (e.g., exposure lock) are added

---

## Links

- **Web App**: [fotolokashen.com](https://fotolokashen.com)
- **Backend Repo**: [github.com/rgriola/fotolokashen](https://github.com/rgriola/fotolokashen)

---

**Version**: 1.6.0  
**Last Updated**: May 8, 2026  
**Status**: ✅ Build Passing | 🔧 Active Development
