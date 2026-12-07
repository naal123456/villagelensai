# Two-way Talk pilot

Talk is a separate English-mode control for conversation without a photo.
Choose Spanish from Spain, European Portuguese, Moroccan Arabic (Darija),
or French. Tap the button for the person speaking, then tap again to
translate. The turn also ends after 15 seconds. The app shows what it heard
while the person speaks. It then shows and plays the translation. Replay
uses the audio already received from the server.

Each turn opens one authenticated, same-origin WebSocket through VillageLens.
The server relays bounded audio to ElevenLabs Scribe v3 Live, sends the
committed transcript to the existing OpenAI text translator, and sends the
translated text to ElevenLabs speech synthesis. The app closes the microphone
and WebSocket when the turn ends, the dialog closes, or the page is hidden.
Photo questions continue through the existing image and microphone path.

## Pilot configuration

Talk is disabled by default. The pilot uses the existing VillageLens access
gate and requires a signed A3 or A6 enrollment link. To enable Talk on an
already installed phone, open its assigned passwordless link again, then
open the reader in English mode. A regular reader access cookie remains
valid for photos. Set the following on the server.

| Setting | Value |
| --- | --- |
| \`VILLAGELENS_TALK_ENABLED\` | \`1\` |
| \`ELEVENLABS_API_KEY\` | Reference an approved Google Secret Manager secret |
| \`OPENAI_API_KEY\` | Reuse the existing server-side Secret Manager reference |
| \`NN_VOICE\` | A3 outgoing voice, “NN (Cloned)”. Use a Secret Manager reference. |
| \`AKUL_VOICE\` | A6 outgoing voice, “Akul (Cloned Nov 2025)”. Use a Secret Manager reference. |

Incoming speech translated into English uses a neutral provider voice. Talk
selects the outgoing voice from the signed enrollment cookie. Voice IDs and
the API key stay on the server. For local runs, pass the same settings in the
process environment from private configuration outside the checkout.

VillageLens keeps captions and replay audio in page memory and clears them
when Talk closes. Conversation turns do not enter the capture gallery. Check
the provider account's data-handling settings before live use. Darija uses
the provider's Arabic language code, with a Darija instruction for translation.
Verify recognition and pronunciation with a native speaker.

Keep the existing Cloud Run instance limits. The server admits one Talk turn
at a time per instance. Record the source and image digest, revisions, and
physical iPhone Safari results for both directions before expanding the pilot.
For rollback, route traffic back to the current photo-reader revision or
remove the Talk enable flag.

## Local checks

\`\`\`sh
.venv/bin/python -m unittest discover -s tests
node --test tests/test_photo_reader.js tests/test_talk.js
\`\`\`

The tests simulate the two speech-provider calls, the text translator, and
the phone microphone. Live credentials, network performance, and audible
iPhone playback are separate pilot checks.
