# VillageLensAI client feature map

The web reader at `/a/` is the current reference for shared behavior. The iPhone
app uses the same reader API, captures, and evidence. When comparing the two, open
the same saved capture, use the same output language, and compare the result,
sequence of spoken audio, and user controls.

The first test and first release can happen on different clients. Use the web as
the starting point for shared reader features during the current iPhone pilot.
Use the native app first for features that depend on phone APIs. As physical
testing moves to the app, record each decision to lead with the app and then
carry the shared behavior to the web. The web can remain an access path for
people who have yet to install the app.

| Feature | Web at `/a/` | Native iPhone | Native Android | First test and release |
| --- | --- | --- | --- | --- |
| Tester setup and gallery | Enrollment links, saved captures, reviewer filters | Same tester gallery, Keychain enrollment, reviewer filter and arrows | Planned | Web currently leads. Check the same tester, capture label, and stored result in each client. |
| Still camera and photo import | Guided camera and system image picker | One Photos menu for Photo Library, Take Photo, Choose File, and Google Drive through Files. Local preview before upload. | Planned | Web leads capture and reading. Test camera focus and all photo sources on iPhone. |
| Three progress bars and manual fourth bar | Initial reading, automatic analysis, elapsed time, and manual review | Same bar sequence and colors. Automatic results arrive individually. | Planned | Web baseline. Compare the timer and the point when each bar changes. The fourth green state requires validated consensus. |
| Words, lines, translation, and speech | Tap or play continuously, then hear the source and the meaning | Tap text or use continuous Lines to hear the original followed by the top-bar language. Already-matching lines play once. | Planned | Web baseline. Compare Kannada and English, plus an imported French or Portuguese sample. |
| Explain image | Instant, Think, or Advanced. Introduction and sections spoken in order, with regions highlighted and text below the image. | Same modes and inline playback. Mode also applies to questions typed for a shared photo. | Planned | Compare all three modes on the same saved photo in English and Kannada. Physical retest pending. |
| Live Camera evaluation | Still-photo reader | Live uses the rear camera and mic for general requests. **Use my location** optionally supplies the city for local questions. Live shows contextual Google search links and can open Apple Maps for places or transit directions, or Uber when requested. It also has a Nearby map lookup and a session countdown. Conversations between two people use Talk. | Planned | iPhone first, outside the still-photo POC. Production pilot is disabled. Test the city with location enabled, cleared, and denied, plus a browser search and a transit handoff. |
| Object regions | Select an outlined area, read its visible text, and hear the description | Same object, main-text, and calendar regions. Physical retest pending. | Planned | Web baseline. Compare the same region, spoken text, description, and highlight. |
| Spoken image questions | Microphone, optional selected region, and follow-up history | Native mic with the same region, history, and question API. Physical check pending. | Planned | Web baseline. Test a question and a follow-up on each client. |
| Live Talk | Bounded turns, captions, and translations in both directions. Closes a turn after 0.7 seconds of silence. | Manual keeps the selected speaker. Auto takes one-turn hints and starts transcription before choosing the output on servers that support deferred target selection. Voice Check uses the on-device profile. Reset starts a fresh turn. Clear deletes the signed-in tester's on-device conversation history after confirmation. Talk options includes translation outputs, voice profile, replay, turn details, and Natural (2.2 seconds) or Quick (0.7 seconds) turn timing. History shows the translation above the recognized speech, newest first. | Planned | Web baseline for the existing flow. iPhone first for voice profiles, overlap, natural pauses, and mixed-language replies. Compare speaker assignment, captured opening words, destination language, and time to first caption. |
| Install and incoming shares | Home Screen setup and supported browser share entry points | One Home area accepts pasted and shared text and photos. Returning to VillageLensAI after sharing loads the selection. Text translates inline. Photos can be analyzed individually or together. The Home group control accepts typed or dictated follow-ups. | Planned | iPhone first. Verify text-only, photo-only, and mixed shares, plus a grouped analysis and a dictated follow-up. |
| Save, share, and translate reading results | Reader displays and speaks results | Share, copy, or save translations and inline explanations as UTF-8 text. Translate an explanation on the photo screen. Translate recognized photo text from its own action. | Planned | iPhone first. Check that translating an explanation keeps the image and original text visible, then compare the saved file and share payload. |
| Native device integrations | Existing hardware projects retain their own access and workflows | Native enhancements can be tested here first as they are approved | Planned | Use the owning platform as the first test target and record the browser fallback where available. |
| Subscription and AI allowance | Proposed | Proposed | Proposed | Shared account and usage rules first, followed by the purchase and entitlement flows on each platform. |

## Updating the map

For each addition, record the expected user behavior, the clients that support it,
where it will be tested first, where it will be released first, and the device
evidence. If a feature depends on a platform capability, record the supported
clients and the browser behavior that still makes sense. Link the relevant API
contract, test, or release record when it helps reproduce the check.

[Web reader](../web/a/index.html) · [iPhone project and device checks](../ios/VillageLens/README.md) · [Live Talk pilot](TALK_PILOT.md)
