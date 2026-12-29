# iOS Location Web Parity Plan

**Last updated:** December 28, 2026, 7:20 PM EST
**Status:** Phases 1–6 have implementation and focused simulator test coverage. Phase 1 contracts and request/response clearing behavior are implemented. Phase 2 photo-first creation and web field payload support are implemented. Phase 3 editing, Phase 4 photo management, Phase 5 owner/public/follower detail projections, and Phase 6 sharing are implemented. Live backend mutations, physical-device, web/iOS round-trip, privacy/revocation/expiry, accessibility and manual acceptance remain under Phase 7 verification. Friend-only contact/detail fields remain unsupported until a server contract exists.

## Goal and scope

Match the web app's create, edit, detail, photo and temporary-share workflows,
using the web's field order, grouping and labels with native iOS controls. The
web app is the source of truth. Keep photo-first creation; photo-optional map
creation is deferred to a later release.

Retire favorites, personal rating and location caption from the iOS location
UI, without deleting existing stored data. Location edits do not send changes
to the favorite value. Photo captions remain in scope. Retain other iOS features
unless they conflict with the web workflow. Existing demo builds do not need
backward-compatibility work, but the updated app must support current APIs.
The legacy `details` field is not editable in iOS create/edit and is hidden
on the owner location detail screen; existing values are preserved. The
separate public share screen and API remain unchanged.
Permanent status is not editable in the iOS create or edit forms; existing
values are preserved. The shared API continues to enforce admin-only changes.
The iOS forms do not expose an environment selector; create leaves the value
unset and edit preserves existing values.

## Field inventory

| Area | Create / edit | Detail |
| --- | --- | --- |
| Identity | Name, type; address and coordinates selected through photo location or manual correction | Name, type, address, coordinates, map navigation |
| Production | Production date, production notes, tags | Production date, notes, tags |
| Access | Entry point, parking, access, operating hours; environment is not editable | Same when available |
| Contacts and permits | Contact person, phone, permit cost, restrictions | Same when permitted; permit required remains a detail-only legacy field |
| Site assessment | Lighting, power, facilities, camera department, lodging, when available | Same when available and authorized |
| Photos | Add, caption, choose primary; edit also stages deletion | Gallery, captions and available photo information |
| Visibility and sharing | Visibility controls and temporary link management | Availability depends on ownership and server authorization |
| Detail-only | Not added solely because a backend field exists | Creator, saved/created/modified dates, best time of day, shared contacts and IDs when provided by the web |

Preserve the distinction between location IDs and user-save IDs. Web forms do
not expose every database field in every workflow; implement parity with actual
web screens rather than adding all database columns to the forms.

### Field and contract matrix

The create and edit columns refer to the current web forms, not everything
accepted by the API. Detail fields are shown when present and authorized.
The iOS notes describe current implementation, not completed parity.

