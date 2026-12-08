# Animated interviewer

ITSAGO's video interview shows an animated interviewer, Lizzy, rendered on the phone. She replaces
the paid live avatar (Anam), whose code is still in the app but switched off.

**She is presentation only.** She never chooses questions, records, transcribes or scores, and she
never receives the candidate's camera or microphone. She reacts to two inputs:

1. the interviewer's own speech events (from the existing TTS); and
2. three cues from the interview screen: the candidate's turn started, it ended, and the sign-off.

Background: `docs/animated-interviewer-investigation.md`. Character packs:
`docs/interviewer-character-pack.md`.

## Architecture

```
AudioSpeechManager ──speech events──▶ InterviewerController ──pose──▶ InterviewerRenderer
 (Chirp 3 HD / device TTS)            │  state machine                 ├ VectorInterviewer (default)
                                      │  speech sync (visemes)         ├ SpriteInterviewer (packs)
InterviewScreen ──turn / sign-off──▶  │  behaviour (blinks, nods …)    └ FallbackInterviewerRenderer
                                      └  monitor (Crashlytics/Analytics)
AnimatedInterviewerView: the ticker, app lifecycle, reduce motion, semantics
```

| File (`lib/interviewer/`) | Role |
|---|---|
| `speech_events.dart` | `SpeechRequested`, `SpeechStarted`, `SpeechProgress`, `SpeechWordBoundary` and `SpeechEnded`, each tagged with an utterance id |
| `interviewer_state_machine.dart` | connecting → idle ⇄ speaking ⇄ listening → thinking → …, then goodbye. Invalid transitions are ignored and counted. |
| `speech_animation_synchronizer.dart` | Turns speech events into a target mouth shape (see Lip sync) |
| `viseme.dart` | The 12 visemes, mouth-shape channels, and the text-to-viseme timeline |
| `interviewer_behavior.dart` | Seeded body language: breathing, blinks, saccades, head motion, nods, expressions per style, wave |
| `interviewer_controller.dart` | Owns the above, plus state priority, failure handling and frame throttling |
| `animated_interviewer_view.dart` | Single ticker, pause in background, reduce motion, screen-reader label and announcements |
| `interviewer_factory.dart` | Flags → renderer chain → controller |
| `interviewer_flags.dart` | Remote Config flags with local defaults |
| `interviewer_monitor.dart` | Crashlytics non-fatals and Analytics events, with no personal data |
| `interviewer_characters.dart`, `character_picker_screen.dart` | Installed characters and the user's choice |
| `vector/` | Lizzy drawn in code (no image assets) |
| `sprite/` | Character pack manifest, loader and renderer |

Changes outside `lib/interviewer/` are additive:
- `audio_speech_manager.dart` emits speech events.
- `interview_manager.dart` runs the face-to-face flow when the animated interviewer is on.
- `interview_screen.dart` hosts her.
- `interview_call_widgets.dart` holds the captions box and call buttons.

Recording, transcription, scoring, permissions and questions are unchanged.

## Feature flags (Remote Config)

| Key | Default | Values |
|---|---|---|
| `animated_interviewer_enabled` | `true` | Shows the animated interviewer. Free and Premium users alike. |
| `animated_interviewer_renderer` | `vector` | `vector` is built-in Lizzy. `sprite` uses the chosen character pack, falling back to vector. |
| `avatar_interviewer_enabled` | `false` | The dormant Anam avatar, used only if the animated interviewer is off |

The defaults are set locally, so they apply on first launch, offline, or if Remote Config fails.
Invalid values fall back to the defaults.

## States and behaviour

| State | When | Looks like |
|---|---|---|
| connecting | waiting room, renderer loading | not shown (waiting room) |
| idle | between turns | relaxed, slow blinks, small glances |
| speaking | her audio is playing | lip sync, speech head-bob, more eye contact |
| listening | candidate answering | head tilt, occasional nods (fewer for "pressure"), steady gaze |
| thinking | answer ended, before she speaks | glance up and aside. Ends after 10 s at most, even without speech. |
| goodbye | sign-off | smile and a wave |
| error | renderer failed | the screen switches to voice-only |

Styles follow the interview's style setting:
- **friendly**: warm smile, more nods.
- **neutral**: polite.
- **pressure**: serious, slight brow furrow, fewer nods.

## Lip sync

Neither TTS path reports phonemes or visemes. What's available:

- **Cloud audio (Chirp 3 HD MP3 via `audioplayers`)**: real start and end, real duration and the
  playback position (about every 200 ms). A viseme timeline estimated from the text is stretched
  to the real duration and driven by the real position, extrapolating up to 0.6 s between updates.
- **Device TTS fallback (`flutter_tts`)**: real start and end, plus word-boundary events (Android
  API 26+, iOS). The timeline re-anchors on every word and adapts to the measured speaking rate.
- Mouth shapes *within* a word are estimated from spelling, not phonemes. Start, stop and pauses
  follow the real audio.
- Stale events (from an older utterance) are ignored. The mouth closes within about 100 ms of the
  end of speech, and never moves while listening, thinking or idle.
