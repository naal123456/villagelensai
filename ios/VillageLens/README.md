# VillageLensAI for iPhone

VillageLensAI is a SwiftUI app for iOS 17 and later. It uses a native still
camera, the system Photos picker, a touchable reading overlay, and native
microphone and playback controls. It connects to the same VillageLensAI API and
tester gallery as the web reader.

The first reading appears before the automatic summary and detailed reading.
Independent review is requested by tapping the fourth indicator. That indicator
shows consensus only when the server validates it. Native Live Talk uses the
existing language pairs and sends audio in bounded speech turns.

## Import, translate, and share

- Tap **Photos** to choose **Photo Library**, **Take Photo**, **Choose File**,
  or **Google Drive (in Files)**. The file options open the iPhone document
  picker for saved images up to 50 MB. To see **Drive** under **Browse →
  Locations**, install and sign in to Google Drive, then enable it under
  **Files → Browse → More → Edit**. Apple
  documents [how to enable file providers](https://support.apple.com/en-us/102238).
- Copy text or a photo and tap **Paste** on Home. Text is appended to the
  draft and starts translating there. Clear the draft to start over.
  Kannada is the initial translation destination. Choose another language
  from the target menu. Kannada and English use the tester API.
  iOS 18 and later also list Apple’s on-device languages. A language pair
  may require a download or be unavailable for the source text.
- In WhatsApp or another app, choose **Share → VillageLensAI**. When the
  share is ready, tap **Done** and return to VillageLensAI. The shared text
  and photos load in the same area as **Choose photo** and **Paste**.
  iOS may ask for paste permission. The handoff stays on this device for
  five minutes. If a large selection cannot be queued, **Work in the share
  sheet** remains available.
- Pasted photos show up on Home. Tap **Analyze photo** to send a selected
  photo for an explanation, **Open in reader** to use the regular photo
  tools, or **Skip photo** to remove it. A typed photo question requires
  server support.
- If WhatsApp limits Share for a mixed selection, save the image and use
  **Photos → Photo Library**, then tap **Explain**.
- Below a photo, **Translate photo text** expands the recognized text in place
  with the reader language selected. Text translated while reading a word or line also
  has export actions. **Explain** shows the same actions for its returned
  passages. Tap **Translate** next to **Copy** on a photo explanation to
  choose another language. The photo and original explanation stay on the
  screen, and the new translation appears with its own export actions.
  **Share** opens the system share sheet for WhatsApp, Messages, and other
  available apps. **Save to Files** writes a UTF-8 text file, and **Copy**
  puts the result on the clipboard.

The signed share extension reuses the app’s tester session through the
Keychain and keeps incoming text and photos in memory. The extension sends
a selected photo only when the user taps **Analyze photo**. Analysis does not
add the photo to the gallery.

## Live Camera evaluation

From the reader, select the answer language at the top, then open **Live
Camera**. Once the evaluation server is enabled, tap **Start Live Camera**,
point the rear camera at a sign or object, and ask a question. The screen
shows the camera preview and captions. **Reply caption delay** is measured
from the end of the question caption to the start of the answer caption on
the session timeline. It measures caption timing rather than phone speaker
playback. **Stop**, leaving the screen, and the one-minute timer stop the
camera and microphone.

Use Live to ask about what the camera sees, get information, or open a site
or app. Show a menu, station sign, or museum label to give Live context.
Before starting, tap **Use my location** to add your current city to the
session for questions such as “Find a coffee shop near me.” The city appears
before it is shared. Choose **Clear location** to start without it. Live
can open a contextual Google search for any topic, or hand off to Apple
Maps or Uber where appropriate. Use **Talk** on Home for translation between
two people.

For a device check, ask for the original wording and a Kannada translation
of a printed sign. Point to a different object during the answer and ask
about the new view. Test a blurred sign and compare the result after taking
a still photo. Check that Stop and navigating back turn off both sensors.

The native media transport is the pinned
[WebRTC M154 SDK](https://github.com/stasel/WebRTC/releases/tag/154.0.0).
The [API configuration and rollback](../../api/README.md#live-camera-evaluation)
are documented with the server. This evaluation is separate from the
still-photo POC and requires an enabled evaluation server.

## Install from Xcode

1. Open `VillageLens.xcodeproj` and select the **VillageLens** scheme.
2. In **Signing & Capabilities**, enable automatic signing and select the same
   development team for **VillageLens** and **VillageLensShare**. If the
   default `org.villagelens.reader` is registered to another team, change the app
   bundle ID, the extension’s bundle ID prefix, and the extension’s Keychain
   access group together in `project.yml`.
3. Connect and unlock your iPhone. Trust the Mac if prompted, enable Developer
   Mode if prompted, and select the iPhone as the run destination in Xcode.
4. Run the app. Sign in with your existing tester and access code, or paste
   your signed VillageLens invitation. Later launches reuse the Keychain
   session until it expires or you sign out.

The included project opens directly in Xcode. To regenerate it after changing
`project.yml`, run `xcodegen generate` from this directory.

## Development build

On 2026-12-08, Xcode 26.6 built, signed, installed, and launched version 1.6
(build 7) of `org.villagelens.reader` on the paired iPhone 17 Pro running iOS
26.6.2. The signed bundle is at `DerivedData/Device-1.6/VillageLens.app`.
The previous build is at `DerivedData/Device-1.5/VillageLens.app`, and the
development profile expires on 2026-12-15. Build artifacts are ignored by Git.

The owner confirmed text reading on the first iPhone build and reported a
French photo playing with a Spanish voice. The current release uses the
browser’s order for the reader controls, shows **Photo language** on the main
screen, and offers an **Explain** lightbulb with a progress state and text
output. Selecting **Français** applies to an already opened photo. Auto
uses the text and nearby lines when it can identify a language confidently.
The native reader now starts in English and saves each tester’s output choice.

Version 1.3 shows the captured photo before its upload finishes. The reader
uses the web palette, three automatic analysis bars, a manual consensus bar,
and an elapsed timer. The automatic bars update independently as evidence
arrives. Word, line, and object overlays accept taps at normal zoom. Live Talk
keeps the audio session open between turns, sends the same 100 ms packets as
the browser, and displays partial captions during a turn.

Version 1.4 waits for the detailed analysis when needed, then reads the
returned sections in order and highlights the relevant regions. The explanation
stays beneath the photo in the reader scroll. Object mode adds main-text and
calendar boxes, selects the smallest hit region when boxes overlap, and reads
visible text before the region description.

Version 1.5 trials alternating speaker roles with **Me** and **Other person**
controls. With echo cancellation enabled on the active audio route, the phone
can keep one turn in memory while another is translating or playing. A turn
can survive a one-second pause. Same-language replies show a caption with
optional replay. Recognized English–Hindi mixed replies are directed to English.
When the audio route lacks echo cancellation, the screen reports the playback
pause. The trial uses the existing production API contract.

Version 1.6 adds a persistent manual speaker choice during the Talk session.
Automatic choice switches after a completed utterance. The client selects the
listener's target language for each turn, so Kannada or English speech assigned
to **Me** can reach Hindi. It waits through 2.2 seconds of quiet, offers **Done
speaking**, and keeps new audio from starting during an active utterance. The
session pauses after 45 seconds of inactivity, 12 turns, or three minutes, then
finishes the in-progress or queued work. **Turn details** shows the assigned
speaker, detected source, requested target, status, and elapsed time in memory.

Version 1.7 adds an optional **Voice profile** in Live Talk and the tester menu.
Record two samples and save once. The profile can be replaced or removed from
either entry point. Setup recordings stay in memory. Only the two derived
speaker embeddings are saved in this iPhone’s Keychain, scoped to the signed-in
tester. The app uses the bundled [WeSpeaker model](Models/NOTICE.md) to compare
the opening audio of an **Auto** turn locally before selecting a translation
target. The existing Talk service receives the buffered conversation audio
after speaker routing. **Me** and **Other person** take priority, and short or
uncertain samples use turn order. **Turn details** identifies the routing choice.

The 1.7 development build (build 8) is signed and staged at
`DerivedData/Device-1.7/VillageLens.app`. Version 1.6 remains available at the
path above for rollback. The final signed simulator run passed 25 native tests
including Keychain persistence and bundled model inference. The API and
browser suites passed 140 and 16 tests respectively. A local smoke test
matched two segments from one public speech example and distinguished a second
example. Enrollment and speaker accuracy in live conversation on the paired
iPhone remain to be checked.

Build 9 shows the installed version and build in the **Tester settings** menu
opened from the person icon. Both values come from the app bundle. The signed
bundle is staged at `DerivedData/Device-1.7-9/VillageLens.app`. The signed
build 8 at the path above is available for rollback. All 26 native simulator
tests passed, including the label check in English and Kannada.

Build 10 adds the compact version and build next to **VillageLensAI** on the
reader and sign-in screens. Live Talk shows **Me**, **Other person**, and
**Auto** before starting and while listening. **Translate for me** controls
incoming output and **Speak to them** controls outgoing output. The service
detects spoken languages per turn. When **Speak to them** is set to **Auto**,
it follows the detected language of the other person’s last completed turn
in that session and uses Hindi until one is detected. The language settings
apply when a turn is submitted for translation. The signed bundle is staged
at `DerivedData/Device-1.7-10/VillageLens.app`. Build 9 is available for rollback.
All 27 native simulator tests and seven browser Talk tests passed. The
simulator showed the build next to the title. On 2026-12-08, build 10 was
installed and launched on the paired iPhone 17 Pro. The device app inventory
confirmed version 1.7, build 10. Live conversation testing remains pending.

Build 11 puts **Start/Stop** at the top of Live Talk, followed by **Me** and
a row with **Other person** and **Auto**. Manual speaker changes apply to the
next turn and can correct a current turn it still has buffered. A finished
queued turn keeps its speaker. **Auto** listens to both speakers and checks
the saved voice profile, using turn order for uncertain or short speech.
All 28 native simulator tests passed. On 2026-12-08, the signed build at
`DerivedData/Device-1.7-11/VillageLens.app` was installed and launched on the
paired iPhone 17 Pro. The device app inventory confirmed version 1.7, build 11.
A spoken two-person check remains pending. The signed rollback bundle is
version 1.7 build 10 at the path above.

Build 12 finishes an active manually assigned turn when the user switches
speaker buttons. In manual mode, selecting **Other person** during an
outgoing turn readies that speaker for after the translation plays. The
app waits through translation and playback before accepting the next turn.
A translation with missing or unplayable server audio falls back to the
iPhone voice. If the detected source already matches the output language,
Live Talk shows a caption and offers Replay. All 31 iPhone simulator tests
and 10 Talk API tests passed. On 2026-12-08, the signed app at
`DerivedData/Device-1.7-12/VillageLens.app` was installed on the paired
iPhone 17 Pro and verified in its app inventory. The spoken handoff and
voice matching still need a two-person device test. Build 11 is the rollback
point.

Build 13 keeps Live Talk text on the iPhone, newest turn first. Each turn
contains the speaker, recognized words, and translation. **Turn details**
distinguishes a corrected source from the recognition service’s reported
language. The app stores the text per tester in protected files excluded
from backups. Start, Stop, and closing the screen keep saved turns. Text
received before an interrupted translation is retained. Earlier builds
did not save conversation text. The signed bundle is staged at
`DerivedData/Device-1.7-13/VillageLens.app`. All 33 native tests, 10 Talk API
tests, and seven browser Talk tests passed. Build 12 is the rollback point.

If an incoming reply is tagged English and contains Hindi text, the app
uses the existing text translation route for English output. Suspect
English captions in a Hindi conversation can also be checked through that
route. A result with the same words remains a caption. Server request
metadata confirms English-output requests during the device test. It
contains no spoken-language result or conversation text.

Build 14 adds **Resync** while Live Talk is listening. It cancels the
current and queued turns, stops playback, and resumes with a fresh
microphone buffer. Any text already received stays in **Conversation**,
along with earlier turns. Speaker and translation selections are
retained. Automatic speaker order starts with **Me** again and can still
use the enrolled voice profile. Resync refreshes the idle timer while
keeping the existing session limits. All 35 native simulator tests
passed. The signed bundle is staged at
`DerivedData/Device-1.7-14/VillageLens.app`. On 2026-12-08, build 14 was
installed over build 12 and launched on the paired iPhone 17 Pro. The
device app inventory confirmed version 1.7, build 14. Build 13 is
available as a signed rollback bundle.

Build 15 adds end-of-speech timings in **Turn details**. Separate milestones
show when the turn closed, the app signaled the end of audio, the transcript
arrived, the translated text arrived, the audio arrived, and playback
started. The timer starts at the last frame identified as speech. The
playback milestone uses the player start or the iPhone voice start callback.
The summary shows the median and, after at least five samples, the 95th
percentile for up to 20 recent played turns per speaker. Older saved turns
retain their elapsed time from capture onset.

All 37 native simulator tests, 10 Talk API tests, and seven browser Talk
tests passed. On 2026-12-08, the signed build at
`DerivedData/Device-1.7-15/VillageLens.app` was installed and launched on
the paired iPhone 17 Pro. The device inventory confirmed version 1.7,
build 15, and the app container still held all 12 previously saved turn
files. A spoken test is needed for the first end-of-speech measurements.

In the December 8 build 14 device test, four saved English-to-Hindi
translations took 6.6 to 16.5 seconds from capture onset to translation
completion. Cloud Run used one vCPU with startup boost enabled. During the
test window it averaged 3.0 percent CPU, with a highest sampled interval
mean of 13.4 percent. Its single observed startup took about 0.8 seconds.
The duration of an open Talk request includes audio capture and does not
isolate translation or playback. A short-turn performance target to test
is a median of two seconds and a 95th percentile of four seconds from the
end of speech to first playback. Build 14 is the rollback point.

Build 16 shows the native camera or imported photo on the canvas after
local preview decoding. JPEG encoding and upload follow in the background.
The preview and upload share orientation and dimensions. The camera
favors speed when capturing a still and offers a retry if capture takes
more than ten seconds. A simulator test held the upload response and
verified that the photo was already available to the canvas. Build 15 is
the rollback point. All 40 native simulator tests and nine browser photo
reader tests passed. On 2026-12-08 the signed build at
`DerivedData/Device-1.7-16/VillageLens.app` was installed and launched on the
paired iPhone 17 Pro. The device inventory confirmed version 1.7, build 16.
The owner reported that the native photo appeared almost immediately.
Measured shutter-to-preview time and low-light capture remain to be tested.

Build 17 opens Live Talk from the reader with the iPhone Back button.
The Start/Stop and speaker toolbars stay above the conversation, with
newest turns first. Live Talk opens in **Me**. Tap **Auto** to enable
automatic speaker detection, and tap it again to restore the last manual
speaker. **Me** and **Other person** switch to manual mode immediately.
The **Talk options** menu contains the two translation outputs, voice
profile, replay, and turn details. The signed bundle is at
`DerivedData/Device-1.7-17/VillageLens.app`. All 41 simulator tests
passed. A simulator preview with two synthetic turns showed both
translations below the pinned controls. On 2026-12-09 the paired
iPhone 17 Pro reported version 1.7, build 17 after installation.
Live two-person testing remains pending. Build 16 remains available at
the path above for rollback.

Build 18 uses the reader's rounded rectangular buttons for Live Talk,
with icons for each speaker choice. **Reset** beside Start/Stop resumes
with a fresh turn and keeps the saved transcript. **Clear** asks for
confirmation before removing saved turns for the signed-in tester on
this iPhone. Clearing keeps language and speaker selections and drops
any in-progress turn. All 42 simulator tests passed, including a
check that cleared turns stay gone after reopening and another tester's
turns remain available. The iPhone-size simulator preview showed both
toolbars above the conversation. On 2026-12-09 the paired iPhone 17 Pro
reported version 1.7, build 18 after installation. The signed bundle
is at `DerivedData/Device-1.7-18/VillageLens.app`. Build 17 is the
rollback point.

Build 19 shows the translation above the speech transcript in a turn.
Auto keeps the last selected or identified speaker when the voice
profile cannot confidently assign the next turn. Turn details records
manual selection, a voice-profile result, or fallback to the last
speaker. The native client also sends its requested output language
for the server-side recognition fallback. All 42 simulator tests
passed. On 2026-12-09 the paired iPhone 17 Pro reported version 1.7,
build 19 after installation. The signed bundle is at
`DerivedData/Device-1.7-19/VillageLens.app`. Build 18 is the rollback
point. A live voice-profile match on the phone remains to be verified.

Build 20 checks that both enrollment samples match before saving a
new voice profile. **Check my voice** compares a fresh sample against
that profile on the iPhone without saving the sample. Auto assigns a
turn when the profile returns a match or a clear difference. When the
result is inconclusive, Live Talk waits for **Me** or **Other person**
and keeps the audio in memory until the user chooses, resets, or the
session ends. All 44 simulator tests passed. On 2026-12-09 the paired
iPhone 17 Pro reported version 1.7, build 20 after installation. The
signed bundle is at `DerivedData/Device-1.7-20/VillageLens.app`.
Speaker accuracy for the enrolled tester on the physical iPhone
remains to be checked. Build 19 is the rollback point.

Build 21 keeps **Auto** active when **Me** or **Other person** confirms
one uncertain turn. The next turn goes through voice matching again.
**Turn details** records why the app requested a speaker, including a
missing profile, short speech, an inconclusive match, or an unavailable
check. The build 20 device log confirmed that selecting Me for an English
turn had incorrectly left Me active for the next Hindi reply. All 45
simulator tests passed. On 2026-12-09 the paired iPhone 17 Pro reported
version 1.7, build 21 after installation. The signed bundle is at
`DerivedData/Device-1.7-21/VillageLens.app`. Build 20 is the rollback
point. Repeat the two-speaker test to check voice matching on the phone.

Build 22 separates Manual and Auto. Manual keeps the selected speaker
until another speaker is chosen. An Auto speaker hint applies to the
current unassigned turn or the next turn, then clears. Turn details
labels turns routed by a hint. **Turn timing** in Talk options stores
Natural or Quick per tester. Natural keeps the 2.2-second silence
timer. Quick uses the browser's 0.7-second timer.

Both public Talk routes reported GPT-6 Luna. With the same synthetic
speech and an immediate finish command, the browser route returned
audio in 1.99 seconds for English to Hindi and 1.26 seconds for Hindi to
English. The iPhone route returned audio in 1.06 and 1.37 seconds
respectively. Four identical text inputs sent to each translation
model took a median of 1.05 seconds for GPT-6 Luna and 1.52 seconds
for GPT-5 mini. The API measurements came from the Mac. Earlier
device timings showed a 2.2-second silence wait before submitting a
turn, 1.5 seconds longer than the browser's threshold. Auto can also
hold a turn while it waits for a voice match or the user's hint.
All 48 simulator tests passed. Simulator previews showed both mode
layouts above the transcript. On 2026-12-09 the paired iPhone 17 Pro
reported version 1.7, build 22 after installation. The signed bundle
is at `DerivedData/Device-1.7-22/VillageLens.app`. A spoken comparison
of Natural and Quick is pending. Build 21 is the rollback point.

Build 23 separates **Manual**, **Auto**, and **Voice Check**. Manual
retains the selected speaker. Auto can start transcription before
selecting a destination when the server advertises deferred target
selection. A distinct language cue or single-turn hint chooses the
destination. Shared English and mixed speech prompt for a speaker.
On an older server Auto accepts a hint for each turn. Voice Check
uses the saved on-device profile. Turn details distinguishes a
language cue, a hint, and a voice-profile result.

All 52 simulator tests passed. On 2026-12-09 the paired iPhone
17 Pro reported version 1.7, build 23 after installation. The
signed bundle is at `DerivedData/Device-1.7-23/VillageLens.app`.
Build 22 is the rollback point. End-to-end Auto on the public API
requires the deferred-target revision. The server rollout is pending
owner approval. Content-based turn detection is a separate follow-up.

Build 24 makes continuous **Lines** read each original line and then its
translation into the top-bar language. Lines already in that language
play once. **Photo language** guides original text recognition and
pronunciation. The simulator verified Portuguese followed by English
and a single reading of an English line. All 53 simulator tests passed,
and the public API returned Portuguese audio and an English translation
for the synthetic phrase. On 2026-12-09 the paired iPhone 17 Pro reported
version 1.7, build 24. The signed bundle is at
`DerivedData/Device-1.7-24/VillageLens.app`. Build 23 is the rollback
point. Playback of the saved capture on the physical iPhone is pending.

Build 25 adds Files & Drive, text translation from the iPhone share sheet or
clipboard, and text-file exports for translated text and photo explanations.
On 2026-12-18, Xcode 26.6 signed the app and embedded share extension.
All 57 simulator tests passed, including imported image preview, message
chunking and mixed Kannada preservation, and selection-level translation.
The paired iPhone 17 Pro reported version 1.7, build 25 after installation.
The signed bundle is under
`DerivedData/DeviceBuild-1.7-25/Build/Products/Debug-iphoneos/VillageLens.app`.
The app and extension development profiles expire on 2026-12-25. The iPhone
reported Developer Mode enabled and rejected the launch with a signing or
profile-trust error. Physical WhatsApp handoff, Google Drive import, and
export checks are pending.
The app uses the existing public origin and API. For rollback, the previous
1.7 (24) artifact requires fresh signing because its profile expired on
2026-12-15. Safari at `/a/` remains available during a rollback.

Build 26 adds the native Live Camera evaluation. Xcode 26.6 signed the app
and the paired iPhone 17 Pro reported 1.7 (26) after installation. The
signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device/Build/Products/Debug-iphoneos/VillageLens.app`.
The 60 simulator tests passed, including a local WebRTC offer and answer with
audio, H.264 video, and the events channel, plus caption timing tests.
The 150 API tests passed, including the disabled pilot and mocked signaling.
The first launch was blocked by a development profile-trust error. After the
owner trusted the Apple Development profile on the iPhone, CoreDevice
confirmed a successful launch. The server flag remains disabled.

Build 27 groups Photo Library, Take Photo, Choose File, and Google Drive
under Photos. The paired iPhone reported 1.7 (27) and CoreDevice confirmed
launch. All 61 simulator tests passed, including the photo menu source
routing test.

Build 28 uses shorter source segments for Kannada and retries an incomplete
passage in smaller pieces while keeping the translations that succeeded.
On 2026-12-18 the public API recorded HTTP 500 responses from an unterminated
translation JSON string; the live revision allowed 160 output tokens per
request. The iPhone reported 1.7 (28) and CoreDevice confirmed launch.
All 63 simulator tests and 152 API tests passed. The exact tester message
still needs a device retest. The server-side budget and error-handling
patch is local. The signed build 27 rollback bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-27/VillageLens.app`.

Build 29 collects all text items in a paste or iPhone share and appends
later pastes to the same translation draft. The paired iPhone reported
1.7 (29) and CoreDevice confirmed launch. All 64 simulator tests passed,
including the ordered multi-paste test. A WhatsApp selection remains a
device check. The signed build 28 rollback bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-28/VillageLens.app`.

Build 30 accepts shared text and up to four photos. The iPhone reported
1.7 (30) and CoreDevice confirmed launch. The 67 simulator tests and 154 API
tests passed, including photo analysis without a gallery capture ID and
the new question route. General analysis uses the existing public reader.
The specific-question route requires a server rollout. Verify mixed shares
from WhatsApp on the device. The signed build 29 rollback bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-29/VillageLens.app`.

Build 31 accepts up to 100 shared photos, loads small previews on demand,
and uses the larger image only for the photo selected for analysis.
All 70 simulator tests passed. The signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-31/VillageLens.app`.
After the iPhone reconnected, CoreDevice installed and launched the app.
The phone reported 1.7 (31). Build 30 is available for rollback at the
corresponding `Device-1.7-30` path.
The public photo request on 2026-12-18 returned 503 after the provider
reported insufficient quota. Build 31 displays the service availability
error separately from an unreadable photo.

Build 32 adds **Translate** beside **Copy** in shared and in-app photo
explanations. It translates the explanation text, keeps both versions on
screen, and leaves the photo in place. All 72 simulator tests passed,
including Kannada-to-English translation through the text API. The signed
bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-32/VillageLens.app`.
The iPhone was offline during installation checks. Build 31 remains
available for rollback at the corresponding `Device-1.7-31` path.

The owner confirmed photo capture in an earlier build and reported that Explain
and Object differed from the browser in 1.3. The same saved photo, French audio,
and Ask remain in the device checks. The owner reported early replies and
unexpected direction changes in 1.5. Live Talk still needs a follow-up spoken overlap check and
a Kannada–English to Hindi test on the iPhone.
See the [client feature map](../../docs/CLIENT_FEATURE_MAP.md) for parity status
and first test and release targets.

The bundled model is the CC BY 4.0 WeSpeaker VoxCeleb ResNet34-LM embedding
checkpoint from WeSpeaker and pyannote. Fluid Inference converted it to Core
ML and applied 8-bit weight palettization. The included files are unchanged
from the pinned conversion. [Pinned model files](https://huggingface.co/FluidInference/speaker-diarization-coreml/tree/7eab74f3463c736418d0eb10296261ae581146c9/wespeaker_v2.mlmodelc) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

## Verify

Use the **VillageLens** scheme to run the tests in an iOS simulator. The first
physical-device check should use a non-sensitive sample with Kannada text.

- Use **Photos → Take Photo** to capture the sample and **Photos → Photo Library**
  to open another sample.
- From **Photos**, use **Choose File** to open a JPEG from **On My iPhone** and
  **Google Drive (in Files)** to open a HEIC from Drive. Confirm both open in
  the reader and take the normal analysis path.
- Share a synthetic English message from an app that exposes text sharing.
  Confirm **VillageLensAI** accepts it, translates to Kannada with the signed-in
  tester's session, and offers the translation in the system share sheet.
  Repeat using WhatsApp’s Share or Copy action. Try another target such as
  French on iOS 18 or later.
- Copy a selection of several synthetic text messages. Paste them into
  **Translate Text**, copy one more message, and tap **Paste** again.
  Check that each message appears in order above the translation.
- Share a photo by itself from Photos. Share synthetic text and a photo
  together from an app that offers both. Check that the translation appears,
  then choose **Skip photo** on one run and **Analyze photo** on another.
  Check that the explanation shows its uncertainty and can be shared.
- Share five or more photos. Verify VillageLensAI is offered in the share
  sheet and check that a photo late in the selection can be previewed and
  selected for analysis.
- Tap **Translate photo text** and **Explain** on the same photo. Save both
  results to Files, reopen them and compare the contents with the app.
- Explain a photo in Kannada from a WhatsApp share or the photo reader.
  Choose **Translate → English** beside **Copy** and check the photo, the
  original explanation, and the English result on the same screen.
- Tap a Kannada word and sentence, hear the reading, and reopen the capture from
  Gallery. Repeat after switching to English and after returning to the app.
- Confirm the first reading is available if the detailed readers fail.
- Open the same saved French photo in Safari and the app. In the app, test
  **Photo language → Auto** and **Français**, then tap **Explain**.
- Tap Ask, speak a question, then stop the recording and listen to the answer.
- Start Live Talk, speak one English turn followed by a Hindi turn, and check
  the caption direction and playback for both.
- Have the other person start replying during Hindi playback, pause briefly,
  then finish. Check that their opening words are kept and the phone does not
  queue its own playback. Repeat with an English reply and a mixed reply.
- Set the speaker to **Me**, speak a Kannada–English sentence, and check for
  Hindi in **Turn details**. Select **Other person** before a Hindi reply and
  check for English. Repeat in **Auto** with a longer natural pause.
- With **Me** selected and Hindi as the outgoing language, speak an English
  phrase. Tap **Other person** before the Hindi begins, then repeat while it
  is playing. Confirm the other person's turn begins after Hindi playback
  finishes and is routed to **Translate for me**.
- Select **Speak to them → Auto**, then have the other person speak a supported
  language. Check the displayed reply language and the destination for the
  next turn assigned to **Me**. Include an English reply with **Translate for
  me** also set to English.
- In **Auto** speaker mode, speak English and have the other person reply in
  Hindi. Check speaker labels and both texts in **Conversation**. Restart
  Live Talk, then reopen the app and confirm the newest turn stays at the top
  with the earlier turns below it.
- While a translation is waiting or playing, tap **Resync**. Check that
  playback stops, old captions remain visible, and the next phrase starts
  a new turn with the current speaker selection and output settings.
- Open **Set up my voice** in Live Talk or **Voice profile** in the tester menu.
  Record an English sample and a Kannada sample, if you speak both. Save, reopen
  the app, and check that the profile is still present. With **Auto** selected,
  have each person speak two consecutive turns. Check the role and target in
  **Turn details**. Repeat during echo-cancelled playback, then check that manual
  choices take priority and that removing the profile restores turn order.
- Check that stage four remains idle until requested and displays an uncertain
  result separately from validated consensus.

The application uses the deployed API without a separate service or new provider
credentials. Fresh readings require a network connection. The app stores its
session in the iOS Keychain, follows the existing tester POC access and photo
retention rules, and keeps provider credentials on the server. If there is a
client regression, reopen the existing VillageLens web reader at `/a/`.

### Build 1.7 (33)

Choose **Instant**, **Think**, or **Advanced** from **Analysis mode**, then tap
**Explain** on an open photo or **Analyze photo** in the share sheet. In an
enabled Live Camera pilot, choose the mode before starting the session. The
picker follows the same server-side model policy described in the
[API settings](../../api/README.md).

All 74 simulator tests passed on iOS 26.5. The signed app and share extension
were verified at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-33/VillageLens.app`.
On 2026-12-19, CoreDevice installed and confirmed version 1.7 build 33 on the
paired iPhone. Build 32 is available in the neighboring `Device-1.7-32`
directory for client rollback. Production still serves the prior API revision,
so Think and Advanced await rollout.

### Build 1.7 (34)

Home shows EN, Photos, Talk, Live, and Ask in the first row. Words, Lines,
Object, and Explain follow, with all three analysis modes directly below.
Long-press Words or Lines to choose the corresponding touch mode.
Text and photo paste, translation, and shared photo results stay on Home.

All 78 iOS 26.5 simulator tests passed, including mixed share handoff and
ordinary pasteboard text and photo import. The signed app and share extension
are at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-34/VillageLens.app`.
On 2026-12-19, CoreDevice installed and confirmed version 1.7 build 34 on the
paired iPhone. Build 33 is the device rollback bundle. The Home screen changes
use the existing server configuration.

### Build 1.7 (35)

Home groups the current analysis mode, photo language, and four progress
bars in a compact row. **Choose photo**, **Paste**, imported items, and
results share the content area. On return from the share sheet, Home loads
the app-specific clipboard payload once. The **Paste** action stays available
for manual import.

All 78 iOS 26.5 simulator tests passed. On 2026-12-19, CoreDevice installed
and confirmed version 1.7 build 35 on the paired iPhone. The signed bundle is
at `/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-35/VillageLens.app`.
The paired iPhone still needs a WhatsApp share test. Build 34 is the rollback
bundle. The Home and share changes use the existing server configuration.

### Build 1.7 (36)

On 2026-12-19, CoreDevice installed and confirmed build 36 on the paired
iPhone. The signed build sends Live Camera to the tagged test service through
the `VILLAGELENS_LIVE_CAMERA_ORIGIN` build setting. Photo analysis and Live
Talk continue to use `https://villagelensai.com`. All 79 iOS simulator tests
passed. The [rollout record](../../docs/PHOTO_ANALYSIS_LIVE_ROLLOUT_20261219.md)
includes the signed bundle location and rollback steps.

### Build 1.7 (37)

Select several images in **Photos → Photo Library**, or share several images
from WhatsApp and return to VillageLensAI. Enter one optional question and tap
**Analyze together** on Home. The selected mode analyzes the original views in
one request, up to the existing share count and upload size limits. Individual
photo reading and analysis remain available.

All 80 simulator tests passed on rerun after freeing disk space. On
2026-12-19, CoreDevice installed and verified build 37 on the paired iPhone.
The group endpoint is available on production. Build 36 is the native
rollback. See the [rollout record](../../docs/GROUP_PHOTO_ROLLOUT_20261219.md)
for the server rollback and test evidence.

### Build 1.7 (38)

In Live Camera, ask for an Amazon link to the identified book. The iPhone
shows the title, author when known, and a link to Amazon book search. **Open
Amazon** opens the search, and **Share link** opens the iOS share sheet.
The card stays available after stopping the session.

The app registers its book-link tool on the existing Live Camera evaluation
session. A synthetic WebRTC test used the exact client messages, confirmed
the completed tool call and continuation, and heard an instruction to tap
the link. All 83 simulator tests passed. The signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-38/VillageLens.app`.
CoreDevice installed and verified version 1.7 build 38 on the paired iPhone
on 2026-12-19. Build 37 is the rollback bundle.

### Build 1.7 (39)

- Live Camera displays its per-session countdown and explains stops caused
  by the time limit, switching apps, or an audio interruption.
- An Etsy or Amazon request opens the requested marketplace search when the
  user taps the card. A synthetic question on the existing Live Camera
  service verified the Etsy tool call and spoken tap instruction.
- **Nearby** in Live Camera requests location for the current area and
  nearby places. A result opens in Apple Maps.
- Photo groups show a labeled question field and a microphone on Home.
  Dictation fills editable text. **Ask follow-up** uses the same photo
  selection and a bounded excerpt from the previous answer.

All 84 iOS simulator tests passed. The signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-39/VillageLens.app`.
On 2026-12-19, CoreDevice installed and verified build 39 on the paired
iPhone. The app uses the existing production API and Live Camera test tag.
Build 38 is the rollback bundle. Nearby permission and microphone dictation
still need physical iPhone tests.

### Build 1.7 (40)

Live adds Guide and Interpreter. Guide produces contextual browser search
links. Interpreter translates in both directions within the same live
session. The signed app points to the existing Live Camera test tag.
Hosted web search is disabled by default. A build with
`VILLAGELENS_LIVE_WEB_SEARCH=YES` can request hosted search and display
its source citations. Enabling that setting requires owner approval for the
separately billed searches.

All 87 simulator tests passed. A synthetic WebRTC test translated an
English question into Spanish and a Spanish answer into English within
one session. A second synthetic test showed a contextual search link for
official Prado Museum tickets and confirmed the spoken instruction to
tap it. CoreDevice verified build 40 on the paired iPhone on 2026-12-19,
with hosted web search disabled. Physical conversation testing is pending.
The signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-40/VillageLens.app`.
Build 39 is the rollback bundle.

### Build 1.7 (41)

Guide now handles general questions and app handoffs. Its instructions cover
unclear menu ingredients, museum placards, departures, and checkout requests.
It can offer an Apple Maps place or transit link and open Uber when requested.
It builds the links on the phone, and they open after a tap. The active Live
session ends when iOS moves the reader to the background.
[Apple Maps URLs](https://developer.apple.com/documentation/mapkit/unified-map-urls)
and [Uber links](https://developer.uber.com/docs/riders/ride-requests/tutorials/deep-links/introduction)
document the handoffs.

Live uses the existing pilot tag. Hosted search remains disabled. To check
these flows on a physical phone, show a menu or museum placard, ask about a
departure from a named stop, and open a transit route or the Uber ride screen.
All 89 iOS simulator tests passed with signing enabled. Synthetic spoken
requests produced the expected transit handoff, Uber handoff, and artwork
search, with instructions to tap the links. CoreDevice verified build 41
on the paired iPhone on 2026-12-19. Its signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-41/VillageLens.app`.
Build 40 is the rollback bundle.

### Build 1.7 (42)

Live is now the camera guide. Use the separate Talk feature to translate a
conversation. The optional **Use my location** button does a one-time
location lookup before Start. iOS resolves the city and the app shows it
before use. Live receives the city name in its session instructions.
Coordinates, the street address, and continuous location updates are
excluded from the Live connection. Denying location still allows ordinary
scene questions and Google search links. The Live service and hosted search
setting follow build 41. The device uses [Core Location’s one-time request](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestlocation%28%29)
and [MapKit reverse geocoding](https://developer.apple.com/documentation/mapkit/mkreversegeocodingrequest).

All 90 signed simulator tests passed. A synthetic spoken “near me” request
produced a Google search containing the test city. The signed bundle is at
`/Volumes/MissionLens1TB/DeveloperData/VillageLensLiveCamera/Device-1.7-42/VillageLens.app`.
CoreDevice installed and verified version 1.7 build 42 on the paired iPhone.
Physical location permission and city lookup still need an iPhone check.
Build 41 is the rollback bundle.

### Build 1.7 (43)

Live starts media on session start while optional Google search and city
instructions finish loading. The existing test tag is in use with hosted
search disabled. All 91 simulator tests passed. A Mac WebRTC check connected
and received both setup acknowledgments. CoreDevice verified installation
on the paired iPhone. Physical Live startup still needs confirmation.
To roll back, reinstall the signed build 42 bundle listed above.
