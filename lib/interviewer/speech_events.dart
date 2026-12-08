/// Interviewer speech timing events, emitted by the voice layer
/// (AudioSpeechManager) and consumed by the animated interviewer.
///
/// Every event carries the [utteranceId] of the speech it belongs to, so a
/// late callback from an earlier utterance can never animate a newer one.
library;

/// Which voice produced the utterance. Decides how precise lip sync can be.
enum SpeechSource {
  /// Cloud TTS played as a complete audio file: real playback position and
  /// duration are known, word timings are not.
  cloudAudio,

  /// On-device system TTS: word-boundary events, no duration.
  deviceTts,
}

sealed class InterviewerSpeechEvent {
  const InterviewerSpeechEvent(this.utteranceId);
  final int utteranceId;
}

/// The app asked the voice to say [text]. Audio may take a moment to arrive
/// (cloud synthesis), so this is a "thinking", not a "speaking", cue.
final class SpeechRequested extends InterviewerSpeechEvent {
  const SpeechRequested(super.utteranceId, this.text);
  final String text;
}

/// Audio actually started playing.
final class SpeechStarted extends InterviewerSpeechEvent {
  const SpeechStarted(super.utteranceId, this.text, this.source, {this.duration});
  final String text;
  final SpeechSource source;

  /// Total audio length when known up front (cloud audio).
  final Duration? duration;
}

/// Real playback position of the current audio (cloud audio).
final class SpeechProgress extends InterviewerSpeechEvent {
  const SpeechProgress(super.utteranceId, this.position, {this.duration});
  final Duration position;
  final Duration? duration;
}

/// The voice is about to say the word at [start, end) in the utterance text
/// (device TTS).
final class SpeechWordBoundary extends InterviewerSpeechEvent {
  const SpeechWordBoundary(super.utteranceId, this.start, this.end);
  final int start;
  final int end;
}

/// Speech finished, was cut off, or failed.
final class SpeechEnded extends InterviewerSpeechEvent {
  const SpeechEnded(super.utteranceId, {this.interrupted = false, this.failed = false});
  final bool interrupted;
  final bool failed;
}
