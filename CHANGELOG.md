# Changelog

All notable changes to Fotolokashen iOS are documented in this file.

## [Unreleased] - Incoming follow-request badge

Updated 2027-01-01 20:04 EST.

### Added

- Incoming follow-request badges refresh through foreground polling and after resolving requests.
- Unknown or unavailable counts stay hidden rather than appearing as zero; background, offline, and account/session changes invalidate stale counts.

## [Unreleased] - Offline saved locations

Updated January 1, 2027, 19:40 EST.

### Added

- Saved-location metadata persists in an owner-scoped SwiftData store, excluded from backup. Cached locations load immediately and refresh from the server when available.
- Previously viewed saved-location photos use account-specific disk caches (200 MB per account, 30-day expiration). Rotating signed URLs share a stable local key while image transformations stay distinct.
- Spots shows offline and cache-error notices. Offline copies are read-only; editing, deletion, and share management need a connection.
- After a cold offline launch, Offline Spots provides local read-only browsing only when the saved refresh credential matches the account that populated the cache. It does not authenticate network requests or bypass the consent gate.
- Account deletion removes that account's saved-location metadata and photo cache. Switching accounts or signing out hides the previous account's data.

### Limitations

- Photos must have been downloaded before going offline and may be evicted or expired. Offline galleries can use a downloaded lower-resolution variant.
- This is not a full offline download feature. Google Maps, friends/public feeds, and server actions still require internet. Signing in for the first time requires internet.

## [Unreleased] - Recoverable photo uploads

Updated December 31, 2026, 21:21 EST.

### Added

- Photos that don't upload after a location is saved stay on the device. Retry from Create Location, or later from the drafts list on Spots (including after the app is closed).
- Retrying attaches only the missing photos, without creating a second location or duplicate photos.
- Discarding a waiting upload removes the local photos only; the saved location remains.

### Changed

- The location is created first, then every photo is uploaded the same way. Captions now apply to the first photo too.

## [Unreleased] - Draft list previews

Updated December 31, 2026, 19:47 EST.

### Added

- Draft list entries show local photo thumbnails below their details.
- Drafts without a title display their location address, or "Title TBD" when no address is available. This does not change the saved form.

## [Unreleased] - Drafts button

Updated December 31, 2026, 19:38 EST.

### Fixed

- The unsaved-drafts button on Spots now responds across its entire row, including the blank space between the label and chevron, with a minimum 44-point tap target.
- A subtle brand-colored background distinguishes the drafts row from the surrounding content.

## [Unreleased] - Google place search

Updated December 31, 2026, 19:30 EST.

### Changed

- Place search on the Map tab and in Create Location now uses Google Places instead of Apple's search, and Create Location picks the spot on a Google map.
- Locations chosen from search are saved with their Google place ID.

## [Unreleased] - Place search keyboard

Updated December 31, 2026, 19:10 EST.

### Fixed

- Place search now has a Cancel button. In Create Location, tapping the map or scrolling the form also closes the keyboard.

## [Unreleased] - Location drafts

Updated December 31, 2026, 16:50 EST.

### Added

- The create-location form and its photos are saved on the device as you work. Resume or delete a draft from the launch prompt or the Drafts row on Spots.
- Cancel now asks whether to keep or delete the draft.
- Drafts are visible only to their creator and are deleted with the account.

### Fixed

- Losing signal no longer closes open screens when consent can't be rechecked. A banner offers Retry.
- The notification settings no longer promise activity emails that aren't sent.

## [Unreleased] - Permissions

Updated December 31, 2026, 15:50 EST.

### Fixed

- The camera and other open screens no longer close and return to the map after a permission prompt or Control Center. Consent is rechecked only after a real trip to the background, and allowed screens stay in place while it runs.
- The location editor no longer closes when the app is only inactive. It still closes after backgrounding.
- Profile → Permissions reported Photos as Off when save-only access had been granted.

### Added

- A one-time first-login screen that requests Camera, Save to Photos and Location (While Using), in that order.
- Profile → Permissions distinguishes “Not asked” (shows the system prompt) from “Off” (opens Settings).

### Removed

- The inactive Notifications row in Profile → Permissions. Push notifications are a follow-up.

## [Unreleased] - Location web parity

Updated December 25, 2026.

### Location parity implementation

- Added canonical create/edit request support for web location metadata, nullable clearing, tags, production dates, coordinates, logistics, permits and gated site assessments.
- Removed personal rating and location-caption editing while preserving stored values; photo captions remain editable.
- Added native camera/library photo additions in the edit flow, existing-photo caption and primary mutations, staged deletion and partial-save recovery UI.
- Restored legacy `details` in create/edit/detail flows and expanded detail presentation for owner, public and follower projections.
- Added visibility guidance and temporary-link creation, listing and revocation.
- Added anonymous preview versus authorized full share-link response handling, active-link revalidation, signed-photo expiry handling and revocation/expiry UI states.
- Added `lat`/`lng` coordinate contract coverage and explicit separate location/save ID handling.

### Verification status

- Focused location, photo, share and detail test suites are implemented and pass in isolated simulator runs.
- Normal simulator Debug build evidence is recorded in `docs/LOCATION_WEB_PARITY_PLAN.md`.
- Live backend, device, cross-platform round-trip, privacy, revocation, signed-photo and manual acceptance checks remain pending.

## [Unreleased] - iOS 27 readiness

Updated November 3, 2026.

### SwiftLint remediation

- Addressed all five error-level findings without suppressing lint rules; split EXIF extraction into focused helpers, moved authentication methods into a same-file extension, and renamed unused color constants.
- Applied safe mechanical corrections and added EXIF and location-request encoding regression tests. SwiftLint now reports 159 warnings and no errors; Debug/Release builds and the full signed suite (173 unit, 7 UI) pass.

