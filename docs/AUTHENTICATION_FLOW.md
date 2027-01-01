# iOS Authentication Flow

Updated December 31, 2026, 18:58 EST.

> How the Fotolokashen iOS app authenticates via OAuth 2.0 PKCE, handles email verification, and manages deep links.
>
> **Full cross-platform docs**: See `fotolokashen/docs/guides/authentication-flow.md` in the web repo.

---

## Login Flow

```
LoginView → AuthService.startLogin()
  → ASWebAuthenticationSession opens fotolokashen.com/login
    (fresh random state + PKCE challenge; ephemeral session — no Safari cookies shared)
  → User logs in on web
  → OAuth redirect: fotolokashen://oauth-callback?code=xxx&state=yyy
  → AuthService.handleCallback()
  → Require exactly one nonempty state matching this login; reject before token exchange otherwise
  → POST /api/auth/oauth/token (code exchange, redirect_uri: fotolokashen://oauth-callback)
  → access_token + refresh_token saved to Keychain
  → isAuthenticated = true
```

Missing, empty, duplicate, mismatched or unexpected state ends the login attempt
with a sign-in verification error and clears PKCE/state. A successfully exchanged
code delivered again is still ignored, preserving the browser/deep-link duplicate
callback behavior.

**Rollout verification (October 29, 2026):** The user reports successful 1.6.2
login against preview and production. That older client does not send state;
web passthrough must remain optional for it. The new iOS build enforces state
locally. All 15 OAuth callback regression tests pass on iPhone 17 / iOS 27.0.
Physical production login with the stricter new build remains pending.

**Superseding rollout result (20:08 EDT):** The user explicitly confirmed
“1.4w/1.4 works. I tested the new app against production.” The strict-client
production login gate is closed. Earlier pending-production statements and
domain/protection failures below describe the rollout history, not current
blockers.

**Auto-login hardening (20:11 EDT):** The web exchange now requires a non-null
future expiry and atomically clears the matching token before generating
credentials. Concurrent requests cannot both consume it; expired-token cleanup
also matches the original hash/expiry to avoid clearing a replacement token.
Generation remains 32 random bytes with hashed storage and five-minute validity.
Five focused regression tests pass locally. At 20:18 EDT the user confirmed this
web fix was deployed and tested on old and new iOS builds. Phase 1 is complete;
Phase 2 is paused by request. This does not change standard OAuth login.

**Current status (user-confirmed, 19:47 EDT):** Everything is working correctly
after the domain/protection corrections. The earlier failed attempts below are
historical, not an active login blocker. The exact client/environment matrix was
not specified in this final confirmation; retain explicit release checks for
older-client compatibility and strict-build production login.

**Production retry (18:51 EDT):** The Xcode-installed strict build, still labeled
1.6.2 (62), rejected a production callback with the sign-in verification error.
Local web source was found to omit state forwarding in LoginForm and both
auth-callback redirects; that path is now corrected locally. Production's deployed
commit is unverified. Deploy the web correction, then repeat strict-build login,
logout, and login. The displayed version alone does not identify the older
App Store client.

**Preview verification (19:05 EDT):** Public JavaScript served by
`https://merkelvision.com/login` still omits state capture/forwarding, and
`/app/auth-callback` still constructs code-only custom-scheme redirects in both
paths. This was checked using synthetic callback values, without signing in.
The web fix is committed locally as `21ab0db`, but that domain is not serving
the corrected flow. Verify the Vercel deployment commit and domain assignment,
then repeat the login check; strict validation remains enabled.

**Redeploy follow-up (19:11 EDT):** After the reported fresh deployment,
`merkelvision.com` still served the same code-only callback and login chunks
(`07lm6hpruy36f.js` and `3ygtqx_67_a6y.js`). The user identified source commit
`21ab0db` and branch alias `fotolokashen-git-main-rodczaro.vercel.app`; direct
inspection of that alias redirects to Vercel authentication, so its deployed
application code could not be independently compared. Check the custom domain's
assigned deployment in Vercel; do not bypass deployment protection.

