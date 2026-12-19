# Age rating questionnaire — proposed answers

Answer for the app **as shipped**: Mikan bundles no game content, so
no content descriptor applies to anything in the binary. User-imported
games are not distributed by the app. Precedent: Delta, Folium, and
Manic EMU are rated 4+ with the same empty-library model (research
report 2026-12-17). Metadata (icon/screenshots) must be 4+-appropriate
regardless of the final rating (guideline 2.3.8).

Re-check the exact question wording in App Store Connect at entry
time; Apple revised tiers (4+/9+/13+/16+/18+) and added social-media
questions in 2025–2026, with further descriptors announced for
2027-01-12.

## Content descriptors — all "None"

| Question | Answer | Rationale |
| --- | --- | --- |
| Cartoon/fantasy violence | None | Nothing bundled |
| Realistic violence | None | Nothing bundled |
| Sexual content / nudity | None | Nothing bundled |
| Profanity / crude humor | None | Nothing bundled |
| Alcohol, tobacco, drugs | None | Nothing bundled |
| Horror/fear themes | None | Nothing bundled |
| Gambling (simulated or real) | None / No | No gambling feature |
| Medical/treatment information | None | n/a |
| Mature/suggestive themes | None | Nothing bundled |

## Capability / interaction questions

| Question | Answer | Rationale |
| --- | --- | --- |
| Unrestricted web access | No | No browser, no web views to arbitrary sites, no URL loading in app code |
| User-generated content | No | No broad distribution: no feed, uploads, sharing service, or public content. Local import/play only. Room/netplay usernames and room names are visible only to the peers the user connects to |
| Messaging and chat | No | No chat feature in the app (Room shows participant names only). In-game communication, if a user-imported game provides it over Pretendo/netplay, is the game's, not the app's — see risk note |
| Social media | No | No social features, accounts, or feeds |
| Advertising | No | No ads, no ad SDK |
| In-app purchases | No | No StoreKit code |
| Location sharing | No | No location API use |
| Made for Kids | No | Not directed at children |

Expected result: **4+**.

## Risk notes / decision

- Guideline 4.7.5 (identify software exceeding the age rating,
  age-restriction mechanism) applies to software the app *offers*.
  Mikan offers/downloads nothing; state this in Notes for Review.
  A reviewer may still argue user games can exceed 4+. Mitigation
  options, account holder's choice:
  1. Keep 4+ (precedent: Delta/Folium/Manic).
  2. Voluntarily set a higher rating override (e.g. 9+ or 13+) to
     pre-empt the objection, at the cost of discoverability.
- Online play (Room, netplay, Pretendo) means users can interact
  with other players inside games. If App Review treats that as
  messaging/UGC, expect a rating increase request rather than a
  hard rejection; the questionnaire answers above are the honest
  description of the app's own features. Do not add chat, public
  room browsing, or content sharing without re-answering this
  questionnaire (and guideline 1.2 duties: filtering, reporting,
  blocking).
- Parental controls: none built in. If a higher rating is chosen,
  Apple's age-rating system handles storefront gating; no in-app
  age gate is proposed.
