# OpenAI model migration, December 9, 2026

OpenAI lists December 11, 2026 as the shutdown date for GPT-5 mini and
recommends GPT-6.1 Terra as its replacement. VillageLensAI uses the
lower-cost GPT-6 Luna for short text translation. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)

[Server defaults](../api/model_defaults.toml) set GPT-6 Luna for translation,
both automatic photo-reading stages, and photo questions. GPT-6.2 Sol
handles the manually requested review previously assigned to GPT-5.6 Sol.
The matching environment variables override the defaults. Readers
retain their existing processing tiers. The `/health` endpoint reports the
effective models.

## Standard API prices

USD per million uncached input and output tokens for short requests.
Cloud Run and speech provider charges are separate. [OpenAI pricing](https://developers.openai.com/api/docs/pricing)

| Model | Input | Output |
| --- | ---: | ---: |
| GPT-5 mini | $0.25 | $2.00 |
| GPT-6 Luna | $0.10 | $0.50 |
| GPT-6.1 Terra | $1.00 | $5.00 |
| GPT-6.2 Sol | $2.00 | $10.00 |

## Rollout and rollback

Validate a tagged revision on `vlens-pi-c-test` in `us-central1` before
routing traffic on `vlens-a`. Apply all eight model and reasoning overrides
from the config file with the new image. The previous service template
explicitly pins the three GPT-5.6 reader models. Keep the existing secret
references, ingress, service account, request concurrency, minimum zero,
and maximum one instance.

Source commit `96610ab` and Cloud Build
`bd745f53-d934-4194-8036-5a3db0c45aa2` produced
`gcr.io/villagelensai/vlens-pi-c-test@sha256:8d74be6717a49f381bc125c791238ecfb1f5cdbfaaaf981bf96c033536378e8a`.
The initial staging revision `vlens-pi-c-test-00050-xuv` used Terra for
detailed photo reading. The OpenAI API initially returned HTTP 429
`insufficient_quota` for staging. A later staging translation succeeded.

Release source commit `d79555b` updates the default for detailed reading
to Luna. Staging revision `vlens-pi-c-test-00051-dir` used the same image
with all eight runtime overrides from that commit and received zero
percent of the default staging traffic. Formatting and syntax checks,
142 Python tests, and 16 browser tests passed.

On `vlens-pi-c-test-00051-dir`, tester sign-in, Kannada text and MP3,
and the quick and detailed Luna readers passed. The optional manual
stage returned a GPT-6.2 Sol result. The synthetic photo fixture was
removed from storage. With one synthesized recording per direction,
the Talk API returned English-to-Hindi translated audio in 1.29 seconds
and Hindi-to-English audio in 1.02 seconds after the turn ended.

Production revision `vlens-a-00100-lmd` uses the same image digest
and all eight staging overrides. The workload settings and secret
references matched the prior revision before switching 100% of traffic.
Public HTTPS checks passed for `/a/`, tester sign-in, model configuration,
Kannada translation and MP3, and both Talk directions. With one
synthesized recording per direction, Talk returned English-to-Hindi
translated audio in 1.99 seconds and Hindi-to-English translated audio
in 2.05 seconds after the turn ended. These timings cover the API from
turn finalization through receipt of audio. The two temporary staging
tags were removed. Default staging traffic still goes to
`vlens-pi-c-test-00030-meb`. The public iPhone Safari camera and Kannada
audio playback check is pending.

The previous production revision is `vlens-a-00099-tzd`. It remains an
immediate rollback option for routing. Its translation path requires
both API quota and an accepting GPT-5 mini endpoint. After shutdown,
retain the migration image for translation and adjust a reader stage
independently. GPT-6.1 Terra with reasoning effort `none` is the
translation fallback to validate if Luna quality is insufficient.

```sh
gcloud run services update-traffic vlens-a \
  --project=villagelensai --region=us-central1 \
  --to-revisions=vlens-a-00099-tzd=100
```

## Live Talk follow-up

Five recent device turns showed no voice-profile result. The old native
fallback alternated speaker roles after each turn. In one English
caption the speaker and destination both resolved to English. In a
different turn the recognition service returned Hindi text, so the
client displayed a Hindi caption. No conversation text was copied into
this record.

Direct English and mixed Kannada–English text comparisons with GPT-6
Luna, GPT-5 mini and GPT-6.2 Sol preserved the tested menu question,
prices and negation. The public synthetic Indian English test omitted
the word “tea” at transcription. A short Kannada sample was transcribed
phonetically in Devanagari. English and Kannada recognition hints
recovered that sample in an isolated provider check.

The locally tested `translate_to` path can continue with committed text
when recognition provides no language code and the listener's language
is explicit. If the unknown transcript uses the script of a non-Latin
destination, the API returns the transcript and asks for another turn.
All 144 Python tests and 16 browser tests passed, including the legacy
Talk route. This server change awaits Cloud Run rollout approval.

## Deferred translation destination for native Auto

The proposed API accepts `defer_target=1` for native Auto turns.
The authenticated Talk configuration advertises support. The
WebSocket sends its capability in the ready event, returns the
transcript, and allows 18 seconds for a valid destination. The server
translates once after the choice. Same-language turns return a caption.
The existing browser and fixed-target native routes use their usual
request fields. Model, credential references, and capacity settings
stay as in revision `vlens-a-00100-lmd`.

All 146 Python tests and 16 browser tests passed. With synthetic
audio and the existing providers, the local protocol returned English
audio after the Hindi language cue in 2.39 seconds from the finish
command and Hindi audio after an English turn hint in 2.27 seconds.
An ambiguous turn with no destination produced no audio. These
durations exclude phone capture, any time spent choosing a speaker,
and iPhone playback startup. Stage on the existing test service and
test both directions before routing production traffic. The rollback
point for this follow-up is `vlens-a-00100-lmd`. The server rollout
awaits owner approval.
