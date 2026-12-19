# Photo analysis and Live Camera rollout, December 19, 2026

The production service `vlens-a` in `villagelensai/us-central1` serves
`vlens-a-photo-c1cd614` at 100 percent of traffic. Live Camera is disabled
on production. Instant uses GPT-6 Luna, Think uses GPT-6.2 Sol with medium
reasoning, and Advanced uses GPT-6.3 Astra with high reasoning.

The `live-camera` tag on `vlens-pi-c-test-photo-live-c1cd614` enables the
access-gated Live Camera evaluation at
`https://live-camera---vlens-pi-c-test-jgvn2mf6pq-uc.a.run.app`. Default test
service traffic stays on `vlens-pi-c-test-00030-meb`. Both services keep zero
minimum and one maximum instance. The evaluation uses the existing tester
access and OpenAI Secret Manager references. The native client stops its
evaluation session at one minute.

The release overlays the preceding production image from source
`96610ab8f24c4192805a6a5ef51225efe13c10c6` with scoped source commit
`c1cd61481dd0778b3e28925bda2b2e113c503ae1`. Cloud Build
`bf697e94-c6df-485f-82f8-1f29b67c092e` produced
`gcr.io/villagelensai/vlens-pi-c-test@sha256:8392af935dc16c8a3eb17e4e9a9986e26f9e1868f53fe1adada7ccdb39ca3706`.
The checked release patch and overlay Dockerfile are under
`/Volumes/MissionLens1TB/DeveloperData/VillageLensAI-Releases/2026-12-19-photo-live`.

## Validation

- 154 Python tests and 17 browser tests passed for the scoped release.
- The tagged test revision returned all three expected Responses models
  and an Advanced answer to a question about a synthetic sign.
- The public endpoint required tester sign-in, served web version
  `2026-12-18.1`, and returned valid explanations from Luna, Sol, and Astra
  in 4.0, 9.2, and 11.3 seconds respectively. Public Kannada Think returned a
  Kannada explanation, and its speech request returned MP3 audio.
- The initial production audit did not block the traffic switch when its
  check failed. The audit after the switch confirmed matching workload
  settings, access gate, secret references, and scale limits. Live Camera
  remained disabled on production.
- A synthetic Chrome WebRTC session on the tagged test revision received
  HTTP 201, negotiated H.264 video and audio, and received `session.started`
  without provider errors. It used synthetic media.
- All 79 iOS simulator tests passed. CoreDevice verified installation of
  VillageLensAI 1.7 (36) on the paired iPhone. The signed bundle is at
  `/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-36/VillageLens.app`.
  The iPhone Safari camera and Kannada playback check and a physical
  Live Camera session still require device testing.

## Rollback

Restore the preceding production revision and remove the pilot tag
independently.

```sh
gcloud run services update-traffic vlens-a --project villagelensai \
  --region us-central1 --to-revisions vlens-a-00100-lmd=100
gcloud run services update-traffic vlens-pi-c-test --project villagelensai \
  --region us-central1 --remove-tags live-camera
```

Build 35 remains available as the iPhone rollback bundle.
