# Reader follow-up rollout

Version `2026-12-06.2` clears the prior reading and microphone status when a
new action starts. A microphone reply arriving after navigation cannot replace
the new photo. The Home Screen button uses the selected language for its
instructions. The reader uses surrounding text to resolve ambiguous source
language labels, suppresses duplicate translations, and shows the full
explanation if spoken playback fails.

The owner's A3-79 report prompted this release. Its saved English explanation
was available. The heading and historical text were French and discussed
Catalan. The service returned one speech HTTP 400 around the reported session.

## Release and verification

- Source commit `3f4132c`.
- Cloud Build `9ddd083c-1c57-4913-ade1-50742bc14b04` succeeded.
- Image `gcr.io/villagelensai/vlens-pi-c-test:3f4132c` with immutable digest
  `sha256:fc4d891badf1bdd7d6ff07a221dabf83deac92e474c92db5bea270a3325634c8`.
- Project `villagelensai`, region `us-central1`. Staging serves
  `vlens-pi-c-test-00027-wej` at 100 percent. The temporary candidate tag
  was removed. Production serves `vlens-a-00090-q9x` at 100 percent.
- The production revision preserves the prior runtime configuration,
  including minimum zero and maximum one instance, concurrency eight,
  a 3,600-second timeout, and the existing credential references.
- Staging and production health returned the new version, the access gate
  enabled, all local models present, and manual stage four. Both returned
  HTTP 302 for an unauthenticated `/a/` request, served the authenticated
  English reader and new service worker, and produced MP3 for French digits
  and Kannada text. Error-level revision logs were empty during validation.
- Local checks passed 130 Python tests, seven JavaScript tests, compilation,
  and `git diff --check`. Browser tests covered delayed mic responses,
  installation language, duplicate translations, and audio fallback.

Physical iPhone Safari camera and audible Kannada verification at the public
URL remains pending. On iPhone, reopen or refresh VillageLens and confirm the
version badge reads `2026-12-06.2` before testing A3-79 and opening another photo.

## Rollback

```sh
gcloud run services update-traffic vlens-a \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-a-00089-sw7=100
gcloud run services update-traffic vlens-pi-c-test \
  --project villagelensai --region us-central1 \
  --to-revisions vlens-pi-c-test-00024-xil=100
```
