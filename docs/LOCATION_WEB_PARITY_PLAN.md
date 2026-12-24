# iOS Location Web Parity Plan

**Last updated:** December 24, 2026, 1:15 AM EST
**Status:** Phase 1 in progress

## Goal and scope

Match the web app's create, edit, detail, photo and temporary-share workflows,
using the web's field order, grouping and labels with native iOS controls. The
web app is the source of truth. Keep photo-first creation; photo-optional map
creation is deferred to a later release.

Retire personal rating and location caption from the iOS UI, without deleting
existing stored data. Photo captions remain in scope. Retain other iOS features
unless they conflict with the web workflow. Existing demo builds do not need
backward-compatibility work, but the updated app must support current APIs.

## Field inventory

| Area | Create / edit | Detail |
| --- | --- | --- |
| Identity | Name, type; address and coordinates selected through photo location or manual correction | Name, type, address, coordinates, map navigation |
| Production | Production date, production notes, tags | Production date, notes, tags |
| Environment and access | Indoor/outdoor/both, entry point, parking, access, operating hours | Same when available |
| Contacts and permits | Contact person, phone, permit required, permit cost, restrictions | Same when permitted |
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
| Address and coordinates | Selected location / read-only | Yes, with map navigation | Create requires address, place ID and `lat`/`lng`; iOS currently requires photo GPS. Manual photo-location correction is Phase 2, not photo-optional map creation. |
| Production date | Optional / optional | If set | Calendar day `YYYY-MM-DD`; clear with null. iOS already models calendar dates. |
| Production notes | Optional / optional | If set | Max 2,000; empty text or null clears. iOS edits it but does not collect it on create. |
| Tags | Optional / optional | If present | Max 20, each 1–25 UTF-16 units; web control rejects exact duplicates and permits ASCII letters, numbers, whitespace and hyphens. `[]` clears. iOS edit matches these rules; create still needs a control. |
| Environment | Optional / optional | If set | `indoor`, `outdoor`, `both` or null; iOS supports editing, not creation. The editor displays and preserves an unchanged unsupported legacy value, including when a user reselects it. |
| Contact person | Optional / optional | If authorized | Max 100; empty text or null clears. iOS detail supports it, forms do not. |
| Contact phone | Optional / optional | If authorized; callable on web | Text, max 50; empty text or null clears. iOS detail supports it, forms do not. |
| Permit required | Optional / optional | Yes/no when present | Boolean; `false` must be preserved. iOS detail currently only shows yes; forms need controls. |
| Permit cost | Optional / optional | When greater than zero | Nonnegative finite number; null clears and zero must be preserved. iOS detail supports it; forms need controls. |
| Restrictions | Optional / optional | If set | Max 2,000; empty text or null clears. iOS detail supports it; forms do not. |
| Lighting | When assessment available / same | If authorized and set | `siteAssessment.lighting`, max 2,000. iOS has model support but no form or detail control. |
| Power | When assessment available / same | If authorized and set | `siteAssessment.power`, max 2,000. iOS has model support but no form or detail control. |
| Facilities | When assessment available / same | If authorized and set | `siteAssessment.facilities`, max 2,000. iOS has model support but no form or detail control. |
| Camera department | When assessment available / same | If authorized and set | `siteAssessment.camera`, max 2,000. iOS has model support but no form or detail control. |
| Lodging | When assessment available / same | If authorized and set | `siteAssessment.lodging`, max 2,000. iOS has model support but no form or detail control. |
| Parking | Optional / optional | If set | Web form max 200; iOS edits and displays it but does not collect it on create. Preserve unchanged legacy over-limit text. |
| Entry point | Optional / optional | If set | Web form max 200; iOS edits and displays it but does not collect it on create. Preserve unchanged legacy over-limit text. |
| Access | Optional / optional | If set | Web form max 200; iOS edits and displays it but does not collect it on create. Preserve unchanged legacy over-limit text. |
| Operating hours | Optional / optional | If set | Max 500; iOS detail supports it, forms do not. |
| Best time of day | Not in current forms | If set | Existing iOS detail supports it; preserve existing values. |
| Shared contacts | Not in current forms | If returned and authorized | Name, role, email, phone and notes; do not infer availability from an absent or redacted response. |
| Creator, dates and IDs | Not editable fields | Saved-by, created, modified, saved, location ID and place ID where returned | Owner models retain separate created, modified and per-save dates; detail UI and other response paths still need review. Avoid confusing location and save identifiers. |
| Photos | Add on create; add, caption, choose primary and stage deletion on edit | Gallery, captions, metadata, primary indicator | Max 25. Web edit caption control allows 100 characters; iOS edit currently only stages deletion. API response metadata differs by read path. |
| Visibility | Managed through sharing rather than shared web form | Badge when known | `public`, `private`, `following`; policy and version determine audience and concurrency. iOS supports edit but needs current policy confirmation. |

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
link exists. A visibility save followed by an unconfirmed photo deletion
reports partial success and requires a refresh.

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
creation controls and additional field wiring remain Phase 2 work.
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
followed by photo deletion. A live cross-platform integration test is still needed.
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
Remaining Phase 1 work includes completing field and clearing coverage,
end-to-end conflict and uncertain-response testing, and cross-platform
integration. Visibility policy fencing also requires a backend that enforces
the policy precondition; mixed-version deployments are unsafe. Safeguarding
partial cached locations and wiring fields into workflows remain future work.
Do not treat model support as completed UI parity.