| Web field | Create / edit | Detail | Contract and current iOS gap |
| --- | --- | --- | --- |
| Location name | Required / required | Yes | Nonempty, max 50; iOS supports it. |
| Type | Required / required | Yes | Web filters admin-only types by role; iOS create/edit currently use standard types. |
| Address and coordinates | Selected location / read-only | Yes, with map navigation | Create requires address, place ID and `lat`/`lng`; iOS photo-first creation now supports photo-GPS correction or manual selection. Photo-optional map creation remains deferred. |
| Production date | Optional / optional | If set | Calendar day `YYYY-MM-DD`; clear with null. iOS already models calendar dates. |
| Production notes | Optional / optional | If set | Max 2,000; empty text or null clears. iOS create and edit collect it. |
| Tags | Optional / optional | If present | Max 20, each 1–25 UTF-16 units; web control rejects exact duplicates and permits ASCII letters, numbers, whitespace and hyphens. `[]` clears. iOS create and edit match these rules. |
| Environment | Optional / optional | If set | `indoor`, `outdoor`, `both` or null; iOS create omits it and edit preserves existing values without exposing a control. |
| Contact person | Optional / optional | If authorized | Max 100; empty text or null clears. iOS create and edit collect it. |
| Contact phone | Optional / optional | If authorized; callable on web | Text, max 50; empty text or null clears. iOS create and edit collect it. |
| Permit required | Not exposed / not exposed | Yes/no when present | Existing Boolean values are preserved. |
| Permit cost | Required / required when accessible | When greater than zero | Defaults to 0.00; accepts 0.00–99999.99 with at most two decimal places and no currency symbol. Legacy API nulls remain supported; a missing cost is saved as zero when the permitted editor saves. |
| Restrictions | Optional / optional | If set | Max 2,000; empty text or null clears. iOS create and edit collect it. |
| Lighting | When assessment available / same | If authorized and set | `siteAssessment.lighting`, max 2,000. iOS create exposes it only when the server confirms global availability; detail parity remains future work. |
| Power | When assessment available / same | If authorized and set | `siteAssessment.power`, max 2,000. iOS create exposes it only when the server confirms global availability; detail parity remains future work. |
| Facilities | When assessment available / same | If authorized and set | `siteAssessment.facilities`, max 2,000. iOS create exposes it only when the server confirms global availability; detail parity remains future work. |
| Camera department | When assessment available / same | If authorized and set | `siteAssessment.camera`, max 2,000. iOS create exposes it only when the server confirms global availability; detail parity remains future work. |
| Lodging | When assessment available / same | If authorized and set | `siteAssessment.lodging`, max 2,000. iOS create exposes it only when the server confirms global availability; detail parity remains future work. |
| Parking | Optional / optional | If set | Web form max 200; iOS create, edit and detail support it. The same value is used in the nested assessment when enabled. Preserve unchanged legacy over-limit text. |
| Entry point | Optional / optional | If set | Web form max 200; iOS create, edit and detail support it. The same value is used in the nested assessment when enabled. Preserve unchanged legacy over-limit text. |
| Access | Optional / optional | If set | Web form max 200; iOS create, edit and detail support it. The same value is used in the nested assessment when enabled. Preserve unchanged legacy over-limit text. |
| Operating hours | Optional / optional | If set | Max 500; iOS create, edit and detail support it. The same value is used in the nested assessment when enabled. |
| Best time of day | Not in current forms | If set | Existing iOS detail supports it; preserve existing values. |
| Shared contacts | Not in current forms | If returned and authorized | Name, role, email, phone and notes; do not infer availability from an absent or redacted response. |
| Creator, dates and IDs | Not editable fields | Saved-by, created, modified, saved, location ID and place ID where returned | Owner models retain separate created, modified and per-save dates; detail UI and other response paths still need review. Avoid confusing location and save identifiers. |
| Photos | Add on create; add, caption, choose primary and stage deletion on edit | Gallery, captions, metadata, primary indicator | Max 25. Web edit caption control allows 100 characters; iOS edit currently only stages deletion. API response metadata differs by read path. |
| Visibility | Managed through sharing rather than create or edit forms | Badge when known | `public`, `private`, `following`; iOS requires the current policy and a versioned save. New locations default to private; existing settings are preserved. |

Create and edit present the same metadata fields in the same section order,
subject to edit authorization and site-assessment availability. Create
retains its add/remove tag controls and blocks saving while unadded tag text is
present. Both title fields preserve changed over-limit input and block saving
until it is shortened; unchanged legacy values remain preserved. Photo UI
remains separate pending review.
Both forms use the same graphical production-date picker with confirmation
and clearing controls.
Address and GPS editing is deferred: create selects a location, while edit
shows it read-only. Coordinate changes require a shared web API contract and
would affect everyone who saved that location.

On PATCH, omit unchanged fields; empty text clears nullable text; an empty tags
array clears tags; null clears permit cost; boolean `false` and numeric zero
are values, not omissions. Assessment writes must be omitted when unavailable.
The four overlapping logistics values are synchronized by the server; do not
send conflicting top-level and nested values. For legacy strings over the web
limit, preserve the original unchanged value rather than truncating it.

Contacts and assessments require server authorization. Assessment omission,
null and an object represent different states; the `FEATURE_SITE_ASSESSMENT_READS`
rollout remains a web/backend decision. Signed photo URLs expire; refresh through
an authorized endpoint rather than constructing URLs.

Sources: [web form](../../fotolokashen/src/components/locations/LocationFormFields.tsx),
[additional fields](../../fotolokashen/src/components/locations/LocationAdditionalFields.tsx),
[detail panel](../../fotolokashen/src/components/panels/LocationDetailPanel.tsx),
and [API field contract](../../fotolokashen/docs/api/LOCATION_FORM_FIELDS.md).

