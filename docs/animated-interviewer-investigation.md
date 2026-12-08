# Animated interviewer: codebase investigation (Phase 1)

Branch: `feature/animated-interviewer`, created from `fix/ios-iap-review-1.0.8` (`162119b`).
The working tree was clean when the branch was created.

## 1. Speech architecture today (`lib/audio_speech_manager.dart`)

| Aspect | Finding |
|---|---|
| Primary voice | Google Cloud TTS **Chirp 3 HD** (`en-US-Chirp3-HD-Aoede`, female) via the `synthesizeSpeech` Cloud Function. It returns the **whole utterance as MP3** (base64). There is no streaming. |
| Playback | `audioplayers` 6.6.0. The MP3 is written to a temp file and played with `DeviceFileSource`. |
| Fallback voice | `flutter_tts` 3.8.5 (on-device system TTS), used when the cloud call fails. It is then disabled for the rest of the session. |
| Start | `speakQuestion(text)` (`InterviewManager._startQuestion`, and the Anam path). No start callback is exposed today. |
| Completion | `audioplayers.onPlayerComplete`, with a 30 s safety timeout. For the fallback, `flutter_tts` completion and error handlers. Both end in the `onTTSComplete` callback, which starts the candidate's turn. |
| Interruption | `stopAll()` stops the player, `flutter_tts` and STT. No completion callback fires when speech is stopped. |
| Timing data: cloud | **None.** Chirp 3 HD accepts plain text only (no SSML, so no `<mark>` timepoints). No phonemes, visemes or word timings. `audioplayers` does expose real **playback position** (`FramePositionUpdater`, polled every frame) and **duration**. There is **no amplitude or level API**. |
| Timing data: fallback | `flutter_tts` `setProgressHandler` gives **word-boundary** events: Android `UtteranceProgressListener.onRangeStart` (API 26+) and iOS `AVSpeechSynthesizer willSpeakRangeOfSpeechString`. There are no phoneme or viseme events on either platform. |

`speakFaceWarning` exists but nothing calls it.

## 2. Interview screen architecture

- `InterviewScreen` (UI) and `InterviewManager` (flow, timers, recording, scoring) communicate through a state map pushed by `_push`. Unknown keys pass straight through to the UI.
- Layouts: a waiting room (while the Anam avatar connects), a call screen (full-screen interviewer, self-view corner tile, question counter, captions toggle, LIVE badge, turn strip), and the classic question card plus camera screen for voice-only mode.
- In "face-to-face" mode (`_avatarLive`), the manager skips the question card and countdown, uses natural spoken lines (`_avatarLine`), signs off at the end (`_avatarSignOff`), and moves on 250 ms after an answer.
- Candidate audio: the `record` package (WAV) feeds cloud transcription and scoring, and `speech_to_text` handles the live transcript and turn detection. The camera does face detection and eye contact. **None of this is touched by this work.**

## 3. Anam integration (`lib/avatar_interviewer.dart`)

A WebView runs Anam's JS SDK. A session token comes from the `createAvatarSession` Cloud Function. `say(text)` makes the avatar speak (Anam produces the voice and video), and `speaking` drives the UI. It fails soft back to voice-only. It is gated by the Remote Config key `avatar_interviewer_enabled` (local default currently `true`), and it is billed per minute.

## 4. Available speech synchronisation

1. Native phoneme or viseme events: **not available** on either voice path.
2. Word-boundary events: **available for the on-device fallback voice only.**
3. Audio RMS: **not available** without either (a) changing the Cloud Function to return LINEAR16, a backend contract change, or (b) adding an MP3 decoder dependency. Both need approval, so neither is done.
4. Natural fallback: always available.

## 5. Recommended lip-sync implementation

A **text-derived viseme timeline, clocked by the real audio**:
- Convert the utterance text to a 12-category viseme sequence (grapheme rules), with punctuation pauses.
- Cloud voice: stretch the timeline to the real MP3 **duration** and drive it from the real **playback position** (polled every frame). The mouth starts and stops on actual player state changes.
- Device voice: re-anchor the timeline on every **word-boundary** event.
- Interpolate mouth shapes with a critically damped smoother. The mouth closes whenever there is no active utterance.

This is honest "approximate viseme" sync: correct start, stop and pauses, plus plausible mouth shapes. It is **not** phoneme-accurate.

## 6. Proposed architecture

```
AudioSpeechManager --(InterviewerSpeechEvent stream, utterance ids)--> InterviewManager.speechEvents
InterviewScreen --(candidate turn / sign-off cues)--> InterviewerController
InterviewerController
  |- InterviewerStateMachine      (deterministic states)
  |- SpeechAnimationSynchronizer  (speech events -> mouth pose)
  |- InterviewerBehavior          (blinks, gaze, head, breathing, nods, expressions; seeded)
  `- InterviewerPose              (one mutable pose per frame, renderer-independent)
InterviewerRenderer (contract) <- VectorInterviewer (CustomPainter), SpriteInterviewer (Milestone 2)
AnimatedInterviewerView: ticker, RepaintBoundary, lifecycle, failure -> voice-only fallback
InterviewerFlags: Remote Config with local defaults and safe parsing
```

## 7. Risks and limitations

- Lip sync is approximate (see section 5). Start latency depends on how fast `audioplayers` reports state changes on each platform, which is **unverified on devices**.
- Leading silence in the Chirp MP3 is unknown and estimated as a small constant.
- Device FPS, memory and battery cannot be measured here.
- If `avatar_interviewer_enabled` is `true` on the Firebase console, it would still enable Anam. The new flag takes precedence, so Anam only runs when the animated interviewer is disabled.

## 8. Files

New: `lib/interviewer/*`, `test/interviewer/*`, `docs/animated-interviewer*.md`, `docs/interviewer-previews/*`.
Modified (minimal, additive): `audio_speech_manager.dart` (speech events), `interview_manager.dart` (face-to-face flag and speech-event passthrough), `interview_screen.dart` (renderer integration), `remote_config_service.dart` (flags).
