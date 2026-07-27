# Yogurt

**An AI meeting companion for macOS that quietly listens, understands what matters, and remembers everything for you.**

> Meetings are temporary. Memory is permanent.

Yogurt doesn't join your calls as a bot. It runs locally on your Mac, capturing your microphone and system audio while you attend meetings normally through Zoom, Google Meet, Microsoft Teams, Slack Huddles, or any other conferencing platform. Speech is transcribed live, in the language spoken — Hebrew, English, or both mixed — and after each meeting an intelligence pass turns the transcript into durable memory: notes, decisions, action items with evidence, and a growing graph of the people, companies, and projects in your working life.

Think Granola × Raycast × Apple Notes: fast, calm, minimal, and almost invisible until you need it.

## Live transcription pipeline

```
Microphone ────────────────┐
                           ├── Capture → normalize (24 kHz mono pcm16)
System audio ──────────────┘        │  shared monotonic clock
                                    ├──► bounded ring buffer + encrypted local store
                                    ▼
                     OpenAI Realtime transcription (two sessions)
                         gpt-4o-transcribe over WebSocket
                                    ▼
                  partial deltas (provisional, UI only)
                  completed segments (durable source of truth)
                                    ▼
                     Local transcript store (SwiftData)
                                    ▼
              Rolling meeting state every ~45 s  ─┐
                                                  ├── Claude (structured outputs)
              Final notes & memory after meeting ─┘
```

Two channels, kept separate end to end, give one guaranteed identity:

* **Microphone channel = You.** Always.
* **System-audio channel = remote participants.** "Speaker 1" live; refined to Speaker 1…N by post-meeting diarization; renameable by you (applies meeting-wide).

Segments carry `start_ms`/`end_ms` from the same monotonic clock, so the two streams merge accurately for display and summarization.

### During the meeting

- Each channel is normalized to pcm16/24 kHz and streamed in ~100 ms frames over its own transcription-only Realtime session (`wss://…/v1/realtime?intent=transcription`), with server VAD turn detection and near/far-field noise reduction per channel.
- Incremental deltas render immediately but are provisional; only **completed** segments are persisted.
- Every ~45 s, only the *newly completed* segments plus the current structured state go to Claude, which returns the updated state: summary, topics, decisions, action items (owner, deadline, status, confidence, `source_segment_ids`), open questions, risks. The transcript itself is never rewritten by an LLM.

### After the meeting (End Meeting)

1. Stop capture, flush pending audio, wait for final transcript events.
2. If enabled, run **post-meeting diarization** on the retained system-audio recording (`gpt-4o-transcribe-diarize`, `diarized_json`, chunked for the upload limit) and replace the rough system-channel segments with speaker-labelled ones — timestamps preserved, microphone segments untouched.
3. Generate the final structured notes with Claude (evidence-linked action items and decisions), shown in an editable screen.
4. Apply the audio-retention preference (delete after processing / keep 7 days / never store).

### Failure handling

A network interruption delays transcription — it never loses the meeting:

- audio always lands in a bounded in-memory ring plus (optionally) an **AES-GCM-encrypted local store** (key in the Keychain, one per meeting);
- the Realtime connection reconnects with backoff and **replays** audio from the last completed segment;
- duplicate segments are dropped by item ID and overlap;
- the UI shows **Live / Reconnecting / Processing locally**;
- a meeting recorded fully offline is transcribed post-meeting from the retained audio as a fallback.

### Credentials

The app never embeds a permanent OpenAI or Azure key. It requests short-lived session credentials from the Yogurt backend:

```
POST {backend}/v1/transcription/realtime-credential   {"channel": "...", "model": "..."}  → {"token", "expires_at"}
POST {backend}/v1/transcription/rest-credential       {"purpose": "diarization"}          → {"token", "expires_at"}
```

The same contract fronts Azure OpenAI — the backend hides endpoint, deployment name, api-version, and Entra ID auth behind the token (verify the chosen Realtime/diarization deployments exist in your Azure region). A Keychain-stored development key can substitute for the backend during local development only; it is labeled as such in Settings.

