# Two-way Talk pilot

Live Talk is in the reading toolbar immediately after the photo question mic.
Choose your language and tap Start listening. In Detect automatically mode,
the app identifies the other language when the other person speaks. Your
reply is translated into the last detected other language. If you want to
speak first, choose the other language before starting. The same listening
control works in both directions. The app translates after a pause and then
listens for the next phrase. Replay uses the audio already received.

The browser detects a speech burst on the device, then opens one authenticated
WebSocket for that utterance. The server uses the detected language to route
the translation and returns captions and speech. The browser pauses capture
while playing the translation. It closes the microphone after one minute or
six utterances, when Stop listening is tapped, when the dialog closes, or when
the page is hidden. Photo questions use the existing image microphone.

## Pilot configuration

Talk is disabled by default. On the enabled service, A1 through A10 can
open Live Talk after the ordinary VillageLens sign-in. Talk’s language
choices are separate from the photo reader’s output language. Set the
following on the server.

| Setting | Value |
| --- | --- |
| `VILLAGELENS_TALK_ENABLED` | `1` |
| `ELEVENLABS_API_KEY` | `villagelens-talk-elevenlabs:1` |
| `OPENAI_API_KEY` | Existing `villagelens-openai-api-key:1` reference |

Both directions use the same neutral app voice to read translations. The
microphone captures each person’s natural speech. For local runs, pass
provider settings in the process environment from private configuration
outside the checkout.

VillageLens keeps captions and replay audio in page memory and clears them
when Talk closes. Conversation turns do not enter the capture gallery. Check
the provider account's data-handling settings before live use. Darija uses
the provider's Arabic language code, with a Darija instruction for translation.
Verify recognition and pronunciation with a native speaker.

Keep the existing Cloud Run instance limits. The server admits one Talk turn
at a time per instance.

## Initial rollout on December 7, 2026

- Version `2026-12-06.4`, source `ba3ecc8`, Cloud Build
  `7a8c2fcd-6f98-4431-bfdd-3cc011a8e289`.
- Image `gcr.io/villagelensai/vlens-pi-c-test:ba3ecc8`, digest
  `sha256:e12047395876b38a9b1d511d5a34100ba1d981510a9c834156f1224df08eeef4`.
- In project `villagelensai`, region `us-central1`, staging candidate
  `vlens-pi-c-test-00033-kic` passed the tagged smoke test. The tag was
  removed and `vlens-pi-c-test-00030-meb` retained all default staging traffic.
  Production revision `vlens-a-00092-7mr` received 100 percent of traffic.
- Production retained the existing runtime account, minimum zero, maximum
  one, concurrency eight, 3,600-second timeout, and existing environment.
  Talk adds its enable flag and three version-pinned secret references.
- Local checks passed 136 Python tests, 14 JavaScript tests, syntax and
  compilation checks, and `git diff --check`.
- Public verification exercised signed A3 and A6 enrollment, A7 ineligibility,
  reader assets, and Kannada reader MP3. Live synthetic speech returned
  translations and MP3 in both directions for Spanish, European Portuguese,
  and Darija, and from English to French. The Darija probe used an Arabic
  system voice reading a Darija phrase. Native Darija recognition and
  pronunciation, physical iPhone microphone and playback, and public camera
  capture still need field verification.

## A7 assignment correction

- Version `2026-12-07.1` assigns Akul’s Talk voice to A7, in line with
  `docs/TESTER_ROSTER_A5_A7_DEPLOYMENT_20260908.md`. A1 and A6 are outside
  the Talk pilot. The earlier pilot used A6 for Akul’s voice.
- Source `f975bbf`, Cloud Build `1ecaf5e5-3163-47f7-bedc-108961e5ee44`,
  image `gcr.io/villagelensai/vlens-pi-c-test:f975bbf`, digest
  `sha256:cd744841ee224620027f416e72e03c27560ce3ad6f2178aa8e29a4775fca8427`.
- Tagged staging candidate `vlens-pi-c-test-00035-xop` preserved the default
  staging revision `vlens-pi-c-test-00030-meb`. The temporary tag was removed.
  Production revision `vlens-a-00093-js4` received 100 percent of traffic and
  retained the existing secret references, service account, scaling,
  concurrency, and timeout.
- Local checks passed 136 Python tests, 14 JavaScript tests, syntax and
  compilation checks, and `git diff --check`. Both staging and the public URL
  confirmed A3 eligibility, denied Talk to A1 and A6, and returned Portuguese
  audio for a synthetic A7 turn. The public Kannada reader endpoint returned
  MP3 audio. Physical iPhone checks remain pending.

