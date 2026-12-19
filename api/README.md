# API

The initial Cloud Run API exposes:

- `GET|POST /access` for the server-side tester access-code gate;
- `GET /health` for pinned-model readiness (`/healthz` remains a local alias,
  but Cloud Run reserves paths ending in `z`);
- `GET /a/` for the tester camera client;
- `GET /c/` for the isolated Pi-camera client experiment;
- `GET /api/gallery` for I2, I1, and retained test captures;
- `GET /api/captures/<id>/image` for authenticated private capture retrieval;
- `POST /api/capture` for bounded JPEG, PNG, or WebP input and stage-one
  repository-local Tesseract `kan+eng` geometry and optional durable retention.
- `POST /api/read/1` for Google Vision document OCR geometry;
- `POST /api/read/2` for compact Luna whole-image understanding;
- `POST /api/read/3` for a structured Luna reading and Kannada or English
  page explanation;
- `POST /api/captures/<id>/process/4` for a manually requested Sol review of
  the retained image and its detailed reading.

The `/c` experiment adds versioned `/api/pi/v1/` routes for an expiring browser
session, device enrollment, bounded WebSocket control and preview, and a
hash-bound still upload. Its `/api/mentra/v2/` route persistently enrolls one
Mentra MiniApp controller, creates a one-still job only after an explicit
browser press, and accepts the resulting signed photo URL through an exact
HTTPS-host allowlist. The original `/api/mentra/v1/` multipart adapter remains
available for compatibility but is no longer used by the `/c` UI. Pi and
Mentra stills use the same capture helper as `/api/capture`; no reader or
gallery pipeline is copied.
See `docs/PI_CAMERA_C_SERVER_CHECKPOINT_20260923.md` for the contract, safety
limits, current validation, and rollback.

When `VILLAGELENS_CAPTURE_BUCKET` is set, source images and structured results
are stored privately under `captures/<id>/`; without it, capture still succeeds
but returns `retained: false`. When
`VILLAGELENS_ACCESS_CODE` and `VILLAGELENS_SESSION_SECRET` are supplied, all
tester and capture routes require a signed, HttpOnly, Secure cookie. Supplying
only one access secret fails readiness and fails closed. The OpenAI adapter
requires `OPENAI_API_KEY` only on the server. [Model defaults](model_defaults.toml)
assign GPT-6 Luna to Live Talk, text translation, both automatic photo reader
stages, and photo questions. GPT-6.2 Sol handles optional review. Override a
model or reasoning effort with the matching environment variable from that
file. Deploy the model and its reasoning setting together. The `/health`
response reports the effective model IDs.

The share extension uses `POST /api/read/3` without a capture ID for a
general photo explanation. A specific question uses
`POST /api/read/ask` with multipart `image` and `question` fields, the
existing tester session, and the output-language header. Both paths
process the uploaded image without adding it to the capture gallery.

### Photo analysis modes

| Mode | Default Responses model | Reasoning |
| --- | --- | --- |
| Instant | `gpt-6-luna` | `none` |
| Think | `gpt-6.2-sol` | `medium` |
| Advanced | `gpt-6.3-astra` | `high` |

Instant uses the existing reader. Think and Advanced run on request when
someone taps Explain or Analyze photo. A mode is a server allowlist key.
Set the model and effort in [model defaults](model_defaults.toml) or override
both with the matching Cloud Run environment variables.

- `POST /api/read/analysis/<mode>` accepts an unretained image.
- `POST /api/captures/<id>/analysis/<mode>` uses the authorized retained source.
- `POST /api/read/analysis/<mode>/ask` accepts multipart `image` and `question`.

Each explicit result reports its `analysis_mode`. Explicit analysis leaves
the gallery's automatic reader evidence and manual consensus review separate.
The single-photo action analyzes the selected image. The iPhone and browser reuse a successful
explicit explanation while that photo and output language are selected.

`POST /api/read/group/<mode>` accepts two to 100 repeated multipart `image`
parts and an optional `question`. The existing capture upload size limit
applies to the entire request. The server sends all images in order to one
model and returns a combined answer with `analysis_mode` and `photo_count`.
The images stay outside the capture gallery. [The group photo rollout](../docs/GROUP_PHOTO_ROLLOUT_20261219.md)
records the active revision, validation, and rollback.

For rollout, validate all three modes with the same saved photo, fresh capture,
and shared image. Check English, Kannada, section playback, and the fourth
quality stage on iPhone Safari. For rollback, return Cloud Run traffic to the
previous revision and use Instant in the iPhone app.

## Live Camera evaluation

The iPhone uses `GET /api/live-camera/config` to check pilot availability and
`POST /api/live-camera/session` to submit an authenticated WebRTC SDP offer.
The server returns the SDP answer. The iPhone sends audio and video directly
over the negotiated media connection. VillageLens does not put this media or
its captions in the capture gallery. The provider session is created with
`store: false` and delegates complex visual questions to a vision-capable
Responses model with tool calls disabled. Keep the API key on the server.

| Setting | Evaluation value |
| --- | --- |
| `VILLAGELENS_LIVE_CAMERA_ENABLED` | Unset by default. Set to `1` on an authorized evaluation service. |
| `VILLAGELENS_LIVE_CAMERA_MODEL` | `gpt-live-1.2` |
| `VILLAGELENS_LIVE_CAMERA_DELEGATE_MODEL` | `gpt-6-luna` |
| `OPENAI_API_KEY` | Existing server-side Secret Manager reference for an authorized OpenAI project. |

The official iPhone client stops media when the user leaves the screen, taps
Stop, or reaches the one-minute timer. The timer is enforced by the client.
Mode-aware clients send `?mode=instant|think|advanced` when starting a live
session. This sets the Responses delegate model and reasoning effort. The
legacy delegate environment setting applies to clients that omit the mode.
Keep the existing Cloud Run instance limits. For rollback, unset the enable
flag to reject new sessions and return the pilot to unavailable, or restore
the previous Cloud Run revision. The still-photo and Live Talk endpoints
have their own settings.

On 2026-12-19, production moved to `vlens-a-photo-c1cd614` with Live Camera
disabled. The one-minute Live Camera evaluation is enabled on a tagged
revision of the existing test service. The [rollout record](../docs/PHOTO_ANALYSIS_LIVE_ROLLOUT_20261219.md)
records the validation and rollback steps.