### Cache audit

`CachedLocation` currently stores only a subset of location fields and
`toLocation()` reconstructs a partial model. The checked-in `SyncService`
downloads server locations into that cache; no production call site for
`CachedLocation.toLocation()` was found in the repository. Do not treat cached
omissions as cleared data or enable partial cached locations for editing without
fresh authorization and a complete server read. A cache schema expansion needs
separate privacy, migration and round-trip tests before adoption.

## Phase 1: Data contracts and tests

Initial work adds canonical create coordinates, site-assessment availability
decoding and request fields for web metadata. Edit requests omit unchanged
fields, can clear existing text and tags, and preserve legacy over-limit text
when untouched. Metadata-only responses retain existing save fields. Focused
contract, date and visibility tests passed on the iPhone 17e simulator.
Visibility changes now check the server's policy and include the policy,
save ID and version as preconditions. An unconfirmed change requires a fresh
read and renewed selection, rather than automatically retrying. Link management
blocks creation if the audience or availability is unconfirmed or an active
link exists. Visibility is now saved separately from the edit form and its
photo-deletion operations.

The follow-up adds explicit nullable-field and nested-assessment clearing,
changed-value validation, and partial-save reporting for photo deletion
without a visibility change. The edit form no longer offers personal rating
or location caption; stored values remain untouched. Legacy notes are read-only
because the current location PATCH does not write them.

An earlier focused iOS contract, validation and save test run passed 64 tests.
SwiftLint reported no errors in the changed Swift files; warnings remain.
For an unconfirmed metadata PATCH following photo deletion, the detail screen
now hides stale data and requires a matching authorized detail refresh before
reopening its editor. This refresh reflects the server response at read time;
it cannot prove that a timed-out write will not commit later. During the
current app session, the save also requires a fresh detail read after
navigation. Older reads cannot clear a newer uncertain edit or overwrite a
newer recovery read. Recovery across app restarts and delayed commits still
needs verification. Users should recheck the result before further edits.
This recovery now also applies when a metadata PATCH fails without photo
deletions. The editor cannot distinguish all rejected writes from uncertain
ones, so it conservatively locks the draft and requires a fresh read in either
case. Stubbed transport tests cover timeouts and malformed success responses;
a fresh read cannot rule out a later commit from a timed-out request.
Owner create, list, detail and update responses now retain the location's
last-modified timestamp and the save's separate saved timestamp. Metadata-only
updates and photo refreshes preserve the saved timestamp when it is omitted.
Focused owner-date, request-encoding, visibility and recovery tests passed.
Showing these dates in the detail UI remains Phase 5 work.
Photo-first creation sends the geocoded street name and street number as
separate fields, matching the web contract. The create request can also
represent optional favorite and permanent flags without dropping `false`;
the photo-first create screen now collects these fields and sends them through the
web create contract. Device testing passed; field-by-field web verification remains.
The existing iOS tag editor matches web character, duplicate and trimming
rules for changed tags. It preserves untouched legacy tags on unrelated edits.
The environment picker retains the original unsupported value as an option;
only an explicit canonical selection or clear changes it. Focused simulator
tests cover the request behavior; visual UI and live integration remain unverified.
Create-request encoding tests now cover all optional web metadata fields,
omission when unset, and preservation of explicit `false` and zero values.
Owner create, list, detail and update responses now verify metadata decoding
and round trips, including assessment omission, null and object states.
Public-profile photo responses now retain photo captions through read-only
detail loading and refresh. Location captions remain separate.
Public and friends feed models retain the server's omitted, null or object
assessment projection through read-only navigation. A null response is not
proof of authorization, and assessment display still requires fresh access
verification.
Social-location projections retain the per-save timestamp without treating it
as the location's creation date; existing list ordering is unchanged.
Public and friends feed models retain their different photo projections
without inventing IDs for public-feed photos. Display and authorized signed-URL
refresh remain future work.
Visibility success, conflict and timeout tests now exercise the editor, repository,
service and HTTP client together using stubbed transport responses. They verify
that a failed audience change remains unconfirmed and is not replayed or
followed by photo deletion. The user reports that device testing in the
development environment works as expected. Field-by-field cross-platform
round trips remain to be verified as the UI phases are implemented.
Share resolution now accepts the web's coordinate-free anonymous preview.
Map navigation performs a separate, authenticated, no-cache resolution and
requires the server's full projection; a preview alone never authorizes a pin.
Because the endpoint may return a preview for an expired credential as well as
a restricted viewer, a preview does not prove which account was authorized.
The share sheet still shows only preview fields; full detail parity is Phase 6.
iOS can now check the web's global site-assessment feature gate using an
authenticated, uncached request. Missing or invalid flags and request errors
remain errors, not a confirmed disabled state. This gate alone does not grant
access to a particular location; assessment UI and per-location authorization
remain future work.
The per-location assessment access endpoint now has strict saved and social
response contracts, authenticated fresh reads, identifier validation, and
in-flight session/consent checks. A null assessment remains ambiguous and
social projections do not retain contact fields. This transport is not yet
connected to the UI; future consumers must invalidate snapshots when access or
the current session changes. Social saver identifiers are user IDs, not save
IDs. Construct change-only assessment PATCH bodies instead of replaying a read
snapshot.
Phase 1 field and clearing coverage, conflict and uncertain-response tests are
complete. The CodeQL workflow successfully analyzed commit `a6a62118` on the
Phase 1 branch and uploaded its results; no open CodeQL alerts were returned.
The `protect main` code-scanning rule remains pending because `main` does not
contain the custom CodeQL workflow. Restore the workflow on `main` and verify a
main-branch scan before requiring that rule. Cross-platform field round trips,
partial cached-location safeguards and wiring fields into workflows remain
future work. Visibility policy fencing also requires a backend that enforces
the policy precondition; mixed-version deployments are unsafe. Do not treat
model support as completed UI parity.

