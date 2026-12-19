# Map handoff verification

**Last updated:** 2026-12-19 11:32 EST

## Scope and result

At iOS commit `7ad95a25`, a dedicated iPhone 17e simulator running iOS 27.0
passed an isolated real-backend test of this flow:

1. A synthetic approved follower signs in, opens a follower-only location in
   Spots, and taps its address.
2. The Map tab opens the read-only detail after access verification.
3. The synthetic owner removes the follower using the real follower-removal
   endpoint. The open Map detail disappears and the app reports that the
   location is unavailable.

The test ran against a separate copy of the web app and a disposable loopback
PostgreSQL database, with the three Site Assessment/follow flags enabled only
in that backend process. The fixture contained synthetic users, a location and
an assessment. No shared flags, databases, deployments, or existing simulator
were changed. The test used a nonfunctional Maps key, so map tiles and
production Maps configuration were not verified.

The UI test used a temporary, task-owned XCUITest harness and passed one test
with zero failures. From the isolated iOS copy, the command was:

```sh
xcodebuild test -scheme fotolokashen \
  -destination 'platform=iOS Simulator,id=B6E050BE-1A9B-452E-BD5D-492EDE5671FF' \
  -derivedDataPath ../../derived -clonedSourcePackagesDirPath ../../packages \
  -disableAutomaticPackageResolution -skipPackageUpdates \
  -only-testing:fotolokashenUITests/AssessmentHandoffE2ETests/testReadOnlyHandoffDismissesAfterFollowerRemoval
```

The targeted tests below also passed: 18 XCTest deep-link tests and 10 Swift
Testing profile/handoff-access tests, with zero failures. Both commands built
the app for the dedicated simulator.

```sh
xcodebuild test -scheme fotolokashen \
  -destination 'platform=iOS Simulator,id=B6E050BE-1A9B-452E-BD5D-492EDE5671FF' \
  -derivedDataPath ../../derived -clonedSourcePackagesDirPath ../../packages \
  -disableAutomaticPackageResolution -skipPackageUpdates \
  -only-testing:fotolokashenTests/ProfileLocationAccessTests \
  -only-testing:fotolokashenTests/DeepLinkManagerTests
```

The temporary harness, backend, database and simulator are not retained, so
these commands require recreating the isolated fixture and harness.

## Saved-location detail and numeric deep-link access

The authenticated `GET /api/locations/{userSaveId}` endpoint checks that the
save belongs to the viewer and applies the current location-read policy. The
iOS owner-detail view now requires a matching response for both the save ID
and shared location ID before showing cached detail data. It rechecks every
30 seconds and on foreground return, hides the detail on failed, timed-out,
or mismatched responses, and offers a retry. This same detail view is used
from Spots, Map, and numeric location deep links, so a cached deep-link result
cannot bypass the server check.

The focused iOS run passed 18 `DeepLinkManagerTests` and 4 location-detail
tests, including denial and stale-response cases. The end-to-end handoff test
above was not rerun with this owner-detail gate because its read-only flow is
separate.

This does not yet remove stale owner-saved location previews from the Spots
list or own-location Map markers after access is revoked. Those cached
previews, background/foreground UI behavior, offline presentation, and
private/public visibility changes need further verification.

## Remaining limits

- This verifies the active, already-open handoff after follower removal, not
  private/public visibility changes, offline behavior, multi-page live
  responses, or an open handoff surviving background and foreground.
- Native Site Assessment and contact rendering were not verified.
- Cached own-save list rows and own-location Map markers still depend on the
  shared `LocationStore`; their removal after creator-access revocation has
  not been verified. Numeric deep links can resolve cached records, but the
  detail screen now blocks rendering until the authenticated access check
  succeeds.
- Release builds, real Maps credentials, physical devices, deployment and
  rollout remain outside this verification.
