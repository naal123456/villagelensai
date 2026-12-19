# VillageLensAI restart snapshot · December 19, 2026

Resume on main at `milestone-2026-12-19-ios-1.7-43`. Check
`git status -sb` and `git log -1 --oneline` before editing.

## Next physical check

The paired iPhone has VillageLensAI 1.7 (43). Open Live and tap Start Live
Camera. Confirm preview and spoken response. Then stop, select Use my
location, verify the city, start again and ask for vegetarian cafés nearby.
Check the Google link. Record the exact message and time if startup fails.

Build 42 had five session requests accepted with HTTP 201, yet the user
could not connect. A separate Mac WebRTC check connected and confirmed both
setup messages. The phone failure remains undiagnosed. Build 43 starts media
on session start while search and city setup finish. Device installation
was verified. Live camera and microphone on this phone still need a retest.

## Configuration and recovery

- Mount MissionLens1TB. Signed builds and Xcode caches are under
  `/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera`.
  Check free space on the Mac before building. The internal disk was low.
- The signed app is in `Device-1.7-43/VillageLens.app` under that directory.
  Reinstall `Device-1.7-42/VillageLens.app` to roll back the last startup change.
- The reader uses https://villagelensai.com. For iPhone pilot builds set
  `VILLAGELENS_LIVE_CAMERA_ORIGIN=https://live-camera---vlens-pi-c-test-jgvn2mf6pq-uc.a.run.app`.
  Keep `VILLAGELENS_LIVE_WEB_SEARCH=NO`. The one-minute Live pilot uses
  Google browser links. Use Talk for two-person translation.
- See [iPhone build notes](../ios/VillageLens/README.md), the
  [feature map](CLIENT_FEATURE_MAP.md) and
  [photo group rollout](GROUP_PHOTO_ROLLOUT_20261219.md).

## Validation

91 signed simulator tests, 162 Python tests and 17 web tests passed.
The checkpoint covers iOS, share extension, web reader, API and tests.
No cloud deployment is required to resume this check.