- [x] Complete a field-by-field matrix against the current web forms and API,
      including permissions, validation, create/edit/display and clear behavior.
- [ ] Extend create/update request and location response models for all required
      web fields, without emitting assessment fields when unavailable.
- [ ] Represent omitted, explicitly cleared and set PATCH values correctly;
      preserve unrelated fields, zero costs, false flags and empty tags.
- [ ] Preserve calendar-day production dates and `lat`/`lng` API naming.
- [ ] Preserve save-ID/version visibility concurrency and refresh after conflicts;
      never replay an uncertain privacy change automatically.
- [ ] Add focused encoding, decoding and form-state tests for boundary and
      round-trip behavior, including gated and redacted assessment data.
- [ ] Before Phase 1 ends, re-enable the iOS `codeql.yml` workflow and restore
      the CodeQL code-scanning rule in the `protect main` ruleset. Its previous
      thresholds were errors for alerts and high or higher for security alerts.

**Exit:** Contract tests cover every in-scope field and clearing semantics;
cross-platform round trips are verified once UI and integration phases are ready.

## Phase 2: Photo-first creation

- [ ] Build shared native form sections following web layout and validation.
- [ ] Add web create fields, optional production notes and tags; remove the
      iOS-only requirement for location details.
- [ ] Retain camera/library creation and require at least one photo.
- [ ] Support correcting or manually selecting photo location when needed.
- [ ] Keep entered data and give actionable feedback on validation/upload errors.
- [ ] Gate assessments on server availability and permissions.

**Exit:** Create with every applicable web field on iOS, then verify on web.

## Phase 3: Editing

- [ ] Reuse the shared form and add missing web fields.
- [ ] Support clearing and safely preserving unchanged data.
- [ ] Track form, tag and photo changes; confirm save/discard.
- [ ] Remove personal-rating and location-caption controls from iOS UI without
      deleting existing data; edit controls are removed, while other screens
      still need review. Keep photo captions.
- [ ] Preserve visibility concurrency and read-only location coordinates.

**Exit:** Edits and clears round-trip across both platforms; discard makes no writes.

## Phase 4: Photo management

- [ ] Add camera/library photos, edit captions, select primary and stage removal.
- [ ] Match current web limits, secure upload and signed-image behavior.
- [ ] Handle partial uploads, deletes and interrupted saves with explicit,
      actionable recovery; do not claim all changes succeeded.
      Confirm end-to-end refresh after an uncertain metadata save and deletion.

**Exit:** Changes survive refresh on both platforms, including recovery paths.

## Phase 5: Location detail

- [ ] Present web fields in native sections, with gallery and map navigation.
- [ ] Use server-authorized owner, public, follower and shared projections;
      respect contact and assessment redactions.
- [ ] Handle loading, empty and unavailable states, including web locations
      without photos.
- [ ] Remove retired personal-rating and location-caption presentation.

**Exit:** Each available web detail field is visible to an authorized viewer.

## Phase 6: Sharing

- [ ] Match visibility guidance and create, share, list and revoke temporary links.
- [ ] Decode current anonymous preview and authorized full responses; previews
      must not require coordinates.
- [ ] Handle private accounts/locations, expired or revoked links, rate limits,
      access changes and signed-photo expiry.
- [ ] Direct sharing to selected friends is out of scope while disabled on web.

**Exit:** Links from either platform open correctly for permitted audiences and
unavailable links do not expose protected details.

## Phase 7: Verification

- [ ] Test iOS create -> web edit -> iOS detail, and the reverse.
- [ ] Cover populated, cleared and boundary values, permissions and privacy conflicts.
- [ ] Exercise partial photo failures, signed URL expiry and share-link lifecycle.
- [ ] Add focused contract and UI tests; verify VoiceOver, Dynamic Type and devices.
- [ ] Finish a demo release checklist. Photo-optional map creation stays deferred.

## Dependencies and safeguards

Phase 1 precedes the form and display work. Phases 2 and 3 share form components;
photo management and detail follow, then sharing and end-to-end verification.
Site-assessment rollout and privacy flags remain governed by the web backend;
this work does not enable them. Do not delete stored retired-field values.