- [x] Complete a field-by-field matrix against the current web forms and API,
      including permissions, validation, create/edit/display and clear behavior.
- [x] Extend create/update request and location response models for all required
      web fields, without emitting assessment fields when unavailable.
- [x] Represent omitted, explicitly cleared and set PATCH values correctly;
      preserve unrelated fields, zero costs, false flags and empty tags.
- [x] Preserve calendar-day production dates and `lat`/`lng` API naming.
- [x] Preserve save-ID/version visibility concurrency and refresh after conflicts;
      never replay an uncertain privacy change automatically.
- [x] Add focused encoding, decoding and form-state tests for boundary and
      round-trip behavior, including gated and redacted assessment data.
- [x] Run CodeQL on the Phase 1 branch and verify the analysis upload.
- [ ] Restore the CodeQL workflow on `main`, verify a main-branch scan, then
      restore the `protect main` code-scanning rule with errors for alerts and
      high or higher for security alerts.

**Exit:** Contract tests cover every in-scope field and clearing semantics;
cross-platform round trips are verified once UI and integration phases are ready.

## Phase 2: Photo-first creation

- [x] Keep photo-first creation in its native create screen, matching web field
      grouping and validation. Defer the combined create/edit/detail form.
- [x] Add web create fields, optional production notes and tags; make location
      details optional.
- [x] Retain camera/library creation and require at least one photo.
- [x] Support correcting or manually selecting photo location when needed.
- [x] Keep entered data and give actionable feedback on validation/upload errors.
- [x] Gate assessment controls and payload on confirmed server availability;
      failed checks do not block ordinary creation.
- [x] Verify the photo-first create flow on a development device.
- [ ] Confirm the saved create fields on web.

**Exit:** Create with every applicable web field on iOS, then verify on web.

## Phase 3: Editing

- [x] Add missing web fields to the existing edit form. Defer a unified
      create/edit/detail form as separately scoped.
- [x] Support clearing and safely preserving unchanged data.
- [x] Track form, tag and photo changes; confirm save/discard.
- [x] Remove personal-rating and location-caption editing from this screen
      without changing stored values; retain photo captions. Other screens
      still need review.
- [x] Preserve visibility concurrency and read-only location coordinates.
- [ ] Verify save/discard behavior on device and cross-platform field round trips.

**Exit:** Edits and clears round-trip across both platforms; discard makes no writes.

## Phase 4: Photo management

- [x] Add camera/library photos, edit captions, select primary and stage removal.
- [ ] Match current web limits, secure upload and signed-image behavior.
- [ ] Handle partial uploads, deletes and interrupted saves with explicit,
      actionable recovery; do not claim all changes succeeded.
      Confirm end-to-end refresh after an uncertain metadata save and deletion.