**Domain assignment confirmed by user (19:21 EDT):** `merkelvision.com` was
pointing to production, not preview. The recent attempts therefore did not test
the corrected preview deployment. Assign the test domain to the intended preview
deployment, then verify strict-build login, logout, and login again. Earlier
checks described as preview checks through this domain do not establish preview
compatibility; retest the older App Store client against the corrected preview
as well. No successful strict-build preview login has been confirmed yet.

**Login restored, user-confirmed (19:43 EDT):** Login now works with the new iOS
build after correcting domain/protection configuration. This supersedes the
preview-login blocker above. Logout/relogin, older App Store client compatibility
against the corrected preview, and strict-build production verification have not
yet been explicitly confirmed.

> **Note (fixed 2026-04-26):** `prefersEphemeralWebBrowserSession` is set to `true` so each OAuth
> session starts with a clean cookie jar. Previously `false` caused stale Safari web-session cookies
> to bleed into the in-app browser, producing a reload/redirect loop on sign-in.

## Current iOS Behavior

- Initial session restoration gates interactive authentication. Keychain read/access failures are
  not treated as missing credentials and preserve the existing session state.
- If refresh fails because of a network/server problem or malformed response, stored tokens are
  retained and the session remains authenticated even when the cached access token is expired,
  while consent remains closed and retry continues. Unrecoverable auth failures clear credentials
  and the authenticated user state.
- Interactive authentication can start only after restoration finishes, while signed out, and when
  no auth loading, browser attempt, or email-verification operation is active.
- Browser completion is owned by its specific active attempt. Stale completions and external OAuth
  callbacks without an active login are ignored.

### Legal consent after sign-in

Authenticated protected content is replaced by a non-dismissible consent screen until consent is
allowed. Returning from the background closes the gate and triggers a recheck. Becoming inactive
without backgrounding (permission prompts, Control Center, incoming calls) does not.
While a recheck runs, a session that was already allowed keeps its screens so unsaved work and the
camera survive; service requests remain blocked. If the check can't complete (for example, with no
signal), those screens also stay, with a banner offering Retry; reconnecting retries automatically.
Only a result of required replaces them with the consent screen. The screen links to
the backend's `/terms` and `/privacy-policy`; opening either link does not indicate agreement.
Both explicit toggles are required before **Agree and Continue** submits them together.

