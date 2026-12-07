# Safari speech and Tifinagh reading rollout

The owner reported that Arabic and French taps on A3-83 were silent until
another tap on the photo. During the session, the server returned HTTP 200
with audio-sized responses for all 24 observed speech requests. Safari's
actual playback was unconfirmed for those requests.

The reader now starts or resumes audio on a reading tap, selects the
browser's media playback mode when supported, and lets an interrupted audio
context recover without waiting indefinitely. Microphone recording uses
the browser's automatic audio mode.

A3-83 also exposed an OCR error on a trilingual Moroccan sign. Digits and
degree symbols were OCR guesses for a Tifinagh line whose saved explanation
identified the English meaning as “Port.” The reader uses the saved line
mapping to speak the English meaning for those Tifinagh rows. Actual
numeric text on other lines keeps its original reading.

## Rollout and validation

- Version `2026-12-06.3`, source `5572c70`.
- Cloud Build `83adb3cb-d326-4b90-be5f-5bc4b75940b9` succeeded.
- Image `gcr.io/villagelensai/vlens-pi-c-test:5572c70`, immutable digest
  `sha256:6e06cb53075a01835fa35306fe35aa107fd7da8c1caa2b04a4ea238c4fc07f7b`.
- Cloud Run project `villagelensai`, region `us-central1`. Staging revision
  `vlens-pi-c-test-00030-meb` and production revision `vlens-a-00091-s7q`
  each received 100 percent of traffic. The temporary staging tag was removed.
- Production runtime configuration matched the prior revision. Both services
  retain minimum zero, maximum one, concurrency eight, and a 3,600-second timeout.
- Local checks passed 130 Python tests, ten JavaScript tests, compilation,
  and formatting checks. Browser regressions cover audio activation,
  interrupted contexts, and Tifinagh line audio.
- Staging and production health showed the expected version, gate enabled,
  all models present, and manual stage four. The authenticated reader and
  service worker served the update. Arabic, French, and Kannada sample speech
  returned MP3 audio. Error-level logs were empty during validation.

Physical iPhone Safari verification of playback and camera capture for this
version remains pending.

## Rollback

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00090-q9x=100
gcloud run services update-traffic vlens-pi-c-test \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-pi-c-test-00027-wej=100
```
