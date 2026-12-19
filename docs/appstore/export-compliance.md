# Export compliance (encryption declaration)

## Facts from the code

Mikan bundles standard-algorithm cryptography **not provided by
Apple's OS**:

- **Crypto++** (Azahar `externals/cryptopp`, compiled in): AES used
  to decrypt user-imported game/system files with keys the user
  supplies (3DS NCCH/title decryption paths in the Azahar core).
- **LibreSSL** (Azahar `externals/libressl`, compiled in): TLS/crypto
  used by core networking (online/Room paths).
- cpp-httplib is also linked (Azahar external).
- Other cores (Dolphin, melonDS, PPSSPP, MeloCafe) contain their own
  AES/crypto implementations for their systems' file formats.

No proprietary/non-standard algorithm was identified; all of the
above are industry-standard algorithms (AES, TLS). The keys are
user-supplied and nothing is bundled, but that does not change the
analysis: the *implementation in the binary* is what counts.

This is therefore **not** the exempt case ("encryption limited to
Apple OS APIs such as HTTPS/CryptoKit/CommonCrypto"). Declaring
`ITSAppUsesNonExemptEncryption = false` would be inaccurate.

## Proposed declaration

1. Info.plist (submission build): `ITSAppUsesNonExemptEncryption`
   = **true**. Not added yet — it must be added together with the
   App Store Connect declaration below, by whoever cuts the
   submission build.
2. App Store Connect export-compliance questionnaire (account
   holder answers; wording to re-check at entry):
   - Does the app use encryption? **Yes.**
   - Is it exempt / limited to Apple OS encryption? **No** —
     bundled standard algorithms (AES/TLS via Crypto++/LibreSSL and
     core implementations), used to decrypt user files with
     user-supplied keys and for network connections the user
     initiates.
   - Proprietary/non-standard algorithms? **No.**
3. France: distributing an app with non-exempt standard encryption
   in France requires a French encryption declaration uploaded in
   App Store Connect. Options (account holder decision):
   - **A. File the French declaration** before submission and keep
     France as a territory. Document review can take ~2 business
     days; start early.
   - **B. Exclude France** from territories for the first release,
     add it later once the declaration is filed.
   Either way the ASC answers above stay the same.
4. After Apple accepts the documentation, App Store Connect issues
   an `ITSEncryptionExportComplianceCode`; add it to Info.plist if
   Apple instructs, so later builds skip re-answering.
5. US: standard-algorithm encryption of this kind is generally
   handled under the ASC questionnaire without a CCATS submission
   (that is for proprietary/non-standard crypto). An annual
   self-classification report to BIS may apply to some exempt/
   standard uses — verify with counsel; this document is not legal
   advice.

## What not to do

- Do not set `ITSAppUsesNonExemptEncryption = false` to skip the
  questionnaire; the bundled Crypto++/LibreSSL makes that false.
- Do not remove the crypto libraries to dodge the declaration;
  decryption of user files is core functionality. (Refactoring all
  cores to CommonCrypto is not realistic.)
- Keep the declaration consistent with the privacy policy and
  review notes (encryption used for user-file decryption and
  user-initiated network connections; no developer servers).