The consent state is checking, required, allowed, or unavailable. Missing consent values require
agreement; missing profile fields or a failed check make consent unavailable. A server rejection
requiring current terms also returns the state to required. A session that was never allowed shows
the consent screen while unavailable, which offers Retry without signing the user out; only Sign Out
is available there. Account deletion is in Profile > Settings. A definitive 401 after the
refresh-and-retry flow invokes session cleanup and displays a sign-in message. Transient, server,
and malformed-response failures preserve the session. See [API.md](API.md#legal-consent) for the
checks and endpoint contract.

### Unsaved location drafts

The create form saves itself on the device as a draft: metadata in a dedicated SwiftData store and
photos beside it under `Application Support/LocationDrafts`, excluded from backup. Drafts are
visible only to the account that created them, survive sign-out, and are removed when the location
is created, the user deletes the draft, or the account is deleted from this device. Deleting the
account on the web or another device leaves the files here, but no other account can see them.

**Login sheet regression check:** On 2026-12-01, login and logout were tested on
a physical device; the login sheet did not remain over the map. After changes to
session restoration or OAuth callbacks, sign out, sign in again, then relaunch
with the saved session. In both sign-in and relaunch, the map should be usable
without manually closing a login sheet.

**Additional physical-device checks not yet confirmed:**

- Open the camera, pull down and close Control Center; the camera stays open.
- Background and return during an unsaved create form; the form is still there.
- Fresh install: allow and decline each first-login permission; the app stays usable.
- Restore with and without saved credentials.
- Expired-token refresh while online and offline; confirm the resulting session state and token retention.
- Cancel browser login, retry, and deliver a late callback from the canceled attempt.
- Open an email-verification deep link while session restoration is in progress.

---

## Registration Flow (New Account)

```
LoginView → AuthService.startRegistration()
  → ASWebAuthenticationSession opens fotolokashen.com/register
  → User fills form → backend detects iOS via User-Agent
  → "Check Your Email" card shown in panel
  → User closes panel → opens email → taps verify link

  Email link: /verify-email?token=xxx&platform=ios

  →  verify-email page calls GET /api/auth/verify-email
  → Token verified → one-time autoLoginToken generated
  → autoLoginToken stored as SHA-256 hash in DB
  → Page redirects: fotolokashen://email-verified?token=xxx

  → DeepLinkManager.handleURL() receives deep link
  → AuthService.autoLoginWithToken(_:)
  → POST /api/auth/auto-login { token, client_id, device_name }
  → Server hashes token → finds user → returns access_token
  → Tokens saved to Keychain → isAuthenticated = true
  → Safari panel dismissed
```

---

## ⚠️ Known UX Gap — "Email Already Exists"

**Current behavior (broken):**

When a user opens the Create Account panel but already has an account:
1. `POST /api/auth/register` returns `409 EMAIL_EXISTS`
2. The web form shows an inline error message (toast not visible in Safari panel)
3. **The panel stays open — the user has no way to navigate to login from within the panel**

**Expected behavior:**

The panel should close and the app should prompt the user to log in instead.

**Required fix (not yet implemented):**

| Where | Change |
|---|---|
| `RegisterForm.tsx` | Detect `EMAIL_EXISTS` + iOS context → show brief message → redirect: `fotolokashen://register-redirect?action=login&reason=account_exists` |
| `AuthService.startRegistration()` | Append `&source=ios` to registration URL |
| `DeepLinkManager.swift` | Handle `register-redirect` → dismiss panel → alert user → call `startLogin()` |

See `fotolokashen/docs/guides/authentication-flow.md` for full implementation spec.

---

## Deep Links

| URL | Handler | Purpose |
|-----|---------|---------| 
| `fotolokashen://oauth-callback?code=xxx` | `AuthService.handleCallback()` | OAuth code exchange after login |
| `fotolokashen://email-verified?token=xxx` | `DeepLinkManager` → auto-login | Post-verification auto-login |
| `fotolokashen://register-redirect?action=login&reason=account_exists` | `DeepLinkManager` | ⚠️ **Not yet implemented** — "email exists" redirect |
| `fotolokashen://location/{id}` | `DeepLinkManager.navigateToLocation()` | Open a specific location |

---

## Token Security

All auth tokens (verification, reset, auto-login) are stored as **SHA-256 hashes** in the database. The raw token is sent to the user and hashed server-side on verification.

The `autoLoginToken` is:
- Generated as `crypto.randomBytes(32).toString('base64url')` on the web server
- Sent raw as a URL param in the `fotolokashen://email-verified?token=xxx` deep link
- Stored in DB as `SHA-256(rawToken)`
- On `POST /api/auth/auto-login`, the server hashes the incoming token before lookup

The token is **single-use** (cleared immediately on first use) and expires after **5 minutes**.

---

## How Platform Detection Works

`AuthService.startRegistration()` appends `?source=ios` to the registration URL. The `RegisterForm`
web component reads this query param and, on successful registration, redirects to
`fotolokashen://await-verification` to close the panel and show the native "check your email" UI.

The web backend also detects iOS via the `User-Agent` header and appends `&platform=ios` to the
verification email link, so the `verify-email` page triggers `fotolokashen://email-verified`
instead of the standard web login redirect.

---

## Key Files

| File | Role |
|------|------|
| `AuthService.swift` | OAuth PKCE flow, `startLogin()`, `startRegistration()`, `autoLoginWithToken(_:)` |
| `DeepLinkManager.swift` | URL routing, `emailVerified` flag, deep link dispatching |
| `ContentView.swift` / `LoginView` | Observes `emailVerified`, auto-triggers login |
| `Info.plist` | Registers `fotolokashen` custom URL scheme |
| `ConfigLoader.swift` | Backend URL, OAuth client ID, redirect URI |