## Owner-assigned roster

- Version `2026-12-07.2` assigns A6 to Akul and A7 to Rupa. A3 and A6
  are the Talk pilot participants. The gallery check found one saved A6
  capture and an empty A7 gallery before the assignment.
- Source `4a80172`, Cloud Build `4cd8b9dc-418f-4d35-a12d-108a0c637f71`,
  image `gcr.io/villagelensai/vlens-pi-c-test:4a80172`, digest
  `sha256:cdd39adbf4bd755835bf152d4978e4662a8f43effe98ccdaeec8f201695160c8`.
- Staging candidate `vlens-pi-c-test-00037-yev` passed the signed enrollment
  and voice checks. The temporary tag was removed. Production revision
  `vlens-a-00094-tbq` receives 100 percent of traffic with the existing
  runtime account, secret references, scaling, concurrency, and timeout.
- Local checks passed 136 Python tests, 14 JavaScript tests, syntax and
  compilation checks, and `git diff --check`.
- The public URL served A7’s reader, denied Talk to A7 and A1, identified
  A6 as Akul in the reviewer gallery, and returned Portuguese MP3 for a
  synthetic A6 Talk turn. The Kannada reader endpoint also returned MP3.
  Physical iPhone testing remains pending.

## Live Talk toolbar

- Version `2026-12-07.3` replaces the installation control with Live Talk
  immediately after the photo question mic. A configured pilot tester sees
  the button in either reader language, including a reader-only session
  that needs signed enrollment before recording.
- Source `89a3d0d`, Cloud Build `f9d21b5b-39ab-4903-8005-d5fc4a27e273`,
  image `gcr.io/villagelensai/vlens-pi-c-test:89a3d0d`, digest
  `sha256:ca331a2b19cd19b8fa8def27eeb1a7ead35ebf39b89c5a1b4510b0fe20d10b09`.
- Staging candidate `vlens-pi-c-test-00039-nih` passed the toolbar, enrollment,
  and synthetic audio checks. The temporary tag was removed. Production
  revision `vlens-a-00095-fj2` receives 100 percent of traffic with the
  approved runtime and instance limits.
- Local checks passed 136 Python tests, 15 JavaScript tests, syntax and
  compilation checks, and `git diff --check`. A Chrome test at 320 pixels
  verified that Live Talk fits beside the mic, opens enrollment guidance,
  and opens turn controls after signed enrollment.
- Public checks confirmed the toolbar and A3 activation guidance, signed
  access rules, a synthetic Portuguese translation with audio, and Kannada
  reader MP3. Physical iPhone Safari checks remain pending.

## One-tap browser enrollment

- Version `2026-12-07.4` accepts `?talk=1` on existing signed enrollment
  links. It opens Live Talk after successful enrollment. The dialog can
  also exchange a pasted, same-site link for the selected tester. The
  browser needs a speaker tap to start recording.
- Source `db0e924`, Cloud Build `b47081d2-e860-45ff-9073-c7f4e3074e7c`,
  image `gcr.io/villagelensai/vlens-pi-c-test:db0e924`, digest
  `sha256:d0b89ac68451d57becf20d9e8d000c5b5e2841acb546505904552ff4fea8b017`.
- Staging candidate `vlens-pi-c-test-00041-mol` enrolled a fresh Chrome
  session through the A6 link and returned Portuguese captions and audio
  using a synthetic Web Audio stream. The temporary tag was removed.
  Production revision `vlens-a-00096-mbk` receives 100 percent traffic and
  retains the approved runtime configuration and instance limits.
- Local checks passed 136 Python tests, 18 JavaScript tests, syntax and
  compilation checks, and `git diff --check`. Chrome at a 320-pixel
  viewport verified in-place A3 activation and one-tap A6 enrollment.
- The public URL passed the same one-tap and synthetic Chrome audio check,
  signed access checks, and the Kannada reader audio probe. Physical iPhone
  testing remains pending.

## Automatic turn routing

- Version `2026-12-07.5` replaces the two speaker controls with one bounded
  listening session and adds Kannada and Hindi. In automatic mode, the
  last detected other language becomes the reply language. Selecting a
  language in advance lets the tester speak first. Kannada speech output
  uses a model that supports Kannada with the assigned pilot voice.