### Observable migration — P8 cleanup

- Migrated `SyncService` to Swift Observation and removed unused Combine imports.
- Added an error-level SwiftLint rule preventing regressions to Combine-backed observable wrappers.
- Updated the services guide and closed the H-4/H-5 migration follow-ups.

### Strict concurrency cleanup — Phase 3

- Removed the `useNewPhotoPipeline` flag, the flag-off compression/upload branches in `PhotoPickerViewModel`, and the unused `PhotoPipelineCoordinator`, `PhotoPipelineProviding`, and `PhotoSelectionService`. The create-location save flow is unchanged.
- `APIClient` is now `nonisolated` and `Sendable`, and its request path is `@concurrent`, so network I/O and JSON decoding no longer run on the main actor. API request/response models are `nonisolated` so their `Codable` conformances work off the main actor.
- Create Location's Save button now disables and shows "Creating…" for the whole save. It previously read `isLoading` from a nested `LocationService` the view didn't observe, so it stayed enabled while the first photo uploaded; a repeated Save during create is the suspected cause of the duplicate Spots 152/153 (only the last create is added to the local list, so the other copy appears only after a server refresh). A re-entry guard in `CreateLocationViewModel.save` also ignores repeat calls.
- `GMSServices.provideAPIKey` now runs on the main thread at launch, as Google requires (`GMSServices` is not thread-safe). This did not remove the Maps SDK's "Multiple instances of CCTClearcutUploader were instantiated" console message, which still appears on device.
- Delegate conformances for Google Maps, PHPicker, MapKit search completion, web-auth presentation and the cluster algorithm are now explicitly `@MainActor` isolated conformances. Behavior is unchanged; the explicit annotation documents that these frameworks call them on the main thread.
- Split the 760-line `CameraService.swift`: the queue-confined AVFoundation engine is now `CameraCaptureEngine` in its own file, and the camera value types and `CameraError` moved to `CameraModels.swift`. `CameraService` keeps only the main-actor published UI state. Camera behavior is unchanged.
- Removed `@preconcurrency` from the AVFoundation imports; the app now has no `@preconcurrency` imports and still builds with zero strict-concurrency warnings.

### SF Symbols — minimum iOS check (Phase 8)

- Every SF Symbol the app uses now exists on iOS 18.6 through iOS 27. One icon (`person.badge.checkmark`) was iOS 27-only and is now `person.fill.checkmark`. A new unit test fails if any symbol in `AppIcons` is newer than the app's minimum iOS version.

### Accessibility and Dynamic Type — Phase 6 (in progress)

- At the largest text sizes, the Spots Friends/Public toggles scroll sideways instead of breaking words, the type badge on Spots photos stays on one line, profile stats and Location Detail labels stack instead of hyphenating, and the camera zoom button text scales. VoiceOver now announces the zoom button as "Zoom" with its current level, and reads each profile stat as one item.
- Camera controls now scale consistently: like the system Camera app, they stop growing at the largest standard text size, icons stay centered in their circles, and the GPS readout scales and wraps instead of staying at a fixed tiny size. At accessibility sizes, long-press any camera control to see it enlarged (Large Content Viewer). VoiceOver reads the photo count on the shutter and zoom stops as "0.5 times zoom".
- The Google logo on the map now sits above the Friends and My Location buttons instead of behind them.
- On iPhone, the Spots tab is now portrait-only until it has a landscape layout; in landscape its search and filter header covered the photos. Other tabs, the camera, and iPad still rotate.
- Added accessible labels for icon-only camera, photo, location, search, rating, sorting, and error controls. The map now has a region label and hint; the Spots tab is the list alternative.
- Large text now has a scrolling login layout, scaled map controls, and vertically reflowing permission rows. Login screenshots were reviewed at `.accessibility3` and `.accessibility5`; a UI test confirms all login actions remain reachable at both sizes.
- The full iOS 27.2 simulator suite passed: 130 unit tests and 7 UI tests. An unsigned Release build succeeded. SwiftLint reports 314 warnings and 5 errors.
- Phase 6.1–6.3 are complete, including the signed-in VoiceOver check and Dynamic Type screenshots. The Xcode Accessibility Inspector audit (6.4) and Accessibility Nutrition Label (6.5) remain open.

Phase 1 completed: production OAuth, physical-device upgrade, native Maps key
restrictions, and deployed auto-login compatibility confirmed by the user.
Phase 2 resumed October 30, 2026.

### Privacy readiness

- Phase 2 tasks 2.1–2.6 complete: regenerated report reviewed; owner confirmed App Store Connect privacy reconciliation, exempt encryption and email/password-only in-app authentication. SDK inventory complete with vendor embedded-component provenance caveat retained.
- Account deletion copy now explains background media removal; accessibility review and signed Release device build pass. Approved backend durable deletion/cleanup and cache invalidation changes pass 110 selected web tests, including 18 local PostgreSQL integration tests. Backend deployment and disposable staging verification remain the final 2.7 gate.

- Added About → Legal → Licenses & Acknowledgements with native, selectable paragraph-based license text. Includes Google Maps SDK-provided notices and exact Google Maps package/Utils Apache-2.0 and Kingfisher MIT license files. Four resource/notice tests and signed Release device build pass.

- Added the app privacy manifest using owner-confirmed scouting/sharing purposes and reviewed profile/upload data flows, including optional DOB and profile region. Verified exact manifest inclusion in a signed Release archive and regenerated report; owner confirmed App Store Connect answers updated to match.

- Removed the unused KeychainAccess SPM dependency and product linkage. Native Keychain storage/migration code is unchanged; other SDK versions are preserved.
- Verified 22 signed Keychain/OAuth callback tests and created a signed Release device archive of 1.6.3 (63). GoogleMaps, Kingfisher and the subsequently added app manifest are present in the reviewed archive. Utils omits its empty manifest; it is not itself named on Apple's commonly-used SDK list, so this is not automatically a submission blocker.

