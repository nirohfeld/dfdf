# Yogurt

**An AI meeting companion for macOS that quietly listens, understands what matters, and remembers everything for you.**

> Meetings are temporary. Memory is permanent.

Yogurt doesn't join your calls as a bot. It runs locally on your Mac, capturing your microphone and system audio while you attend meetings normally through Zoom, Google Meet, Microsoft Teams, Slack Huddles, or any other conferencing platform. Transcription happens on-device. After each meeting, one intelligence pass turns the transcript into durable memory: a summary, decisions, action items — and a growing graph of the people, companies, and projects in your working life, connected across every meeting you've ever had.

Think Granola × Raycast × Apple Notes: fast, calm, minimal, and almost invisible until you need it.

## How it works

```
┌─ during the meeting ────────────────────────────────────────────┐
│  Microphone ──► AVAudioEngine ──► Speech (on-device) ──► "You"  │
│  System audio ► ScreenCaptureKit ► Speech (on-device) ─► "Them" │
│                        │                                        │
│                        ▼                                        │
│              Live transcript (SwiftData, local)                 │
└─────────────────────────────────────────────────────────────────┘
┌─ after the meeting ─────────────────────────────────────────────┐
│  Transcript + memory context ──► Claude (structured outputs)    │
│        │                                                        │
│        ▼                                                        │
│  Title · TLDR · Notes · Decisions · Action items                │
│  People / Companies / Projects → merged into the memory graph   │
└─────────────────────────────────────────────────────────────────┘
```

- **No bots in your meetings.** Yogurt hears the other side of a call by tapping system audio with ScreenCaptureKit — nothing ever joins the meeting.
- **Speaker attribution by channel.** Microphone audio is "You"; system audio is "Them". The intelligence pass resolves names from context.
- **On-device transcription.** Apple's Speech framework, with on-device recognition preferred. Audio never leaves the Mac and is never written to disk.
- **One API call per meeting.** After a session ends, the transcript is sent to the Claude Messages API (`claude-opus-5` by default) with a strict JSON schema, so extraction is reliable and reviewable. That is the only time anything leaves your Mac, using your own API key.
- **Compounding memory.** Each meeting's people, companies, projects, decisions, and commitments are merged into a local SwiftData graph. Known context is fed back into the next meeting's intelligence pass so names resolve consistently over time.

## The app

- **Menu bar first.** Yogurt lives in the menu bar. Start or stop a session in one click; the main window stays out of the way until you want it.
- **Meeting detection.** When Zoom, Teams, Slack, Webex, or FaceTime opens, Yogurt quietly offers to listen. It never starts recording on its own.
- **Today.** Your open commitments and recent meetings, front and center.
- **Meetings.** Every session with live transcript while recording, then notes, decisions, action items, and the full transcript after.
- **Memory.** Browse people (what they own, what Yogurt knows about them, every meeting you've shared), companies, and projects.
- **⌘K.** A command palette that searches everything Yogurt remembers.

## Building

Requirements: **macOS 14+, Xcode 15.4+, [XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`).

```sh
make open    # generates Yogurt.xcodeproj and opens it
# or
make build   # command-line build
```

Then in Xcode set your signing team on the Yogurt target and run.

### First run

1. **Settings → Intelligence**: paste your Anthropic API key (stored in the Keychain).
2. Press **Listen** (⇧⌘R). macOS will ask for **Microphone** and **Speech Recognition** permission.
3. Grant **Screen Recording** permission when prompted — that's how Yogurt hears the other side of your calls. Without it, sessions still work with your side only.

## Privacy model

| Data | Where it lives |
|---|---|
| Audio | Never stored. Processed in memory, transcribed on-device, discarded. |
| Transcripts, summaries, memory graph | Local SwiftData store in the app container. |
| API key | macOS Keychain. |
| What leaves the Mac | The transcript of a finished meeting, sent once to the Anthropic API with your key for summarization. Nothing else, ever. |

## Architecture notes

- `Services/AudioCaptureService.swift` — mic (AVAudioEngine) and system audio (SCStream with `capturesAudio`, video leg minimized and discarded).
- `Services/TranscriptionService.swift` — one `TranscriptionEngine` per audio source; rotates SFSpeechRecognizer requests to sidestep the streaming duration cap.
- `Services/RecordingCoordinator.swift` — session lifecycle: capture → live transcript → post-meeting intelligence.
- `Services/ClaudeService.swift` — dependency-free Messages API client with structured outputs (`output_config.format` + JSON schema) and refusal handling.
- `Services/IntelligenceService.swift` — the single extraction pass: prompt, schema, transcript rendering.
- `Services/MemoryService.swift` — entity upserts by normalized name; merges each meeting into the long-term graph and produces the context snippet for future prompts.
- `Models/Models.swift` — SwiftData schema: Meeting, TranscriptSegment, Person, Company, Project, ActionItem, Decision.

## Known limitations

- Browser-based meetings (Meet in Chrome) aren't auto-detected — start those sessions manually from the menu bar.
- Remote participants share one "Them" stream; individual speaker diarization is inferred by the intelligence pass from context, not audio.
- Slack detection means "Slack is running", not "a huddle is active" — the nudge is deliberately gentle.