- If no timing events arrive at all for an utterance longer than 1 s, the mouth runs on the text
  estimate alone. This is reported once per interview as `lipsync_fallback`.

## Failure and fallback

```
sprite pack ──fails──▶ vector Lizzy ──fails──▶ voice-only interviewer (question cards)
```

- **Pack missing or invalid:** a non-fatal `pack_failed` is recorded, the decoded images are freed,
  and vector Lizzy is used.
- **Renderer can't start within 6 s:** a non-fatal `renderer_init` or `renderer_timeout` is
  recorded and the interview starts voice-only.
- **Drawing fails mid-interview** (`render`), or the ticker throws (`lifecycle`): resources are
  disposed, a snackbar says "Video interviewer unavailable - continuing with voice." and the
  interview continues with all progress kept.
- The user can also tap "Continue without video" in the waiting room.

## Accessibility

- **Reduce motion** (the system "remove animations" setting): no breathing, no head movement, no
  nods or wave, blinks every 5 to 8 s, and eye movement at 30%. Lip sync stays on, because it
  carries meaning.
- **Screen readers:**
  - The interviewer is one labelled image, e.g. "Interviewer Lizzy, listening to you".
  - Turn changes are announced: "Your turn to answer. Lizzy is listening." Her speaking is not
    announced, because her voice is already playing.
  - Captions are read as "Lizzy: <question>".
  - The captions control is announced as a toggle.
- **Tap targets:** call controls are 54 dp; the picker's back button and tiles are 48 dp or more.
- **Captions:** white on 90% black (WCAG AA or better over any video). They follow the system text
  size up to 2×, and have no overflow at 3× on a 360 dp phone (tested).

## Monitoring

No personal data is sent: no names, answers, transcripts, question text or audio.

| Crashlytics non-fatal (`interviewer: <reason>`) | Meaning |
|---|---|
| `renderer_init`, `renderer_timeout` | She couldn't start, so the interview went voice-only |
| `render` | Drawing failed mid-interview |
| `lifecycle` | Animation ticker error |
| `pack_failed` | Character pack rejected, so vector Lizzy was used |
| `lipsync_fallback` | Audio timing never arrived; the mouth ran on the text estimate (once per interview) |

| Analytics event | Parameters |
|---|---|
| `interviewer_shown` | `renderer` (vector or sprite), `character` (id of the bundled character) |
| `interviewer_fallback` | `from`, `to` (vector or voice), `reason` |
| `interviewer_character_selected` | `character` |
| `interview_completed` (existing) | adds `interviewer`: animated, anam or voice |

## Performance

- One ticker. It pauses when the app is in the background and stops when disposed.
- Repaints are capped at about 30 fps when nothing fast is moving, with the full frame rate while
  speaking, blinking or waving.
- Vector art: static parts are cached as pictures, and shaders and paths are reused, so there are
  no per-frame allocations.
- Sprite packs: images are decoded once at load and freed on dispose, with 4 MB per pack at most.
- The interviewer sits in a `RepaintBoundary`, so the interview screen never rebuilds per frame.
- **Frame rate, memory and battery on real devices are unverified and need device testing.**

## Testing

| Test (`test/interviewer/`) | Covers |
|---|---|
| `interviewer_state_machine_test` | transitions, terminal goodbye, error recovery |
| `speech_sync_test` | visemes, timeline scaling, stale events, word re-anchoring |
| `interviewer_flags_test` | defaults, precedence, invalid values, no Firebase |
| `interviewer_controller_test` | the full cycle, failures, dispose, throttling, behaviour determinism |
| `character_manifest_test` | manifest validation (23 bad-manifest cases), the doc example |
| `sprite_engine_test` | loader (missing, corrupt, wrong size, oversize), sprite render, fallback chain, picker |
| `interviewer_widget_test` | every state and its label, announcements, reduce motion, lifecycle, dispose, monitoring, captions toggle, tap targets, contrast, text scaling |
| `interviewer_golden_test` | 8 goldens (5 states and 3 styles), seed 42, fake clock |

```
flutter test test/interviewer
flutter test --update-goldens test/interviewer/interviewer_golden_test.dart   # after art changes
ITSAGO_WRITE_PREVIEWS=1 flutter test test/interviewer/interviewer_previews_test.dart  # docs PNGs
ITSAGO_WRITE_PACK=1 flutter test test/interviewer/placeholder_pack_generator_test.dart # test pack
```

Goldens were generated on Windows. Rendering may differ slightly on other operating systems, so
regenerate them on the machine that runs the check.

## Verification status

| Item | Status |
|---|---|
| Speech-driven lip sync, states, behaviour | Automated-test verified. Device verified on Android by the developer (Milestone 1). |
| Sprite engine, pack validation, fallback chain, picker | Automated-test verified (placeholder pack). Not yet device verified. |
| Reduce motion, announcements, captions, tap targets | Automated-test verified. Not yet verified with TalkBack or VoiceOver on a device. |
| Crashlytics and Analytics events | Implemented and unit-tested with a fake monitor. Not yet seen in the Firebase console. |
| iOS | Not yet verified |
| Frame rate, memory, battery | Not yet verified, needs device testing |