### Debugging

- Added centralized Apple unified logging categories, with sparse sanitized notice/error/fault events in Release and consistently configuration-gated DEBUG breadcrumbs.
- Added HTTP status/timing diagnostics, classified transport failures, OAuth callback validation diagnostics, upload completion/failures, and store recovery/fatal diagnostics. Tokens, state values, payloads, coordinates, names, paths and raw errors are excluded.
- Removed remaining raw coordinate/content/error arguments from legacy location, map, camera and sync debug messages. Kept `dlog` as a private compatibility bridge; no log storage, export UI or third-party logging service added.
- Verified 42 focused Debug tests, six Release logging-policy tests, and a standard Release simulator build. The separate Release backend-URL configuration assertion remains an existing failure.

### ⚙️ Platform

- **Minimum iOS raised to 18.6** for all targets (app, unit tests, UI tests). Users on iOS 17.x–18.5 remain on 1.6.2

### 🔒 Security Hardening (Step 2)

- **Configuration tracking (October 29, 2026, 20:11 EDT)**: Removed the app's local `Config.plist` from version control without deleting it locally; existing ignore rules and `Config.example.plist` setup apply. Maps key restriction verification and any necessary credential rotation remain owner tasks.

- **Deep links**: Universal Links accepted only over HTTPS from exactly `fotolokashen.com`; spoofed hosts rejected (`DeepLinkManagerTests`)
- **PKCE**: RFC 7636 known-answer vector, format and uniqueness tests (`PKCEGeneratorTests`)
- **OAuth state (S-1)**: iOS now requires exactly one nonempty callback state matching the current login before token exchange; missing, empty, duplicate, mismatched and unexpected state are rejected. All 15 OAuth callback tests pass, including duplicate callback delivery. User-reported 1.6.2 login checks passed against preview and production; physical production login with this stricter build remains pending.
- **Transport**: `NSAllowsLocalNetworking` is now Debug-only. Debug uses `Info-Debug.plist`, Release uses `Info.plist` — **keep the two files in sync** apart from that key. Release requires an HTTPS backend URL (`BackendURLValidator`)
- **OAuth callbacks (S-2)**: PKCE state is cleared whenever the login browser session ends (cancel, error or success) and on logout. `fotolokashen://oauth-callback` URLs delivered via `.onOpenURL` are ignored unless a login is in progress, so a crafted link cannot trigger a token exchange
- **Keychain**: Tokens migrated from KeychainAccess to `SecItem` with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. Legacy items are preserved if migration fails, and read failures no longer sign users out. User confirmed the physical-device upgrade test passed October 29, 2026.
- **SwiftData**: A store that cannot be opened is quarantined and rebuilt instead of calling `fatalError`; users see a notice that unsynced local data may be missing (`PersistentStoreRecovery`)
- **Logging**: `dlog` marks messages private; all direct `print()` calls removed from app code. Tokens, PKCE values, emails, coordinates, URLs, bodies and raw errors are no longer logged

### 🧪 Tests

- Shared `fotolokashen.xctestplan` (unit + UI): 105 unit tests + 6 UI test runs passing on Xcode 27.1 / iOS 27 simulator

## [1.6.0] - 2026-05-08

### 🎞️ Camera & Upload Pipeline Hardening

#### EXIF Preservation (CameraService + CameraSessionViewModel + SessionCapture)

- **Raw Data capture**: `CameraService` now publishes `rawPhotoData: Data?` alongside `UIImage`. `CameraSessionViewModel` writes raw data directly to disk temp files — no re-encoding, no EXIF loss
- **EXIF from raw file**: `SessionCapture` reads EXIF metadata from raw file `Data` via `CGImageSourceCopyProperties` instead of from `UIImage` (which strips metadata on creation)

#### Camera UX (CameraView + CameraService)

- **Flip camera**: New button next to shutter toggles front/back camera via `CameraService.switchCamera()`
- **Flash control**: Top-bar Auto/On/Off toggle. Flash icon turns yellow when On or Auto is active (Apple-style). Implemented via `flashIconName` string property to avoid direct `AVFoundation` module dependency in the View layer
- **Transition overlay**: "Preparing photos…" blur overlay prevents abrupt dismissal when transitioning from Camera to Library

#### Photo Library Path (PhotoPickerView + PhotoPickerViewModel)

- **Concurrent loading**: Refactored `PhotoPickerView.Coordinator` to use `withTaskGroup` — all photos load in parallel instead of sequentially
- **Inline compression removed**: Deleted redundant `ImageCompressor` calls from picker coordinator; all compression delegated to `PhotoPickerViewModel`
- **Race condition fix**: Picker dismissal is now deferred via `Task`. A full-screen `PhotoLoadingOverlay` (blur + spinner) persists until photos are fully ingested into the pipeline, preventing premature UI teardown

#### Spread Analysis Timing (CreateLocationView)

- `analyzeSpread` is now deferred until after photos are successfully seeded, eliminating GPS spread UI flicker

#### Bug Fix — Edit Location Details Field (Location.swift + EditLocationViewModel + EditLocationView)

- **Root cause**: The `details` field (typed in "Location Details" during Create) was orphaned in the Edit path — never read from `Location.details`, never sent in `UpdateLocationRequest`, never shown in the UI
- **Fix**: Added `details: String? = nil` to `UpdateLocationRequest`; `EditLocationViewModel.populateForm()` now reads `location.details`; `EditLocationView` shows a "Details" text field at the top of the Notes section

#### Pipeline Activation (Config.plist)