- [ ] Complete live backend, device and end-to-end Phase 4 acceptance checks.

**Exit:** Changes survive refresh on both platforms, including recovery paths.

**Code vs. verification status (updated 2026-12-24 18:38 EST):**

- **Implemented:** Native editor camera/library additions use the authenticated
  secure upload flow and staged association flow. The editor enforces the
  25-photo limit, does not count pending staged deletions as freed capacity
  until they are saved, supports staged removal, performs metadata PATCH
  before staged photo deletions, and exposes retry/reconciliation UI for
  uncertain additions and saves.
- **Caption limit:** Existing-photo and staged-caption setters enforce the
  web 100-unit limit with grapheme-safe truncation; editing other fields
  leaves untouched existing captions over the limit unchanged.
- **Camera cleanup:** Camera temporary-file cleanup failures surface generic,
  accessible feedback instead of exposing cleanup-specific error details.
- **Caption/primary mutation contract:** The verified web contract is
  `PATCH /api/locations/{id}` with `photos: [{id, caption, isPrimary}]`.
  Existing-photo rows omitted from `photos` remain unchanged. Native iOS
  prepared metadata sends only changed existing-photo rows, each with the
  complete desired caption and primary state, and orders demotions before
  the single promotion. Staged additions send their caption through the
  association POST rather than relying on a later caption-only mutation.
- **Focused tests present:** Existing-photo caption/primary mutation and
  demotion-before-promotion ordering, unchanged-row omission,
  metadata-PATCH-before-delete/partial deletion behavior, editor photo
  capacity and receipt states,
  staged upload/association success and uncertainty, retry timing and
  reconciliation.
- **Pending verification:** Implementation and focused test coverage are in
  place, but live backend, device and end-to-end checks remain pending.
- **Pending backend confirmation:** The signed-image approved-host allowlist
  is not yet confirmed by the backend.
- **Pending process/recovery contract:** Uncertain staged addition association
  and recovery do not survive process termination. A durable idempotency/status
  contract for association and recovery is still needed.
- **Pending device/recovery checks:** Phase 4 device and recovery behavior
  remains unverified, including process-restart association reconciliation.
  Phase 4 acceptance is not complete.

## Phase 5: Location detail

- [x] Present available authorized owner fields in native sections; hide
      legacy `details` and retain gallery and map
      navigation. Owner detail uses the current owner-authorized detail
      projection.
- [x] Preserve public/follower detail sources and saver user ID. Social
      assessment comes from a fresh assessment-access response using source
      `public/friend` plus a positive saver user ID. Confirmed active follows
      use the friend assessment source; pending follows do not.
- [x] Keep public contact metadata only on matching `/api/locations/public/{id}`
      responses; accept no contacts or redacted fields unless that matched
      public response supplies them. The public endpoint may independently
      return an authorized creator-public location for follower source.
- [x] Keep friend-only/follower-only records without contacts/detail endpoints;
      the friends feed itself carries only assessment. Nullable is not proof
      of permission.
- [ ] Keep friend-only contact/detail fields pending. Friends-feed locations
      expose assessment only; no supported friend-only contact endpoint is
      established. Shared-link full display is implemented in Phase 6; its live
      and manual verification remains pending.
- [x] Handle loading, empty and unavailable states, including web locations
      without photos.
- [x] Remove retired personal-rating and location-caption presentation while
      preserving stored fields and photo captions.

Focused owner, public/follower projection, redaction, identity, stale-response,
phone-action and metadata-presentation tests were added. Public/follower
projections are kept separate from `Location`; they are cleared before refresh,
on inactivity and on failure, and are not populated from sparse feed values.
Validated tel actions remain actionable, while non-dialable values remain text.
Friend-only contact/detail data are not supported by an established iOS-readable
contract. Do not infer access from nullable assessment responses. Friend-only
contacts remain Phase 5 pending; shared-link full display is implemented in
Phase 6 but not live/manual verified. No full Phase 5 verification is claimed.

**Exit:** Supported owner/public/follower projections implemented; manual
verification remains pending. Friend-only contacts remain blocked on a
supported contract. Phase 6 shared-link implementation does not establish
manual, device or cross-platform acceptance.

## Phase 6: Sharing

- [x] Implement visibility guidance and create, share, list and revoke
      temporary links.
