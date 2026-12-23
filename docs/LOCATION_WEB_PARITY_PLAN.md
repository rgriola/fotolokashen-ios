# iOS Location Web Parity Plan

**Last updated:** December 23, 2026, 10:48 AM EST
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

## Phase 1: Data contracts and tests

Initial work adds canonical create coordinates, site-assessment availability
decoding and request fields for web metadata. Edit requests omit unchanged
fields, can clear existing text and tags, and preserve legacy over-limit text
when untouched. Metadata-only responses retain existing save fields. Focused
contract, date and visibility tests passed on the iPhone 17e simulator.

Remaining Phase 1 work includes the complete field/permission matrix, wiring
the new fields into workflows, policy-aware visibility updates, auditing cached
partial locations, and cross-platform integration tests. Do not treat model
support as completed UI parity.

- [ ] Complete a field-by-field matrix against the current web forms and API,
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
      deleting existing data; keep photo captions.
- [ ] Preserve visibility concurrency and read-only location coordinates.

**Exit:** Edits and clears round-trip across both platforms; discard makes no writes.

## Phase 4: Photo management

- [ ] Add camera/library photos, edit captions, select primary and stage removal.
- [ ] Match current web limits, secure upload and signed-image behavior.
- [ ] Handle partial uploads, deletes and interrupted saves with explicit,
      actionable recovery; do not claim all changes succeeded.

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
