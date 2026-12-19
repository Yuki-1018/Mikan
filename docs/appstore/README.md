# App Store submission preparation

Prepared 2026-12-19 against `main` at 88af9d9 (#156; #157 CI running
at preparation time). Basis: research report
`appstore-emulator-compliance-20261217-0229` (guidelines verified live
2026-12-17) plus a code audit of this repository on 2026-12-19.
**Nothing here submits anything.** Submission is an account-holder
action in App Store Connect.

App identity: Mikan, bundle ID `com.yuki1018.mikan`, iOS 17.0+,
iPhone + iPad, 11 localizations (ja, en, zh-Hans, zh-Hant, ko, es,
fr, de, pt, it, ru), site https://mikan.yuki1018.com/

## Files

| File | Contents |
| --- | --- |
| `metadata.md` | Name/subtitle/description/keywords/promo/URLs, 11 languages, limits validated |
| `age-rating.md` | Age-rating questionnaire answers with rationale |
| `privacy.md` | Data audit, App Privacy label answers, PrivacyInfo.xcprivacy audit |
| `export-compliance.md` | Encryption declaration (bundled Crypto++/LibreSSL) |
| `review-notes.md` | Paste-ready Notes for Review + demo decision |
| `screenshots.md` | Screenshot plan, sizes, rights rules |
| `entitlements-and-signing.md` | Entitlements, App ID capabilities, signed-build requirements |

## Code audit summary (2026-12-19)

Verified in `Mikan/` + `Bridge/` source:

- No accounts, no analytics/ads/trackers, no StoreKit/IAP, no
  `NSURLSession`/HTTP calls and no hard-coded URLs in app code.
- No games/BIOS/keys bundled, no download feature, no ROM/key links,
  no in-app browser, no artwork scraping. Import is local (Files /
  Documents). Share sheet is used only for user-initiated save export
  (`.3ds.sav`) and screenshots.
- No JIT: cores are interpreter-only, excluded at compile time, CI
  audits binaries for JIT symbols. Cores are bundled frameworks,
  never downloaded at runtime (guideline 2.5.2).
- Network features, all user-initiated: Azahar Room (ENet, host/join
  by address, username + room name shared with peers), libretro
  lockstep netplay (TCP 55435, host/join by address), 3DS online via
  Pretendo when the user enables online LLE with their own system
  files, Artic setup (LAN transfer from the user's own console).
- iCloud: CloudDocuments container `iCloud.com.yuki1018.mikan` +
  key-value store; saves/states/settings sync to the user's own
  iCloud account (`MKCloudSync`).
- Camera/microphone: used for emulated in-game camera/mic. Purpose
  strings exist in Info.plist (Japanese base). **Gap:** permission is
  currently requested at every 3DS game start
  (`Bridge/MKCore.mm`, `startWithBootPath:`), not per game/session
  with native consent UI as guideline 4.7.3 / 5.1.1 expects. Fix
  before submission; see `privacy.md`.
- Bundled crypto: Crypto++ and LibreSSL are compiled in (Azahar
  externals; see `THIRD_PARTY_NOTICES.md`). This is standard-algorithm
  encryption not provided by the OS, so export compliance is **not**
  the exempt case. See `export-compliance.md`.
- No bundled homebrew demo exists today. Reviewer-testing risk
  (2.1/4.2); decision required, see `review-notes.md`.

## Pre-submission checklist

Code / build (developer):

- [ ] Decide bundled homebrew demo (recommended) and ship it, or
      accept empty-library review risk.
- [ ] Camera/mic: request only when a game needs it, native
      per-session consent, deny-and-continue, visible indicator.
- [ ] Confirm final bundled system set in the signed build; make
      `metadata.md`, in-app system list, and screenshots match it
      exactly (Wii U/PS2 experimental status included).
- [ ] PrivacyInfo: archive in Xcode, generate the privacy report,
      reconcile required-reason APIs (see `privacy.md`).
- [ ] Add `ITSAppUsesNonExemptEncryption` = true to Info.plist for
      the submission build (see `export-compliance.md`); not added
      yet because it must match the ASC declaration.
- [ ] Localized camera/mic/local-network purpose strings for all 11
      languages (check `Resources/*.lproj/InfoPlist.strings`).
- [ ] Privacy policy reachable in-app as well as at the URL
      (guideline 5.1.1(i)); support contact in-app or via support URL.
- [ ] Version/build numbers set for release (currently 0.1.0 / 1).
- [ ] Clean-install test on the oldest supported device class
      (iOS 17 floor), no placeholder UI, no crashes (2.1).
- [ ] Screenshots per `screenshots.md`, own UI/demo only.
- [ ] License audit sign-off (parallel work): GPLv3-or-later
      corresponding source published, in-app notices present.

Account holder only (Apple account; cannot be delegated to CI/agents):

- [ ] Apple Developer Program membership active (paid), agreements
      accepted in App Store Connect (incl. EU DSA trader status if
      distributing in the EU; tax/banking only if paid/IAP — Mikan is
      free with no IAP).
- [ ] Register App ID `com.yuki1018.mikan` with capabilities:
      iCloud (container `iCloud.com.yuki1018.mikan`), Increased
      Memory Limit, Extended Virtual Addressing. The two memory
      entitlements need Apple's approval via the entitlement request
      process before a profile will include them — apply early; see
      `entitlements-and-signing.md`.
- [ ] Create the app record in App Store Connect (name Mikan,
      bundle ID, SKU, primary language).
- [ ] Apple Distribution certificate + App Store provisioning
      profile (or Xcode automatic signing with the team account).
- [ ] Enter metadata from `metadata.md`, age rating from
      `age-rating.md`, privacy labels from `privacy.md`, export
      compliance from `export-compliance.md` (incl. French
      declaration upload if France is a territory, or exclude
      France), content-rights declaration (app contains no
      third-party game content).
- [ ] Choose territories and price (Free), category.
- [ ] Upload the signed build (Xcode archive / Transporter), select
      it for the version, paste `review-notes.md` into Notes for
      Review, answer IDFA/encryption questions.
- [ ] Submit for review; respond to App Review messages.

## Open decisions for the account holder

1. Homebrew demo: bundle or not (recommended: bundle).
2. France: file the encryption declaration or exclude France at
   launch (see `export-compliance.md`).
3. Age rating: answer for 4+ per precedent, or voluntarily higher
   (see `age-rating.md`).
4. Category: Entertainment vs Games.
5. If memory-entitlement approval is denied/delayed: ship without
   Wii U (and the memory entitlements) or wait.