- [x] Manage each saved location's audience in Sharing, with explicit saving
      and confirmation that changing it revokes affected links. A failed or
      unconfirmed change requires refresh and a new selection.
- Debug builds connected to a local HTTP backend use that backend's
  local-network address for local share links. These links are unencrypted and
  require network access to the development server; release builds continue
  to accept only canonical HTTPS share links.
- [x] Decode anonymous previews and authorized full responses; previews do not
      require coordinates.
- [x] Implement handling for private accounts/locations, revoked or expired
      links, access changes, rate limits and signed-photo expiry.
- [x] Revalidate active-link access and revocation on foreground/session/photo/
      link-expiry refresh triggers. This is not continuous real-time checking.
- [x] For share photos, honor the earlier of explicit photo expiry and `ik-t`.
- [x] Keep the location caption decoded for compatibility without showing it;
      photo captions remain the only captions presented. Do not fabricate a
      photo caption from the location caption.
- [x] Treat the current verified server listing as authoritative over tentative
      links returned during creation. A failed create remains unverified until
      a reload reconciles it.
- [x] Distinguish unavailable/restricted links, eligible preview access and
      server-authorized full access. An unavailable link exposes no protected
      detail; a preview shows only preview fields; full detail requires
      authorization.
- [ ] Live end-to-end privacy, revocation, expiry, signed-photo and accessibility
      checks remain pending. Simulator builds and isolated tests do not establish
      manual, device or cross-platform acceptance.
- [ ] Direct sharing to selected friends is out of scope while disabled on web.

**Review/test scope:** Location-caption decoding is covered at the model level.
There is no dedicated automated view test for caption presentation, and no UI
screenshot or UI test is claimed.

**Expiry caveat:** The separate, existing non-share `SignedLocationPhotoURL`
helper interprets `ik-t` as issue time plus one hour, while the web treats it as
an absolute expiry. The share-specific path instead uses the earlier of explicit
photo expiry and `ik-t`. Already-issued signed URLs cannot be recalled. If
post-create verification fails and the created URL is lost, the user may need to
reload or revoke the link.

**Validation record (2026-12-25 14:02:22 EST; code/build/test evidence only):**
The normal simulator Debug build passed. The focused sharing tests ran in
isolated mode; `PHASE5_ISOLATED_TESTS` must be supplied to enable that isolation.
The overlapping focused selectors reported 58 tests / 86 executions, zero
failures and zero skips. No backend mutations or services were used. Targeted
SwiftLint reported 26 warnings and zero serious issues. The build-phase SwiftLint
invocation was sandbox-blocked, but a separate targeted SwiftLint command passed.
These results do not claim live, manual, device or cross-platform verification.

**Validation record (2026-12-25 14:11:15 EST; code/test/lint evidence only):**
The focused isolated `PHASE5_ISOLATED_TESTS` suite's overlapping selectors
reported 56 tests / 88 executions, zero failures and zero skips. Targeted
SwiftLint reported 27 warnings and no serious violations. The build-phase lint
was sandbox-skipped; separate targeted SwiftLint ran. No UI screenshot or
dedicated presentation test was run. These results do not establish live,
manual, device or cross-platform verification.

**Exit:** Not complete until live and manual checks confirm links work for
permitted audiences and unavailable links do not expose protected details.

## Phase 7: Verification

- [ ] Test iOS create -> web edit -> iOS detail, and the reverse.
- [ ] Cover populated, cleared and boundary values, permissions and privacy conflicts.
- [ ] Exercise partial photo failures, signed URL expiry and share-link lifecycle.
- [ ] Add focused contract and UI tests; verify VoiceOver, Dynamic Type and devices.
- [ ] Finish a demo release checklist. Photo-optional map creation stays deferred.
- [ ] Complete device and cross-platform checks for Phases 3, 4 and 5, plus live
      Phase 6 privacy, revocation, expiry, signed-photo and accessibility checks.

## Dependencies and safeguards

Phase 1 precedes the form and display work. Phases 2 and 3 share form components;
photo management and detail follow, then sharing and end-to-end verification.
Site-assessment rollout and privacy flags remain governed by the web backend;
this work does not enable them. Do not delete stored retired-field values.
Photo-optional map creation and a unified form remain deferred. Phase 5 friend-only
contacts remain unsupported until a server contract is established.