- `useNewPhotoPipeline = true` — activates `PhotoPipelineCoordinator` + `PhotoUploadQueue` for concurrent, retry-capable uploads. Legacy `PhotoPickerViewModel` path retained for rollback

### 🧪 Test Coverage (Phases 4a–4d — landed this cycle)

- **Phase 4a**: `PhotoUploadServicing` protocol + `PhotoUploadQueueTests` (6 tests)
- **Phase 4b**: `PhotoCompressionServiceTests` (5 tests)
- **Phase 4c**: `LocationViewModelTests` — 15 tests for `CreateLocationViewModel` + `EditLocationViewModel`
- **Phase 4d**: `APIClientTests` — 7 tests + `URLProtocolStub` for HTTP/error-mapping

### 📈 Observability (Phase 4e)

- `dlog()` now routes through `os.Logger(subsystem: "com.fotolokashen.app", category: tag)` in DEBUG builds — filterable in Console.app and Instruments

### 🌐 Web Contract Tests (Phase 4f)

- Vitest contract suite in web workspace: `src/lib/__tests__/mobileApiV1Contract.test.ts` (21 tests)
- `src/lib/schemas/mobileApiV1.ts` — canonical Zod schemas for all mobile API shapes
- Strict mode rejects `latitude`/`longitude` keys; source-scan layer fails build if any `/api/v1/` handler emits them

---

## [Unreleased]

### 🐛 Auth — Stop Transient 401s From Logging Users Out (APIClient + AuthService)

- **Root cause**: a single 401 on any authenticated request immediately posted `.authSessionInvalidated`, logging the user out. Combined with a server-side session rotation race (fixed server-side), a token refresh or a brief DB blip was indistinguishable from a rejected credential.
- **Fix**: `APIClient` now refreshes the access token and retries the request once before invalidating the session; `.authSessionInvalidated` only fires if the retry also 401s. `AuthService` registers itself weakly as a `TokenRefreshing` hook so `APIClient` has no direct dependency on it.
- **Staggered-refresh guard**: the failed request passes the token it actually sent; if another request already rotated that token, the refresher skips the exchange and just retries with the current one — otherwise N staggered 401s would trigger N sequential refreshes and re-create the bug.
- A 401 on an *unauthenticated* request (e.g. a failed login) no longer tears down an existing session.

### 🐛 People Search Returned No Results (FollowService + Social.swift + PeopleSearchView)

- **Root cause 1**: `GET /api/v1/search/users` and `/api/v1/search/suggestions` require auth server-side (the server excludes the caller from results), but `FollowService` called them with `authenticated: false` — every search 401'd.
- **Root cause 2**: `UserSearchResponse` modeled a `users` array; the server actually returns `{ results, pagination, meta }`. Even with a valid token the response failed to decode. Both failures were silently swallowed, showing "No users found" either way.
- **Fix**: both endpoints now send `authenticated: true`; `UserSearchResponse`/`SearchUser` match the real payload (new `SearchPagination` type — search paginates by `offset`, not `page`). `SearchUser.name` now composes `firstName`/`lastName` since the search endpoint never sends `displayName`.

---

## [1.5.1] - 2026-04-26

### 🧪 Test Coverage (Phases 4a–4d)

- **Phase 4a — PhotoUploadServicing protocol + queue tests**
  - New `Services/Photo/PhotoUploadServicing.swift` — `@MainActor protocol` exposing only `uploadCompressedPhoto(...)`. `PhotoUploadService` retroactively conforms.
  - `PhotoUploadQueue.uploader` retyped to the protocol; production callers unchanged.
  - New `fotolokashenTests/MockPhotoUploadService.swift` — programmable FIFO mock with `responses`, `defaultResponse`, optional `delay`, recorded `calls`.
  - New `fotolokashenTests/PhotoUploadQueueTests.swift` — 6 tests covering happy path, retry-then-success, give-up after max retries, non-retryable failure, cancel-pending, maxConcurrent honored. Includes `collectEvents(on:until:while:)` helper that subscribes to `events()` BEFORE the action runs (queue does not buffer for late subscribers).

- **Phase 4b — PhotoCompressionService tests**
  - New `fotolokashenTests/PhotoCompressionServiceTests.swift` — 5 tests: JPEG SOI marker, `targetBytes` cap respected, `compressBatch` preserves order, batch beats serial by 15%+ on 8 images, empty batch returns empty.

- **Phase 4c — VM pure-logic tests**
  - New `fotolokashenTests/LocationViewModelTests.swift` — 15 tests covering `CreateLocationViewModel` (canSave guards, enforceLimits, production-date toggle, `stateAbbr`, `shortZip`) and `EditLocationViewModel` (populateForm hydration, parsedTags trimming, canSave, enforceLimits cap-all, photo-deletion bookkeeping).
  - Service-touching `save()` / `loadPhotos()` paths deferred (need `LocationServicing` protocol + store stubbing).

- **Phase 4d — APIClient HTTP/error-mapping tests**
  - Added internal `APIClient.init(session:baseURL:)` for dependency injection. The `APIClient.shared` singleton path is unchanged.
  - New `fotolokashenTests/APIClientTests.swift` — 7 tests + inline `URLProtocolStub` covering URL composition, JSON Content-Type + body roundtrip, `.decodingFailed` mapping, 403/404/400/500 error mapping, and 401 → throws `.unauthorized` AND posts `.authSessionInvalidated` notification.

### 📈 Observability (Phase 4e)

- **`dlog` → `os.Logger` migration**
  - `Services/Networking/DebugLog.swift`: `dlog(tag, message)` body now routes through `Logger(subsystem: "com.fotolokashen.app", category: tag).debug(...)` in DEBUG builds. RELEASE body is still empty (call sites stripped). All ~89 call sites unchanged.
  - Per-service filtering now possible in Console.app and Instruments while preserving the legacy `[Tag] message` shape in Xcode's debug console.

