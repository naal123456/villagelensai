# VillageLensAI session restart — 2026-09-20

This is the primary restart file for the VillageLensAI smartphone/web project.
Read it after `AGENTS.md` if the prior Codex conversation is unavailable. It
supersedes `MEMORY_SNAPSHOT_20260917.md` for current state while retaining that
document as historical context.

## Resume instruction

Work in:

```text
/Users/nn/nnagarajayya/missionlens-v2/villagelensai
```

Read, in order:

1. `AGENTS.md`
2. this file
3. `README.md`
4. `docs/IPHONE_PHOTO_IMPORT_DEPLOYMENT_20260918.md`
5. `docs/FOCUS_URDU_LANGUAGE_REUSE_DEPLOYMENT_20260917.md`
6. `docs/CURRENT_ARCHITECTURE_20260912.md`

Then run `git status --short` and preserve any user changes. Do not infer
authorization to deploy, spend money, implement deferred ideas, modify tester
assignments, or access private captures merely from this snapshot.

## Current outcome

VillageLensAI has become a practical multilingual reading and learning tool:

- Eeregowda and Umesh can photograph everyday material and hear Kannada reading
  and contextual meaning.
- A3, the owner/reviewer on iPhone, can photograph or import screenshots and
  saved images containing Kannada or other languages and understand them in
  English.
- The owner physically tested the new Photos flow and described it as
  “excellent.” This is the latest product acceptance signal.
- On 2026-09-22, the owner reported that icon-only capture A3-49 correctly
  identified the windshield-washer-fluid reservoir cap in the frunk of their
  Tesla Model 3 Standard. The result gave the owner enough context to locate
  the washer-fluid refill point after unrelated online videos had been
  misleading. This is qualitative field evidence, not a general accuracy or
  vehicle-maintenance safety claim; the source photograph remains private.
- On 2026-09-23, the owner reported that A3-50, a mixed Chinese/English mooncake
  package, was understood correctly by contextual inference while the word and
  sentence controls misidentified Han text as English and did not pronounce it.
  The authorized repair added conservative “Chinese / Han script”
  identification, mixed Chinese/English segmentation, Mandarin server speech,
  and translation routing tests. It was committed as `8914f96` and is included
  in the current deployed production lineage.
- On 2026-10-06, mobile field feedback identified an extremely small Android
  layout, missing pinch zoom, difficult navigation through the A3 reviewer's
  large gallery, noisy local OCR remaining on A3-63, and incomplete automatic
  stages on A3-64. Version `2026-10-06.1` repairs these issues with a wide-mobile
  fallback, bounded image pinch/pan, no-typing reviewer filters, explicit tester
  identity, cloud OCR replacement even when empty, and one phone-to-server bulk
  processing request. See
  `docs/MOBILE_GALLERY_RELIABILITY_DEPLOYMENT_20261006.md`.
- On 2026-12-06, the owner confirmed the mobile gallery fixes and reported
  using VillageLens to read Japanese product labels in Akihabara. The travel
  photo reader adds Spanish, Catalan, Portuguese, Arabic, and French source
  options for the upcoming trip. See `docs/TRAVEL_PHOTO_READING_20261206.md`.
- The `2026-12-06.2` follow-up clears prior-answer and translation state,
  localizes Home Screen guidance, and keeps the explanation visible when
  playback fails. See `docs/READER_FOLLOWUP_20261206.md`.
- Version `2026-12-06.3` improves Safari audio activation and uses saved
  meanings for identified Tifinagh rows. See `docs/SAFARI_TIFINAGH_20261206.md`.
- Live Talk sits immediately after the photo question mic. Version
  `2026-12-07.4` lets a signed link open the conversation directly in the
  current browser. A reader-only session can paste the link into Live Talk.
  The pilot is assigned to A3 and A6 (Akul). A7 (Rupa) uses the photo reader.
  See `docs/TALK_PILOT.md`.
- Imported WhatsApp screenshots and saved document photographs use the same
  retained OCR, inference, language, audio, gallery, and question pipeline as
  camera captures.

The product mission remains literacy and useful knowledge access for people
such as Eeregowda and Umesh. Multilingual reading for fluent users and future
school learning are valuable extensions, not replacements for that mission.

## Source and deployed production

- Repository: `https://github.com/naal123456/villagelensai`
- Branch: `main`
- Current source commit: `db0e924`
- Application version: `2026-12-07.4`
- Cloud project/service/region: `villagelensai` / `vlens-a` / `us-central1`
- Live revision: `vlens-a-00096-mbk`, 100 percent traffic
- Image: `gcr.io/villagelensai/vlens-pi-c-test:db0e924`
- Container digest:
  `sha256:d0b89ac68451d57becf20d9e8d000c5b5e2841acb546505904552ff4fea8b017`
- Cloud Build: `b47081d2-e860-45ff-9073-c7f4e3074e7c`
- Public health rechecked 2026-12-07: HTTP 200, access gate enabled, no missing
  OCR models, version `2026-12-07.4`, and stage 4 manual