- Source `a790058`, Cloud Build `738e07f8-d3bb-4840-943b-e0fe4145c381`,
  image `gcr.io/villagelensai/vlens-pi-c-test:a790058`, digest
  `sha256:7a5943795eed100b95b6845fa416d271939e2d405aebfe97c82f33da03cb1fd3`.
- Local checks passed 139 Python tests, 18 JavaScript tests, syntax and
  compilation checks, and `git diff --check`.
- Staging candidate `vlens-pi-c-test-00043-kub` passed a Chrome test in which
  one Start tap handled Spanish to English followed by English to the
  detected Spanish, with replay audio after each turn. Separate synthetic
  checks passed for Kannada and Hindi to English, and for both directions
  between Kannada and Hindi. The temporary tag was removed.
- Production revision `vlens-a-00097-2lp` receives 100 percent of traffic
  with the approved runtime configuration and instance limits. The public
  checks passed for Kannada and Hindi speech to English, signed enrollment,
  and Kannada reader audio. Physical iPhone testing remains pending.

## Regular sign-in and neutral voice

- Version `2026-12-07.6` opens Live Talk to A1 through A10 through the
  existing access gate. The dialog opens the listening controls directly.
  Both translation directions use the app’s neutral voice.
- Source `c2fda6e`, Cloud Build `8993abe8-17ee-466e-b25e-feeef3e7b643`,
  image `gcr.io/villagelensai/vlens-pi-c-test:c2fda6e`, digest
  `sha256:9bb3335e42a769b1090b2bff4b53e71339269e6873e6119ae61c33bc0d500ff5`.
- Staging candidate `vlens-pi-c-test-00045-wef` passed a fresh A7 regular
  sign-in and the Spanish ↔ English Chrome exchange with neutral audio.
  The temporary tag was removed. Production revision `vlens-a-00098-9h8`
  receives 100 percent of traffic with the approved runtime and limits.
- Local checks passed 139 Python tests, 16 JavaScript tests, syntax and
  compilation checks, and `git diff --check`. Chrome at a 320-pixel
  viewport verified the listening controls for normal A1, A7, and A10
  sessions.
- Public checks confirmed regular sign-in for all ten testers, Hindi to
  English and English to Kannada audio, and the Kannada photo reader audio
  endpoint. Physical iPhone testing of this revision remains pending.

## English and Hindi direction correction

- Version `2026-12-07.7` removes recognition language hints for the English
  and Hindi pair after two Indian-English fixtures were classified as Hindi.
  The final detected language still has to match the selected pair. The
  conversation captions show the detected source and translated language.
- Source `9396bf0`, Cloud Build `ae80ada6-0ca6-4792-b6d7-7f955cf0b7de`,
  image `gcr.io/villagelensai/vlens-pi-c-test:9396bf0`, digest
  `sha256:cc13691e51f5a23ba27e7a21d0e9c0810e1968f3061ce4a14cf5462c5175dc0c`.
- Local checks passed 140 Python tests, 16 JavaScript tests, syntax and
  compilation checks, and `git diff --check`.
- Staging candidate `vlens-pi-c-test-00047-say` passed the Chrome check for
  the Indian-English tea request followed by a Hindi reply. Both captions
  showed the intended direction and replay audio was available. The
  temporary tag was removed. Production revision `vlens-a-00099-tzd`
  receives 100 percent of traffic with the approved runtime limits.
- The public URL translated both Indian-English test phrases into
  Devanagari captions with audio and the Hindi reply into English with
  audio. A separate recognition call classified the generated tea request
  audio as Hindi. Physical iPhone testing remains pending.

## Rollback

For a regression in this direction fix, restore version `2026-12-07.6`.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00098-9h8=100
```

For a regression in regular reader access, restore version `2026-12-07.5`.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00097-2lp=100
```

For a regression in automatic Talk, restore version `2026-12-07.4`.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00096-mbk=100
```

For an enrollment regression, restore version `2026-12-07.3`.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00095-fj2=100
```

For a toolbar regression, restore version `2026-12-07.2`.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00094-tbq=100
```

Restore the reader-only revision if Talk must be paused during rollback.

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00091-s7q=100
```

## Local checks

```sh
.venv/bin/python -m unittest discover -s tests
node --test tests/test_photo_reader.js tests/test_talk.js
```

The tests simulate the two speech-provider calls, the text translator, and
the phone microphone. Live credentials, network performance, and audible
iPhone playback are separate pilot checks.