### Hebrew (and mixed-language) support

Audio is transcribed **as spoken, never translated** — `"טוב, אז אני אשלח את ה-proposal ל-AWS עד יום חמישי."` is stored exactly like that. The notes language (match transcript / English / Hebrew) is a separate preference applied only at note-generation time.

## The app

- **Menu bar first.** Start or stop a session in one click; the main window stays out of the way.
- **Meeting detection.** When Zoom, Teams, Slack, Webex, or FaceTime opens, Yogurt quietly offers to listen. It never starts recording on its own, and a one-time prompt reminds you that participant consent is your responsibility.
- **Live view.** Merged two-channel transcript with provisional partials, plus a live panel of decisions, action items, open questions, and risks as they emerge.
- **Today.** Open commitments (with owners, deadlines, and low-confidence flags) and recent meetings.
- **Memory.** People (renamed speakers become real people), companies, projects — each with accumulated context and meeting history.
- **⌘K.** A command palette over everything Yogurt remembers.

## Building

Requirements: **macOS 14+, Xcode 15.4+, [XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`).

```sh
make open    # generates Yogurt.xcodeproj and opens it
# or
make build   # command-line build
```

Then in Xcode set your signing team on the Yogurt target and run.

### First run

1. **Settings → Transcription**: set the Yogurt backend URL (or a development key).
2. **Settings → Notes & memory**: paste your Anthropic API key.
3. Press **Listen** (⇧⌘R), acknowledge the consent reminder, grant **Microphone** permission, and grant **Screen Recording** when asked — that's how Yogurt hears the other side. Without it, sessions still work with your side only.

## Privacy model

| Data | Where it lives |
|---|---|
| Meeting audio | In-memory ring during the call; optionally an AES-GCM-encrypted local file (key in Keychain) for diarization/offline fallback, deleted per your retention setting. Streamed to the transcription API only while a session runs. |
| Transcripts, notes, memory graph | Local SwiftData store — separate objects from audio, so deleting audio never deletes notes. |
| Credentials | Short-lived transcription tokens from your backend; Anthropic key in the Keychain. |
| Visible capture | The live bar, menu bar icon, and status chip always show when Yogurt is listening. |

## Architecture notes

- `Services/AudioCaptureService.swift` — mic (AVAudioEngine) and system audio (SCStream `capturesAudio`, video leg minimized and discarded).
- `Services/AudioNormalizer.swift` — conversion to pcm16/24 kHz, ~100 ms frames, shared `MeetingClock` timestamps.
- `Services/AudioStore.swift` — replay ring + encrypted retained audio + WAV export.
- `Services/RealtimeTranscriber.swift` — one transcription-only Realtime WebSocket per channel: session config, VAD events, deltas/completed segments, reconnect + replay. Protocol strings centralized in one place.
- `Services/DiarizationService.swift` — post-meeting `gpt-4o-transcribe-diarize` upload (chunked), plus plain-transcription fallback for offline meetings.
- `Services/CredentialProvider.swift` — backend credential contract + dev fallback.
- `Services/RecordingCoordinator.swift` — session lifecycle: capture → streams → segments (dedup) → end-of-meeting pipeline.
- `Services/LiveIntelligenceService.swift` — rolling structured state every ~45 s (Claude, structured outputs, evidence-linked).
- `Services/IntelligenceService.swift` — final pass: notes, decisions, action items, memory entities.
- `Services/MemoryService.swift` — entity upserts by normalized name; cross-meeting memory graph.

## Known limitations

- Browser-based meetings (Meet in Chrome) aren't auto-detected — start those sessions manually from the menu bar.
- Live remote speech is one "Speaker 1" stream; per-speaker labels arrive with post-meeting diarization (or your manual rename).
- Realtime API wire shapes evolve; they're isolated in `RealtimeTranscriber.Wire` for easy updates.
