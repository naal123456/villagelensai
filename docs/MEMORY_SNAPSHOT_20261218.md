# VillageLensAI recovery snapshot · December 18, 2026

Read this file and [AGENTS.md](../AGENTS.md) to resume. The working tree has
uncommitted web, API, and iPhone changes. The base commit is
`527a90eccdda07a53bde0f0e1ac099225f30e31e` on `main`. Preserve the current
working files when resuming.

## Start here

1. Reconnect and unlock **NN USA Phone**. Its last verified installed and
   launched version was **VillageLensAI 1.7 (31)**. Build **1.7 (32)** is signed
   and ready. The Mac reported the phone offline during the install checks.
2. Install build 32 from
   `/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-32/VillageLens.app`.
   The signed rollback is in the corresponding `Device-1.7-31` directory.
3. Open a shared photo and analyze it in Kannada. Tap **Translate → English**
   beside **Copy**. Verify that the photo and the original explanation stay
   visible, the English result appears below, and each result can be exported.
4. Retry a WhatsApp share with five or more photos. Verify the larger
   selection if WhatsApp offers Share to iOS. Test both **Analyze photo** and
   **Skip photo** with a mixed share.

## iPhone behavior and verification

- The **Photos** menu offers Photo Library, Take Photo, Choose File, and
  Google Drive through Files. The web tester path is `/a/`.
- **Translate Text** keeps every text item supplied by the clipboard, appends
  later pastes, and defaults to Kannada. It uses shorter Kannada segments and
  retries incomplete passages in smaller pieces.
- The share extension accepts text and up to 100 images, subject to the
  sending app. It translates the text first, then offers analysis separately
  for each photo. Photos upload only after **Analyze photo** and do not enter
  the gallery. The extension loads small previews on demand.
- Build 32 translates an existing explanation on the same screen in the
  share extension and the photo reader. It sends the explanation text to
  the translation route. For additional supported iPhone languages, a Kannada
  explanation uses English as the intermediate input.
- All **72 iPhone simulator tests** passed for build 32, including the
  Kannada-to-English text route and the additional-language input.
  The last API suite passed **154 tests**. iPhone development signing uses
  the existing trusted profile. Keep package and build caches on the 1 TB
  drive. The simulator test products ran from a temporary internal-disk copy.

## Coconut-tree case and model research

The tester received a photo of a coconut tree with suspected beetle damage.
A general image analysis succeeded in Kannada and asked for more evidence.
A whole-tree view, a close-up of visible damage, and a clear insect photo
would give the professor more context. The current app accepts a batch but
analyzes one photo at a time. Analyzing all views together is open work.

BioCLIP 2.5 Huge is the MIT-licensed Imageomics model trained on NVIDIA GPUs.
It is available as downloadable weights of about 3.94 GB. The paper reports
stronger species identification than plant disease classification. Use any
proposed species match as a clue until it is validated on relevant photos.
BioCLIP is a research candidate for VillageLensAI.
[Model and benchmarks](https://huggingface.co/imageomics/bioclip-2.5-vith14)
· [BioCLIP 2 demo](https://huggingface.co/spaces/imageomics/bioclip-2-demo)

## Server and rollout state

- The last observed production revision was `vlens-a-00100-lmd` in
  `villagelensai` on Cloud Run. General shared-photo analysis uses the existing
  `/api/read/3` route without a capture ID.
- Recent analysis requests recorded OpenAI `429 insufficient_quota`. The
  user later confirmed a photo analysis succeeded. Check current request and
  error codes before concluding there is still a quota problem.
- The local API changes for typed questions about unretained photos and for
  longer translation responses await rollout approval. The photo-question
  endpoint is `POST /api/read/ask`.
- Live Talk uses ElevenLabs and the existing translation pipeline. The
  deferred-destination server changes are local. Native Live Camera uses
  GPT-Live 1.2 under a separate disabled evaluation flag. A live staging test
  needs explicit owner approval. Use the existing Cloud Run limits.
- Read the [client feature map](CLIENT_FEATURE_MAP.md),
  [iPhone build and verification notes](../ios/VillageLens/README.md), and
  [API settings](../api/README.md) for implementation and rollback details.

## Recover the source from the archive

Use a separate checkout of the base commit. Apply `tracked.patch` and copy
the contents of `untracked/` into that checkout with their relative paths.
`BASE.txt` identifies the base commit and `SHA256SUMS` verifies the contents.
The working checkout can be used directly when it is intact.