### �️ Web Contract Tests (Phase 4f)

- **Web `/api/v1/*` schema contract tests** — Vitest suite in the `fotolokashen` (web) workspace at `src/lib/__tests__/mobileApiV1Contract.test.ts` (21 tests) validating each mobile endpoint matches `/docs/api/MOBILE_API_SCHEMAS.md`.
  - New `src/lib/schemas/mobileApiV1.ts` — canonical Zod schemas (`.strict()`) for `cursorPaginationEnvelopeSchema`, `userLocationsEnvelopeSchema`, `mapSocialLocationSchema`, `socialLocationSchema`, `photoSizesSchema`, `userSummarySchema`. Single source of truth for what iOS expects.
  - **Schema layer**: golden fixtures (one per documented endpoint) parsed against schemas — strict mode rejects `latitude`/`longitude` and any other unknown keys.
  - **Source-scan layer**: regex sweep of every `route.ts` under `src/app/api/v1/` (with comment stripping) fails the build if any handler emits `latitude:` / `longitude:` as a response key. Catches new endpoints added without fixtures.
  - Explicit negative tests: `latitude`/`longitude` injected on both flat (`MapSocialLocation`) and nested (`SocialLocation`) shapes confirm the schemas reject them.

---

## [1.5.1] - 2026-04-26

### 🐛 Bug Fixes

#### OAuth Login & Register Redirect Loop (AuthService.swift)

- **Fixed**: Tapping Sign In or Create Account on iOS opened the browser but caused a visual reload/loop instead of presenting the login or registration form cleanly
- **Root cause 1 — stale shared cookies**: `ASWebAuthenticationSession` was configured with `prefersEphemeralWebBrowserSession = false`, causing it to share the Safari cookie jar. If the user had a previous (potentially expired) web session from browsing `fotolokashen.com` in Safari, that stale `auth_token` cookie was injected into every OAuth browser session, creating a conflict between the web app's auth state and the OAuth flow
- **Root cause 2 — `redirect_uri` mismatch**: `exchangeCodeForTokens()` sent `https://fotolokashen.com/app/auth-callback` as the `redirect_uri` on iOS 17.4+, but `startLogin()` always registered `fotolokashen://oauth-callback` with the authorize endpoint. The OAuth server rejected the mismatch, silently failing the code exchange while leaving the browser open
- **Fix 1**: Set `prefersEphemeralWebBrowserSession = true` — every auth session now starts with a clean, isolated cookie jar with no Safari state leakage
- **Fix 2**: Removed the iOS 17.4+ `redirect_uri` branch from `exchangeCodeForTokens()` — both the authorize request and token exchange now consistently use `fotolokashen://oauth-callback`

#### UI

- Shortened splash/login subtitle from "Location Scouting Made Simple" → "Location Scouting" (`ContentView.swift`)

---

## [1.5.0] - 2026-04-19

### ✨ Profile & Settings Restructure

#### Navigation Redesign

- **App Settings** section added directly to `ProfileView` — Preferences and Permissions now visible one level up, without needing to navigate into Account & Security
- **Preferences** (language, timezone, notifications) moved from Edit Profile → Account & Security up to Profile → App Settings
- **Permissions** section added to App Settings with live on/off toggles for:
  - GPS / Location
  - Camera
  - Photo Library
  - Notifications
- **App Version** moved out of Profile into the new dedicated **About** screen

#### About Screen (`AboutView`)

- New `AboutView` accessible from Profile tab
- Displays app version, build number, legal links, and brand info
- Fixed `Color.brandPurple` usage in `foregroundStyle` for consistent theming

#### Account & Security (`AccountSecurityView`)

- **Personal Details** card with display-only fields (name, username, email, DOB)
- **Edit Profile** sheet accessible from Account & Security (name, bio, city, country, language, timezone, notifications)
- Added `state` and `dateOfBirth` to iOS `User` model and all profile forms
- Fixed Swift compiler error: renamed `DetailRow` → `ProfileDetailRow` to resolve redeclaration conflict

#### Profile Tab

- Restructured as a top-level navigation hub with clearly separated subviews
- Preferences and Permissions now surfaced at Profile level under **App Settings**

---

### 📍 Create Location — Full Form Overhaul

- **Removed** "Photos" section header (implied by context)
- **Increased** photo strip margins to `12pt` for better visual breathing room
- **Added** required **Location Name** field (50-character limit with live counter)
- **Added** required **Location Details** field (500-character limit, multiline, with live counter)
- **Postal address layout**: Street on line 1, City/State abbreviated on line 2, 5-digit ZIP only (strips +4 extension)
- **Removed** GPS accuracy row from address display
- **Renamed** "Set Production Date" → "Production Date"
- Real-time validation: Save button disabled until both required fields are non-empty after trimming
- Pre-save sanitization: trims whitespace, collapses internal spaces, removes blank lines

---

### 🔒 Security Hardening

#### URL Injection Prevention

- Added `stripURLs()` helper using `NSRegularExpression` — strips `http://`, `https://`, and `www.` patterns from user text
- Applied to **Location Name** and **Location Details** in `saveLocation()` before API submission
- Complements server-side `sanitizeUserInput()` as defense-in-depth

#### Authentication Flow

- Fixed: Registration browser dismissed automatically on successful auto-login after email verification
- Added auto-login trigger after email verification deep link — skips manual login step
- Implemented deep link handler for `fotolokashen://email-verified?token=` scheme

---

### 🐛 Bug Fixes

- Fixed `ContentView` default tab set to Map (was previously showing wrong first tab)
- Fixed `Color.brandPurple` theming in `AboutView` and `CreateLocationView` (explicit `Color.brandPurple` instead of `.brand`)
- Fixed `AboutView` compile error: `ShapeStyle` has no member `brandPurple` → corrected to `Color.brandPurple`

