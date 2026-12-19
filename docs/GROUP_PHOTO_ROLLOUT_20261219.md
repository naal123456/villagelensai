# Group photo analysis rollout, December 19, 2026

The production service `vlens-a` in `villagelensai/us-central1` serves
`vlens-a-photo-group-429953b` at 100 percent of traffic. The public
`/health` version is `2026-12-19.1`. Live Camera continues on the
`live-camera` tag of the test service. Both services keep the existing
scale limits and Secret Manager references.

Source commit `429953bc08d272b86fdcaf3b0da5c7b83fe68177` builds on the
preceding production source `c1cd61481dd0778b3e28925bda2b2e113c503ae1`.
Cloud Build `cdba41b0-d250-43d9-be8d-d3904bc3257a` produced
`gcr.io/villagelensai/vlens-pi-c-test@sha256:cb312d30cfc2567621038ca1a683c127663437dca164dcf66225297bc8b2a29a`.
The release patch and overlay Dockerfile are under
`/Volumes/MissionLens1TB/DeveloperData/VillageLensAI-Releases/2026-12-19-photo-group`.

- The scoped release passed 156 Python and 17 browser tests.
- Instant, Think, and Advanced each combined details visible in two
  different synthetic photos on the tagged candidate.
- Production required tester sign-in. The same two-photo Think request
  returned a combined answer, and single-photo Think still returned Sol.
- All 80 iOS 26.5 simulator tests passed on rerun. The first run hit a
  disk-space error in a voice-profile test. CoreDevice installed and confirmed
  build 1.7 (37) on the paired iPhone. The signed bundle is at
  `/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-37/VillageLens.app`.
  WhatsApp group import and analysis still need a physical iPhone test.

To roll back the server, route production to the preceding revision. To roll
back the phone, install the signed 1.7 (36) bundle.

```sh
gcloud run services update-traffic vlens-a --project villagelensai \
  --region us-central1 --to-revisions vlens-a-photo-c1cd614=100
```
