# Map handoff verification

**Last updated:** 2026-12-19 11:21 EST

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

## Remaining limits

- This verifies the active, already-open handoff after follower removal, not
  private/public visibility changes, offline behavior, multi-page live
  responses, or an open handoff surviving background and foreground.
- Native Site Assessment and contact rendering were not verified.
- The own-saved-location and location-ID deep-link paths remain a separate
  privacy review: `DeepLinkManager.resolveLocation` can return a cached save
  without a fresh access check, and own-save list/detail presentation can use
  cached `LocationStore` data. Their revocation behavior was not tested here.
- Release builds, real Maps credentials, physical devices, deployment and
  rollout remain outside this verification.