- Last full local validation: 136 Python tests, 18 JavaScript tests,
  compilation and formatting checks, and one-tap and in-place enrollment
  checks in a 320-pixel Chrome viewport
- Rollback: route traffic to `vlens-a-00095-fj2` (`2026-12-07.3`)

Physical iPhone Safari testing of the public camera and Kannada-audio paths
remains pending for this version.

## Current interface and processing behavior

The unified `/a/?tester=<id>` application toggles output between Kannada and
English. A3 defaults to English. The primary toolbar now has separate sources:

- blue `🖼️` Photos: choose an existing JPEG, PNG, or WebP from the phone;
- orange `📷` Camera: open the guided live camera.

Photos selection is tagged `photo-library-v1`, labeled “Imported photo” in
English, and immediately enters the existing capture pipeline. PDF, DOCX,
multiple-image import, clipboard import, and a native iOS share extension have
not been implemented.

Evidence stages remain:

1. Tesseract `kan+eng` plus Google Vision OCR;
2. automatic `gpt-5.6-luna` compact understanding;
3. automatic `gpt-5.6-terra` contextual understanding; and
4. manual-only `gpt-5.6-sol` strongest review.

Stage 4 must never run automatically. Saved evidence, audio, and visual
analysis are reused. Switching output language translates user-facing narrative
without rerunning image analysis when compatible visual evidence exists.

## Tester roster

- A1: Eeregowda
- A2: Umesh
- A3: owner/reviewer
- A4: Selvan
- A5: Kiran
- A6: Akul
- A7: Rupa
- A8–A10: reserved/unassigned unless the owner explicitly changes them

A3 can review captures across cohorts. Other users see their own captures. Do
not change the roster from inference or rename existing retained captures.

## Confirmed product principles

- Read visible source material first, then explain it in the chosen language.
- Keep inference contextual, human, educational, and grounded in the image.
- Preserve numbers with their units and preserve calendar/table relationships.
- Express uncertainty; a completed model call is not proof of correctness.
- Cache results so navigation and language switching do not repeat paid calls.
- Only one reading/action control is active at a time.
- Keep user questions contextual to the image, selected region, and prior turns.
- Keep credentials, access codes, photographs, audio, personal messages, and
  raw provider payloads out of Git and ordinary logs.
- Imported WhatsApp screenshots are currently retained like camera captures.
  Use non-sensitive samples until a separately authorized temporary/private mode
  is designed.

## Discussed future directions — do not implement yet

The owner explicitly asked to celebrate and discuss these ideas without making
changes. They are not an active implementation request:

### Writing in another language

Potential flow: understand incoming material, compose a reply in English or by
voice, generate a natural target-language response, show the English back-
translation, speak it for verification, then copy/share it. This could help A3
reply in Kannada and eventually help low-literacy users compose messages.

### Learning and schools

Potential learning ladder: alphabet, sound, word, sentence, grammar, object,
concept, practice, and recall. A future school experience should distinguish:

- Read — what does this say?
- Understand — what does this mean?
- Learn — teach it step by step.

For homework, prefer explanation and progressive hints over simply producing
answers. Any school pilot needs permission, age-appropriate behavior, private
captures, minimal collection of names/faces, uncertainty, and special care for
medical, chemical, machinery, or other safety claims.

### Deferred input formats and native integration

- PDF/document upload may be useful later but was deliberately deferred while
  Photos is tested.
- A native iOS Share Extension could eventually support WhatsApp → Share →
  VillageLens. The current iPhone flow is screenshot → VillageLens → Photos.
- General phone/WhatsApp control is not available from the browser POC.

## Parallel project boundaries

- `../villagelens-wearable`: Raspberry Pi autofocus camera as an external eye,
  quality selection, secure capture bridge, physical I/O, calibration, and CAD.
  Its first phase reuses this phone/browser pipeline rather than copying it.
- `../villagelens-model-eval`: repeatable model accuracy, latency, and cost
  evaluation. It must not silently change production routing.
- `../smart-glasses-phase1`: prior research archive, not this deployable app.

## Safe next-turn procedure

1. Ask for or receive the owner's newest test observation; do not invent a new
   feature priority from the deferred ideas above.
2. Identify the exact tester and capture label when diagnosing image behavior.
3. Distinguish cached historical evidence from current-version results.
4. For changes, add focused tests and run the complete suite before committing.
5. For deployment, bump all synchronized version locations, preserve Cloud Run
   minimum zero/maximum one/concurrency eight, verify public health and traffic,
   record the build/digest/revision/rollback, and obtain physical-device
   confirmation before claiming full acceptance.
6. Commit and push documentation snapshots; never put secrets or field content
   into them.

## Suggested prompt for a restarted Codex session

> Work in `/Users/nn/nnagarajayya/missionlens-v2/villagelensai`. Read
> `AGENTS.md` and `docs/SESSION_RESTART_20260920.md` completely before acting.
> Preserve existing user changes and production cost/privacy controls. Continue
> from the deployed iPhone Photos-import milestone only after reviewing the
> owner's newest field feedback. Treat the writing, school-learning, PDF, and
> native-share ideas as deferred discussion unless the owner explicitly asks to
> implement one.
