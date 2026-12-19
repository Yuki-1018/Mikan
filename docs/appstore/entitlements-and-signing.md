# Entitlements, App ID capabilities, signed build

## Current entitlements (`Resources/Mikan.entitlements`)

| Entitlement | Purpose | App ID capability needed |
| --- | --- | --- |
| `com.apple.developer.icloud-services` = CloudDocuments | iCloud save/settings sync | iCloud |
| `com.apple.developer.icloud-container-identifiers` = `iCloud.com.yuki1018.mikan` | Sync container | iCloud container registered to the team |
| `com.apple.developer.ubiquity-container-identifiers` = same | Documents in iCloud Drive | Same container |
| `com.apple.developer.ubiquity-kvstore-identifier` = `$(TeamIdentifierPrefix)com.yuki1018.mikan` | Settings key-value sync | iCloud (key-value storage) |
| `com.apple.developer.kernel.increased-memory-limit` = true | Wii U (MeloCafe) titles exceed the default jetsam limit | Increased Memory Limit — **Apple approval required** |
| `com.apple.developer.kernel.extended-virtual-addressing` = true | Large virtual address space for Wii U core | Extended Virtual Addressing — **Apple approval required** |

Notes:

- The memory entitlements are in the file because CI builds the
  Wii U core on push. A provisioning profile will only include them
  after Apple approves the entitlement request for this App ID
  (request via Apple's entitlement-request process from the
  developer account; approval is per-app and not automatic).
  **Apply early** — this is on the critical path if Wii U ships in
  1.0. Fallback if denied/delayed: submission build without the
  Wii U core and without the two memory entitlements (remove the
  keys for that build; do not ship entitlements the profile lacks,
  signing will fail or strip them).
- No debugger/JIT entitlements (`get-task-allow` must be false in
  the distribution build; no `com.apple.security.cs.allow-jit` —
  that is macOS-only and must not appear), no private APIs.
- No push, App Groups, HealthKit, etc. — keep the set minimal;
  every capability is a review question.
- Unsigned CI IPA / sideload resigns do not carry these
  entitlements; `MKCloudSync` already degrades to Unavailable.
  Verify iCloud sync and Wii U memory behaviour in a properly
  signed TestFlight build, not the CI IPA.

## App ID / capabilities checklist (account holder, developer portal)

- [ ] App ID: explicit, `com.yuki1018.mikan`.
- [ ] Capability: iCloud — container `iCloud.com.yuki1018.mikan`
      created and assigned; key-value storage enabled.
- [ ] Entitlement requests submitted and approved: Increased Memory
      Limit, Extended Virtual Addressing (if Wii U ships).
- [ ] No other capabilities enabled.

## Signed build requirements

- Paid Apple Developer Program membership; team ID known.
- Apple Distribution certificate (in the signing keychain; never
  commit certificates/keys/profiles to this GPL repository).
- App Store provisioning profile for `com.yuki1018.mikan` including
  the entitlements above, or Xcode automatic signing with the team
  account generating it.
- Build with current Xcode / iOS SDK as required for uploads
  (research report: Xcode 26+ / iOS 26 SDK since 2026-04-28;
  deployment target iOS 17.0 as configured). CI uses macos-26 for
  the unsigned IPA; the signed archive must be produced where the
  distribution certificate lives (local Mac or a CI setup with
  secrets — decide; do not put signing secrets in the public repo).
- `CFBundleShortVersionString` / `CFBundleVersion` bumped for the
  release (currently 0.1.0 / 1); build number unique per upload.
- Archive validation passes: privacy manifest present in the app
  (and checked in embedded core frameworks), purpose strings for
  camera/mic/local network in all localizations, icon set complete
  including 1024x1024 marketing icon (no alpha, no trademarked art).
- `ITSAppUsesNonExemptEncryption` = true in the submission build
  (see `export-compliance.md`).
- Upload via Xcode Organizer or Transporter; process in App Store
  Connect; TestFlight internal test of the exact build (iCloud,
  camera/mic consent, Room/netplay, demo) before submitting that
  build for review.
- Export-compliance, age-rating, privacy-label, content-rights,
  and IDFA answers entered (see sibling docs); review notes pasted.