---

### 📁 Files Changed

- **`CreateLocationView.swift`**: Full overhaul — Form layout, Location Name/Details fields, postal address formatting, sanitization/validation, `stripURLs()` helper
- **`ProfileView.swift`**: Restructured as navigation hub; App Settings section with Preferences + Permissions
- **`AccountSecurityView.swift`**: Personal Details card, Edit Profile integration, `ProfileDetailRow` rename
- **`AboutView.swift`** (NEW): Dedicated About screen with version, build, and brand info
- **`ContentView.swift`**: Updated tab default and tab structure
- **User model**: Added `state`, `dateOfBirth` fields

---

## [1.4.1] - 2026-02-23

### 🔧 Architecture Improvements & UI Enhancements

#### Unified LocationDetailView

- **Single Source of Truth**: Consolidated `LocationDetailView` now handles both owner mode and read-only mode (viewing others' public locations)
- **Removed `ProfileLocationDetailView`**: Deleted ~150 lines of duplicate code that was embedded in `PublicProfileView.swift`
- **Removed `ProfilePhotoGalleryView`**: Deleted ~140 lines of duplicate photo gallery code from `PublicProfileView.swift`
- **Two Initializers**:
  - `init(location:)` — Owner mode with Edit/Share buttons
  - `init(socialLocation:ownerUsername:ownerDisplayName:)` — Read-only mode for viewing others' locations
- **`isReadOnly` Flag**: Internal property controls toolbar visibility and editing capabilities

#### New AppIcons.swift

- **Centralized SF Symbol Names**: New `AppIcons` enum with 45+ icon constants for consistent icon usage across the app
- **Categories**: Navigation, Actions, Location Types, Camera, Profile, Settings, Social, Map, Status, Content
- **Preview Support**: Includes `#Preview` with visual icon grid for development reference
- **Usage Pattern**: `Image(systemName: AppIcons.edit)` instead of hardcoded strings

#### Address-to-Map Navigation

- **In-App Navigation**: Tapping address in `LocationDetailView` now navigates to Map tab and centers on location (was opening Apple Maps externally)
- **Dual Mode Support**: `showOnMap()` detects owner vs read-only mode and uses the appropriate focus property
  - Owner mode: Sets `LocationStore.shared.mapFocusLocation` → shows regular `LocationDetailView`
  - Read-only mode: Sets `LocationStore.shared.mapFocusReadOnlyContext` → shows full `LocationDetailView` in read-only mode with photos, owner info, etc.
- **New `ReadOnlyLocationContext` Struct**: Holds location, photos, and owner info for map navigation from read-only views
- **New `mapFocusReadOnlyContext` Property**: Added to `LocationStore` for social/friends' location focus
- **New LocationDetailView Initializer**: `init(readOnlyContext:)` accepts `ReadOnlyLocationContext` for map navigation
- **MapView Sheet Binding**: Added `.sheet(item: $selectedReadOnlyContext)` to show full detail view when navigating from public profiles

#### Code Reduction

- **~290 lines removed** from `PublicProfileView.swift` (was ~805 lines, now ~518 lines)
- **~145 lines removed** from `MapView.swift` by removing `SocialLocationDetailSheet` (now uses unified `LocationDetailView`)
- **Eliminated duplicate code paths** for location detail and photo gallery rendering
- **Single maintenance point** for location detail UI across owner and social contexts

#### Files Changed

- **`LocationDetailView.swift`**: Added second and third initializers for read-only mode, `isReadOnly` flag, `showOnMap()` method, uses `AppIcons` constants
  - `init(socialLocation:ownerUsername:ownerDisplayName:)` — from PublicProfileView
  - `init(readOnlyContext:)` — from Map navigation (social marker tap or address tap)
- **`LocationStore.swift`**: Added `ReadOnlyLocationContext` struct and `mapFocusReadOnlyContext` property
- **`MapView.swift`**:
  - Added `createReadOnlyContext(from:)` helper to convert `MapSocialLocation` to `ReadOnlyLocationContext`
  - Social marker tap now shows full `LocationDetailView` (was `SocialLocationDetailSheet`)
  - Removed `SocialLocationDetailSheet` (~145 lines) - no longer needed
  - Removed `selectedSocialLocation` state - replaced with `selectedReadOnlyContext`
- **`PublicProfileView.swift`**: Removed embedded `ProfileLocationDetailView` and `ProfilePhotoGalleryView`, now uses unified `LocationDetailView`
- **`AppIcons.swift`** (NEW): Centralized icon constants in `Services/` directory
- **`LocationRow.swift`**: Updated to use `AppIcons.share` constant

---

## [1.4.0] - 2026-02-17

### ✨ Phase 3: Social Features

#### New Features

- **People Search**: New "People" tab with Discover, Following, and Followers sub-tabs
- **User Discovery**: Search users by username, name, or city with debounced typeahead
- **Follow/Unfollow**: Follow and unfollow users directly from public profiles
- **Public Profiles**: View other users' profiles with banner, avatar, bio, follower/following counts, and public locations grid
- **Followers/Following Lists**: Paginated lists with infinite scroll, navigable to user profiles
- **Friends' Locations on Map**: Toggle purple markers on the map to see locations saved by people you follow
- **Social Location Detail**: Tap friend's location marker to see location info and navigate to the saver's profile
- **Profile Social Stats**: Followers and following counts displayed on your own Profile tab, tappable to view lists
- **Settings via Profile**: Settings accessible via gear icon in Profile toolbar (tab slot freed for People)

#### Architecture Changes

- **New `Social.swift` models**: `PublicUser`, `FollowStatus`, `FollowResponse`, `UnfollowResponse`, `FollowListUser`, `SearchUser`, `SocialLocation`, `MapSocialLocation`, `SocialLocationUser`, pagination models
- **New `FollowService`**: Singleton service handling follow/unfollow, follow status checks, public profiles, followers/following lists, social locations (public + friends), and people search
- **New `PublicProfileView`**: Full profile view for other users with banner, avatar, bio, follow button, stats, public locations grid
- **New `FollowListView`**: Reusable paginated list for followers/following with infinite scroll
- **New `PeopleSearchView`**: Tabbed search view with Discover (search), Following, and Followers tabs
- **New `SocialLocationClusterItem`**: GMUClusterItem subclass for friends' location markers (purple)
- **New `SocialLocationDetailSheet`**: Detail sheet for tapped social location markers with user info
- **`MarkerIconGenerator.socialMarker()`**: Purple person-icon markers for friends' locations
- **`LocationClusterRenderer` updated**: Handles both user markers and social markers
- **`MapView` updated**: Friends' locations toggle, social marker support, dual sheet bindings
- **`ProfileView` updated**: Social stats bar with followers/following counts, Settings gear button
- **`ContentView` updated**: 5-tab layout now Locations | Map | Capture | People | Profile (Settings moved into Profile)
- **`MapBounds` struct**: Viewport bounds for filtering social locations by geographic area

## [1.3.0] - 2026-02-17

### ✨ Phase 2: Location Editing & Enrichment

#### New Features

- **Edit Location**: Full edit form accessible via pencil button on location detail view
- **Production details**: Edit production notes, entry point, parking, access, indoor/outdoor, permanent status
- **Personal fields**: Favorite toggle, personal rating (1-5 stars), tags (comma-separated), personal caption
- **Photo management**: Mark photos for deletion with undo support; photos deleted on save
- **Type filter**: Horizontal scrollable filter chips on location list (All, Favorites, per-type)
- **Location type update**: Replaced outdated 6-type enum with actual 15 types matching web app

#### Architecture Changes

- **`Location` model expanded**: Added `productionNotes`, `entryPoint`, `parking`, `access`, `indoorOutdoor`, `isPermanent`, `number` (street number), and UserSave fields (`color`, `isFavorite`, `personalRating`, `caption`, `tags`, `visibility`) directly on the model
- **`UpdateLocationRequest` expanded**: Now includes all PATCH-able fields (Location + UserSave) in a single request
- **`UpdateLocationResponse` model**: New response model matching `PATCH /api/locations/{id}` response shape
- **`LocationType` enum rewritten**: 15 real types (BROLL, STORY, INTERVIEW, etc.) replacing outdated generic types
- **`LocationService.updateLocation()`**: New method calling `PATCH /api/locations/{id}` for both Location and UserSave fields
- **`LocationService.deletePhoto()`**: New method calling `DELETE /api/photos/{id}`
- **`LocationStore.updateLocation()`**: Wraps service call and updates local array in-place
- **`LocationStore.deletePhoto()`**: Delete photo and refresh location data
- **`LocationsResponse.unwrappedLocations`**: Now carries UserSave fields (color, isFavorite, personalRating, caption, tags, visibility) onto Location objects
- **New `EditLocationView`**: Comprehensive edit form with all fields, tag chips, star rating, photo deletion
- **New `FilterChip` component**: Reusable chip button for type/favorite filtering
- **`LocationDetailView` updated**: Added edit button, uses `currentLocation` state for live updates after editing

## [1.2.0] - 2026-02-17

### ✨ Phase 1: User Profile & Settings

#### New Features

- **Profile tab**: View and edit profile with banner/avatar display, personal info, location, and preferences
- **Settings tab**: Privacy controls, account info, app version, and logout
- **Avatar upload**: Pick from photo library, auto-compress, upload via secure server pipeline (`POST /api/auth/avatar`)
- **Avatar delete**: Remove avatar with confirmation (`DELETE /api/auth/avatar`)
- **Banner upload**: Pick from photo library, auto-compress, upload via secure server pipeline (`POST /api/auth/banner`)
- **Banner delete**: Remove banner with confirmation (`DELETE /api/auth/banner`)
- **Profile editing**: First name, last name, bio, city, country, language, timezone, email notifications
- **Privacy controls**: Profile visibility (public/followers/private), appear in search, show location, saved locations visibility, allow follow requests
- **Change tracking**: Unsaved changes detection with Save button in nav bar
- **Image picker**: UIImagePickerController wrapper with edit support

#### Architecture Changes

- **New `UserService`**: Singleton service for profile CRUD and avatar/banner uploads with multipart form data
- **New `ProfileView`**: Full profile editing with banner+avatar header, form sections, image upload
- **New `SettingsView`**: Privacy controls, account info, logout (replaces old `BrandTabView`)
- **User model expanded**: Added `bio`, `role`, `updatedAt`, privacy fields (`profileVisibility`, `showInSearch`, `showLocation`, `showSavedLocations`, `allowFollowRequests`), onboarding fields, and `initials` computed property
- **New request/response models**: `ProfileUpdateRequest`, `PrivacyUpdateRequest`, `ImageUploadResponse`, `V1MeResponse`
- **APIClient.patch()**: New PATCH method for profile and privacy updates
- **APIClient.put()**: New PUT method for future use
- **Switched to `/api/v1/users/me`**: `getCurrentUser()` now fetches rich user data including bio, privacy settings, and onboarding state (was `/api/auth/me`)

#### Tab Bar Redesign

- Removed `BrandTabView` (Home tab) — was placeholder with app branding
- New 5-tab layout: **Locations** | **Map** | **Capture** | **Profile** | **Settings**
- Tab bar uses brand purple tint
- Logout moved from Home tab toolbar to Settings tab

## [1.1.1] - 2026-02-17

### 🔒 Security Hardening & Codebase Cleanup

#### Security Fixes

- **Debug logging gated behind `#if DEBUG`**: All `print()` statements in `APIClient.swift`, `AuthService.swift`, `PhotoUploadService.swift`, and `ConfigLoader.swift` are now wrapped in `#if DEBUG` compiler flags to prevent any logging in release builds
- **Token logging removed**: `APIClient.swift` no longer logs token prefixes — uses `[REDACTED]` placeholder instead
- **API key removed from Info.plist**: Hardcoded Google Maps API key replaced with build configuration variable `$(GOOGLE_MAPS_API_KEY)` — key should be set via `.xcconfig` file
- **Config.plist remains gitignored**: Verified `.gitignore` properly excludes `Config.plist` and `**/Config.plist`

#### Codebase Cleanup

- **Removed duplicate model files**: Deleted stale `fotolokashen/swift-utilities/Models/` directory (contained outdated copies of `User.swift`, `Location.swift`, `Photo.swift`, `OAuthToken.swift` with incorrect non-optional types). Single source of truth now at `fotolokashen/fotolokashen/swift-utilities/Models/`
- **Fixed `.github` directory**: Renamed `.gitbhub/` → `.github/` (typo fix)
- **Updated copilot-instructions.md**: Comprehensive rewrite with full architecture documentation, security checklist, API reference, development patterns, and phased roadmap

#### Dependency Notes

- **Kingfisher** and **ImageKit iOS SDK** are SPM dependencies but unused in code — to be removed via Xcode Package Dependencies UI

#### Documentation

- Updated `CHANGELOG.md` with security fixes and phased roadmap
- Updated `README.md` with current features and corrected setup instructions
- Rewrote `.github/copilot-instructions.md` with comprehensive project documentation

### Planned Phases (Feature Parity with Web App)

#### Phase 1: User Profile & Settings

- Profile editing (bio, city, country, language, timezone)
- Avatar/banner upload via secure pipeline
- Privacy controls
- Switch to richer `/api/v1/users/me` endpoint

#### Phase 2: Location Editing & Enrichment

- Edit existing locations (production notes, entry point, parking, access, indoor/outdoor)
- Favorites, tags, personal ratings, color, visibility
- Photo deletion from locations
- Type-based filtering on location list

#### Phase 3: Social Features

- Follow/unfollow users
- Public user profiles
- Followers/following lists
- Public & friends' locations on map

#### Phase 4: Search & Onboarding

- People search with typeahead suggestions
- Terms of Service acceptance (blocking modal)
- Onboarding walkthrough

#### Phase 5: AI & Support

- AI description improvement
- AI tag suggestions
- In-app member support form

---

## [1.1.0] - 2026-02-13

### 🔒 Security Enhancement - Secure Photo Upload

#### Changed

- **Photo Upload Flow**: Replaced direct-to-CDN uploads with server-mediated secure endpoint
  - All uploads now route through `/api/photos/upload` for security validation
  - Photos are associated with locations via `/api/locations/{id}/photos` endpoint
  - Removed legacy request-upload + confirm flow

#### Security Features Added

- ✅ **Virus Scanning**: ClamAV scans all uploads before reaching CDN
- ✅ **Server-Side Format Validation**: MIME type and file extension validated server-side
- ✅ **HEIC/TIFF Conversion**: Automatic conversion to web-compatible JPEG format
- ✅ **EXIF Metadata Sanitization**: All metadata strings sanitized to prevent XSS attacks
- ✅ **Orphan File Prevention**: Photos only created in database after successful upload

#### Technical Changes

- Updated `PhotoUploadService.swift` to use `/api/photos/upload` endpoint
- Added new response models: `SecureUploadResponse`, `SecureUploadDetails`, `SecureFileDetails`, `SecurePhotoMetadata`
- Added `AssociatePhotoRequest` for linking uploaded photos to locations
- Retained legacy `ImageKitUploadResponse` for backwards compatibility

#### Documentation

- Added `IOS_PHOTO_UPLOAD_SECURITY_REVIEW.md` with implementation details
- Updated upload flow diagrams in README

### Breaking Changes

- None - backwards compatible with existing functionality

---

## [1.0.0] - 2025-01-16

### 🎉 Initial Release

First production release of the Fotolokashen iOS app - a location-based photo management companion to the web application.

### Features

#### Camera & Capture

- Full-screen camera interface with device rotation support
- Photo capture with EXIF metadata extraction (GPS, timestamps)
- Location type selection (15 types with custom camera icons)
- Name, description, and tag fields for each location

#### Map & Locations

- Google Maps SDK integration with full gesture support
- Custom camera marker icons matching web app design
- Marker clustering for dense location areas
- Location list view with detail cards
- Tap markers to view location details

#### Authentication & Sync

- OAuth2 + PKCE authentication via Safari
- Secure token storage in iOS Keychain
- Auto-logout when session invalidated on another device
- Automatic sync when app becomes active

#### Geocoding

- Google Maps Geocoding API (primary)
- Apple CLGeocoder fallback (no API key required)
- Full address component extraction:
  - Street number and name
  - City, state, zip code
  - Google Place ID or Apple fallback ID

#### Photo Upload

- ImageKit integration for cloud storage
- Server-signed upload URLs
- JPEG compression with quality optimization
- Upload progress feedback

### Technical Stack

- SwiftUI with iOS 17+ deployment target
- SwiftData for local caching
- Google Maps SDK for iOS
- GMUClusterManager for marker clustering
- Async/await concurrency

### Known Limitations

- Google Maps Geocoding may return REQUEST_DENIED due to IP restrictions (Apple fallback handles this)
- Requires camera and location permissions

---

_For historical development notes, see `/docs/archive/`_
