import 'app_log.dart';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'dart:async';
import 'dart:convert';
import 'audio_speech_manager.dart';
import 'camera_face_manager.dart';
import 'cloud_function_service.dart';
import 'answer_recorder.dart';
import 'analytics_service.dart';
import 'answer_scoring.dart';
import 'avatar_interviewer.dart';
import 'interviewer/speech_events.dart';
import 'turn_detector.dart';

class InterviewManager {

  final List<CameraDescription>              cameras;
  final List<String>                         questions;
  final String                               company;
  final String                               interviewStyle; // friendly|neutral|pressure
  final Function(Map<String, dynamic>)       onStateUpdate;
  final Function(List<Map<String, dynamic>>) onNavigateToCompletion;
  final Function(String)?                    onEarlyStopAttempt;

  /// Live video interviewer. When it's connected she asks the questions
  /// face to face; otherwise (or if she drops) the voice-only
  /// interviewer takes over.
  final AvatarInterviewer?                   avatar;
  bool get _avatarLive => avatar?.isLive ?? false;

  /// The on-device animated interviewer is on screen: same face-to-face
  /// flow as the live avatar (no question cards, natural spoken lines),
  /// but her voice is the normal TTS. Set by the screen; cleared if the
  /// animated interviewer fails, so the voice-only flow takes over.
  bool animatedInterviewer = false;

  /// Name the animated interviewer introduces herself with.
  String interviewerName = 'Lizzy';

  bool get _faceToFace => _avatarLive || animatedInterviewer;
  bool _signingOff = false;

  /// Timing of everything the interviewer says (drives the animated
  /// interviewer's lip sync). Presentation only.
  Stream<InterviewerSpeechEvent> get speechEvents => _audio.speechEvents;

  bool _disposed = false;
  bool _navigated = false; // results screen already opened
  late final AudioSpeechManager _audio;
  late final CameraFaceManager  _camera;
  final AnswerRecorder _answerRec = AnswerRecorder();

  // Core state
  int    _qIdx          = 0;
  bool   _isRecording   = false;
  bool   _isAnalyzing   = false;
  String _transcript    = '';
  String _speechStatus  = 'notListening';
  bool   _showQuestion  = true;
  bool   _showCamera    = false;
  int    _countdown     = questionCountdownSeconds;
  bool   _countdownPaused = false;
  bool   _cameraReady   = false;
  bool   _timerPaused   = false;
  int    _recDuration   = 0;
  bool   _ttsCompleted  = false;
  bool   _canRecord     = false;
  bool   _showPreCountdown  = false;
  int    _preCountdown      = 3;
  bool   _preCountdownDone  = false;
  bool   _showFinalCountdown = false;
  int    _finalCountdown     = 3;
  bool   _showSpeakPrompt   = false;
  String _coachingTip       = '';
  int    _silenceSeconds    = 0;

  // Auto-finish: seconds of quiet since the mic last heard speech, and the
  // "moving on in N" countdown shown once they seem to have finished.
  int    _autoFinishIn      = 0;

  // Camera + mic + voice set up while the first question card is showing,
  // so there's no pause when the card closes.
  Future<void>? _warmup;

  // Analysis state
  double _confidence    = 70.0;
  String _emotion       = 'Neutral';
  List<String> _fillers = [];
  double _sentiment     = 0.0;
  String _sentimentText = 'Neutral';
  final double _cardOpacity   = 0.1;
  bool   _isSpeaking    = false;
  int    _qStartMs      = 0;
  int    _firstSpeechMs = 0;
  String _lastSnapshot  = '';

  // Feature 2 - mid-answer coaching
  String _midCoachingMsg   = '';
  bool   _coachMsgShown    = false;
  String _currentAdaptedQ   = '';

  // Feature 3 - adaptive difficulty
  late List<String> _adaptedQuestions;

  // Feature 4 - post-question review
  bool   _showReview   = false;
  Map<String, dynamic> _reviewData = {};

  final List<Map<String, dynamic>> _results = [];
  // Tracks in-flight _runBackgroundReview() calls. Individual questions
  // never wait on these - only the exit and natural-completion paths do,
  // briefly and with a timeout, so the completion screen never shows a
  // "Processing..." placeholder for the last answered question.
  final List<Future<void>> _pendingReviews = [];

  /// Bumped every time a background review writes a result, so the
  /// results screen can fill in each score as it arrives.
  final ValueNotifier<int> resultsVersion = ValueNotifier(0);

  /// Completes once every answer has been transcribed and scored (or
  /// given up on). The results screen opens straight away and waits on
  /// this before showing the overall grade and AI feedback.
  Future<void> reviewsDone = Future.value();

  /// Longest an answer can run before it stops automatically. People can
  /// always tap COMPLETE ANSWER earlier.
  static const int maxAnswerSeconds = 120;

  /// How long the question card shows before the interviewer asks it.
  static const int questionCountdownSeconds = 3;

  // Turn-taking: when have they finished answering? (see TurnDetector)
  final TurnDetector _turn = TurnDetector();
  double _wrapUp        = 0.0; // 0..1 progress of "wrapping up"
  Timer? _turnTimer;


  Timer? _masterTimer;
  Timer? _preTimer;
  Timer? _analysisTimer;
  Timer? _fillerTimer;
  Timer? _countdownTimer;

  InterviewManager({
    required this.cameras,
    required this.questions,
    required this.company,
    required this.onStateUpdate,
    required this.onNavigateToCompletion,
    this.interviewStyle = 'friendly',
    this.onEarlyStopAttempt,
    this.avatar,
  }) {
    _adaptedQuestions = List.from(questions);
    _audio = AudioSpeechManager(
      onTTSComplete:       _onTTSComplete,
      onSpeechResult:      _onSpeechResult,
      onSpeechError:       (_) {},
      onSpeechStatusChange:(s) => _push({'speechStatus': s}),
    );
    _camera = CameraFaceManager(
      cameras:               cameras,
      lowPower:              avatar != null,
      onCameraInitialized:   () => _push({'cameraInitialized': true}),
      onFaceDetectionChange: (f) => _push({'faceDetected': f}),
      onFaceWarning:         (w) => _push({'showingFaceWarning': w}),
      onCameraError:         (msg) {
        appLog('Interview: camera unavailable ($msg) - continuing audio-only');
        _push({'cameraInitialized': false, 'cameraUnavailable': true});
      },
    );
  }

  // - Public API -

  void startQuestionFlow() {
    _timerPaused = false;
    _resetCountdowns();
    if (_faceToFace) {
      // Face-to-face: no question card or countdown - she just asks.
      _push({
        'showingQuestion':        false,
        'showingCamera':          true,
        'showingFaceWarning':     false,
        'showQuestionReview':     false,
        'currentAdaptedQuestion': _currentAdaptedQ,
      });
      _transitionToCamera();
      return;
    }
    _push({
      'showingQuestion':      true,
      'showingCamera':        false,
      'countdown':            questionCountdownSeconds,
      'countdownPaused':      false,
      'analysisCardsOpacity': 0.05,
      'showingFaceWarning':   false,
      'faceDetected':         false,
      'showQuestionReview':   false,
      'currentAdaptedQuestion': _currentAdaptedQ,
    });
    _startQuestionCountdown();
    // Start camera/mic/voice now (only does real work the first time) so
    // they're ready by the time the countdown ends.
    unawaited(_warmUp());
  }

  /// Starts the camera, mic and voice early (e.g. while the avatar
  /// connects). Safe to call more than once.
  Future<void> warmUp() => _warmUp();

  Future<void> _warmUp() => _warmup ??= () async {
    try {
      await _camera.initializeCamera();
      await _audio.initializeServices();
    } catch (e) {
      appLog('Interview: warm-up failed ($e) - continuing');
    }
  }();

  void pauseCountdown() {
    _countdownPaused = !_countdownPaused;
    _push({'countdownPaused': _countdownPaused});
  }

  void startNow() {
    _countdownTimer?.cancel();
    _transitionToCamera();
  }

  void stopRecording() {
    if (!_isRecording) return;
    if (_recDuration < 3) {
      onEarlyStopAttempt?.call(
        'Keep going - try to answer for at least a few seconds.');
      return;
    }
    _doStopRecording();
  }

  Future<void> fillRemainingWithZero() async {
    // If the person exits while actively mid-answer, capture and score
    // whatever they've said so far instead of throwing it away - stops
    // the recording and reserves/kicks off its review exactly like a
    // normal answer, just without advancing to a next question (there
    // isn't one to go to on exit).
    if (_isRecording) {
      _stopAndReserveResult();
      _push({
        'isRecording':          false,
        'speechStatus':         'notListening',
        'showingFaceWarning':   false,
        'showingFinalCountdown':false,
      });
    }

    // Answers still being transcribed/scored keep going in the
    // background; the results screen opens now and fills them in.
    reviewsDone = _finishReviews();

    // Fill all unanswered questions with zero scores
    for (int i = _results.length; i < questions.length; i++) {
      _results.add({
        'questionNumber':    i + 1,
        'question':          questions[i],
        'transcript':        '[NO RESPONSE - EXITED]',
        'emotion':           'Neutral',
        'confidence':        0.0,
        'fillerWords':       <String>[],
        'sentimentScore':    0.0,
        'sentiment':         'Neutral',
        'recordingDuration': 0,
        'wordCount':         0,
        'wordsPerSecond':    0.0,
        'fillerRatio':       0.0,
        'faceDetectionWarnings': 0,
        'eyeContactScore':       0.0,
        'eyeContactFrames':      0,
        'totalDetectionFrames':  0,
      });
    }
    _answerRec.cancel();
    _audio.stopAll();
    _camera.stopAll();
    _cancelAll();
    unawaited(avatar?.end());
    if (_navigated) return;
    _navigated = true;
    onNavigateToCompletion(_results);
  }

  void skipQuestion() {
    _answerRec.cancel();
    _transcript = '[SKIPPED - NO RESPONSE]';
    _confidence = 3.0; // Hard cap skip at 3%
    _saveResult();
  }

  void pauseInterviewTimer(bool pause) => _timerPaused = pause;

  void forceExitInterview() {
    unawaited(avatar?.end());
    _answerRec.cancel();
    _isRecording = false;
    _cancelAll();
    _audio.stopAll();
    _camera.stopFaceDetection();
    _camera.stopAll();
    _resetCountdowns();
    _push({
      'isRecording':        false,
      'isAnalyzing':        false,
      'speechStatus':       'notListening',
      'showingFaceWarning': false,
    });
  }

  Widget getCameraPreview() => _camera.getCameraPreview();
  double get cameraAspectRatio => _camera.previewAspectRatio;

  void dispose() {
    _disposed = true;
    _cancelAll();
    _answerRec.cancel();
    // Answers may still be uploading for transcription after the
    // interview screen closes - only release the recorder once they're done.
    Future.wait(List.of(_pendingReviews))
        .catchError((_) => <void>[])
        .whenComplete(_answerRec.dispose);
    _audio.dispose();
    _camera.dispose();
  }

  // - Question countdown -

  void _startQuestionCountdown() {
    _countdown = questionCountdownSeconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_timerPaused || _countdownPaused) return;
      _countdown--;
      _push({'countdown': _countdown});
      if (_countdown <= 0) { t.cancel(); _transitionToCamera(); }
    });
  }

  Future<void> _transitionToCamera() async {
    _push({'showingQuestion': false, 'showingCamera': true,
           'analysisCardsOpacity': 0.05});
    await _warmUp(); // usually already finished during the countdown
    if (_disposed) return;
    _camera.startFaceDetection();
    if (!_faceToFace) await Future.delayed(const Duration(milliseconds: 300));
    if (_disposed) return;
    _startQuestion();
  }

  Future<void> _startQuestion() async {
    _resetCountdowns();
    _coachMsgShown = false;
    _push({'isRecording': false, 'currentTranscript': '',
           'analysisCardsOpacity': 0.05, 'isSpeaking': false,
           'midCoachingMsg': '', 'lizzysReaction': ''});
    _currentAdaptedQ = _adaptedQuestions[_qIdx];
    _push({'currentAdaptedQuestion': _currentAdaptedQ});
    final q = _adaptedQuestions[_qIdx];

    // Feature 5 - style-specific intro
    String text;
    if (_qIdx == 0) {
      text = interviewStyle == 'pressure'
        ? 'Good morning. I am your interviewer today. '
          'I will be evaluating your responses critically. '
          'First question: $q'
        : interviewStyle == 'neutral'
        ? 'Hello. I am here to conduct your interview. '
          'First question: $q'
        : 'Hi, my name is Lizzy. I am here to interview you. '
          'Here is your first question: $q';
    } else {
      text = q;
    }

    if (_avatarLive) {
      final qAtStart = _qIdx;
      final spoken = await avatar!.say(_avatarLine(q));
      if (_disposed || _qIdx != qAtStart) return;
      if (spoken) {
        _onTTSComplete();
        return;
      }
      // She dropped out - carry on with the voice-only interviewer.
      appLog('Interview: avatar unavailable - switching to voice interviewer');
      _push({'avatarLive': false});
    }
    if (animatedInterviewer) {
      await _audio.speakQuestion(_avatarLine(q));
      return;
    }
    await _audio.speakQuestion(text);
  }

  /// What the avatar says for question [q]: a proper introduction first,
  /// then a short, natural hand-off between answers, the way a real
  /// interviewer moves on.
  String _avatarLine(String q) {
    final name = avatar?.name ?? interviewerName;
    final co = company.trim();
    if (_qIdx == 0) {
      switch (interviewStyle) {
        case 'pressure':
          return 'Good day. I\'m $name, and I\'ll be conducting your interview'
              '${co.isNotEmpty ? ' for $co' : ''}. I\'ll be looking for clear, '
              'specific answers, so take a moment if you need it. '
              'Let\'s begin. $q';
        case 'neutral':
          return 'Hello, I\'m $name. Thank you for joining'
              '${co.isNotEmpty ? ' us at $co' : ''}. I\'ll ask you '
              '${questions.length} questions. First question. $q';
        default:
          return 'Hi there, I\'m $name. Thanks for making the time today'
              '${co.isNotEmpty ? ', and welcome to your interview with $co' : ''}. '
              'Just relax and answer like you would in a real interview. '
              'Let\'s start. $q';
      }
    }
    final isLast = _qIdx == questions.length - 1;
    final pool = switch (interviewStyle) {
      'pressure' => ['Okay.', 'Noted. Moving on.', 'Right.', 'Fine. Next question.'],
      'neutral'  => ['Thank you.', 'Thank you. Next question.', 'Okay, noted.'],
      _          => ['Thank you, that\'s helpful.', 'Great, thanks for sharing that.',
                     'Okay, I like that.', 'Thanks. Let\'s keep going.',
                     'Alright, thank you.'],
    };
    final ack = pool[_qIdx % pool.length];
    final lead = isLast
        ? (interviewStyle == 'pressure' ? 'Final question.' : 'And my last question for you.')
        : '';
    return [ack, lead, q].where((s) => s.isNotEmpty).join(' ');
  }

  /// The avatar closes the interview before the results open.
  Future<void> _avatarSignOff() async {
    if (!_faceToFace) return;
    _push({'interviewerSigningOff': true});
    _signingOff = true; // her goodbye must not start another answer
    final line = interviewStyle == 'pressure'
        ? 'That\'s the end of the interview. Your results are ready.'
        : 'That\'s all from me. Thank you so much for your time today - '
          'let\'s have a look at how you did.';
    if (_avatarLive) {
      await avatar!.say(line).timeout(const Duration(seconds: 12),
          onTimeout: () => true);
      return;
    }
    // Animated interviewer: normal voice; wait for her to finish (bounded).
    final done = _audio.speechEvents
        .firstWhere((e) => e is SpeechEnded)
        .timeout(const Duration(seconds: 12), onTimeout: () => const SpeechEnded(-1));
    await _audio.speakQuestion(line);
    await done.catchError((_) => const SpeechEnded(-1));
  }

  // - Pre-recording countdown -

  void _onTTSComplete() {
    if (_signingOff) return;
    if (_camera.faceWarningTtsPlaying) return;
    // If recording is active, do nothing: the WAV recorder keeps
    // running through the TTS, and we must not start the on-device
    // recognizer - it would steal the mic from the WAV recorder.
    if (_isRecording) return;
    // The interviewer finishing the question is the cue - start listening
    // straight away instead of running a separate "get ready" countdown.
    // Only once per question (face-warning speech can also end TTS).
    if (_preCountdownDone || _showFinalCountdown) return;
    _preCountdownDone = true;
    _push({'ttsCompleted': true, 'recordingCanStart': true,
           'showingPreRecordingCountdown': false, 'coachingTip': ''});
    final q = _qIdx;
    // Brief beat so the speaker fully hands the audio over to the mic.
    _preTimer = Timer(const Duration(milliseconds: 400), () {
      if (_disposed || _isRecording || _qIdx != q) return;
      _startRecording();
    });
  }

  // - Recording -

  void _startRecording() {
    appLog('ðŸŽ¤ _startRecording - recording begins, starting mic now');
    _recDuration     = 0;
    _silenceSeconds  = 0;
    _lastSnapshot    = '';
    _isSpeaking      = false;
    _qStartMs        = DateTime.now().millisecondsSinceEpoch;
    _firstSpeechMs   = 0;
    _showSpeakPrompt = true;
    _midCoachingMsg  = '';
    _coachMsgShown   = false;
    _autoFinishIn    = 0;
    _push({
      'autoFinishIn':              0,
      'isRecording':               true,
      'isAnalyzing':               true,
      'currentTranscript':         '',
      'speechStatus':              'listening',
      'recordingDuration':         0,
      'analysisCardsOpacity':      0.1,
      'isSpeaking':                false,
      'showingPreRecordingCountdown': false,
      'preRecordingCountdown':     0,
      'showingSpeakPrompt':        true,
      'coachingTip':               '',
      'midCoachingMsg':            '',
    });
    // NOTE: we deliberately do NOT start the on-device recognizer here.
    // Two simultaneous mic clients on Android means one of them receives
    // silence - and on this device the privileged Google recognizer
    // grabs the mic (then returns nothing), leaving the WAV recorder
    // with silent audio. The WAV recorder must own the microphone.
    // Cloud transcription path: record the answer as WAV and
    // transcribe it server-side. On devices whose built-in recognizer
    // returns nothing (e.g. this Huawei's doneNoResult), this is the
    // ONLY source of the transcript. Amplitude drives the live
    // "speaking" visuals so the UI still reacts to the user's voice.
    _turn.reset(DateTime.now().millisecondsSinceEpoch);
    _answerRec.start(onAmplitude: _onMicLevel);
    _startAnalysisLoop();
    _startTurnDetection();

    _masterTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!_isRecording) { t.cancel(); return; }
      if (_timerPaused)  return;
      _recDuration++;
      _push({'recordingDuration': _recDuration});

      // Speak prompt hide
      if (_recDuration == 4 && _showSpeakPrompt) {
        _showSpeakPrompt = false;
        _push({'showingSpeakPrompt': false});
      }

      // Silence detection
      if (!_isSpeaking) {
        _silenceSeconds++;
        if (_silenceSeconds == 5) {
          _push({'analysisCardsOpacity': 0.85, 'showingSpeakPrompt': true});
        } else if (_silenceSeconds == 8) {
          _push({'analysisCardsOpacity': 0.15});
        }
      } else {
        _silenceSeconds = 0;
        if (_showSpeakPrompt) {
          _showSpeakPrompt = false;
          _push({'showingSpeakPrompt': false});
        }
      }

      // Feature 2 - mid-answer coaching visual
      // Only nudges on real silence (measured from the mic level) - no
      // guessing at confidence while the person is still talking.
      if (_isRecording && !_coachMsgShown) {
        if (_silenceSeconds >= 8 && _isSpeaking == false) {
          _coachMsgShown  = true;
          _midCoachingMsg = interviewStyle == 'pressure'
            ? 'I am waiting for your answer'
            : 'Say more - give a specific example';
          _push({'midCoachingMsg': _midCoachingMsg});
          Timer(const Duration(seconds: 4), () {
            _midCoachingMsg = '';
            _push({'midCoachingMsg': ''});
          });
        }
      }

      // (Ending the answer when they go quiet is handled by
      // _startTurnDetection, which checks every 250ms.)

      // Final countdown
      if (_recDuration == maxAnswerSeconds - 3 && !_showFinalCountdown) {
        _showFinalCountdown = true;
        _finalCountdown     = 3;
        _push({'showingFinalCountdown': true, 'finalCountdown': 3,
               'analysisCardsOpacity': 0.35});
        // Safety: force stop if still recording at 22s

      }
      if (_showFinalCountdown && _finalCountdown > 0) {
        _finalCountdown--;
        _push({'finalCountdown': _finalCountdown});
      }
      if (_recDuration >= maxAnswerSeconds) {
        t.cancel();
        _push({'showingFinalCountdown': false});
        // Direct call - bypasses guard so timer always moves to next question
        if (_isRecording) {
          _doStopRecording();
        }
        // else: recording was already stopped by a user tap, and
        // _doStopRecording() already reserved the result and advanced -
        // nothing left to do here.
      }
    });
  }

  // - Turn-taking: knowing when they've finished answering -
  //
  // A real interviewer doesn't wait for a button: once you've said your
  // piece and gone quiet for a few seconds, they move on. We do the same
  // from the mic level:
  //  * the "voice" threshold adapts to the room (a noisy taxi rank or a
  //    humming fan won't count as talking forever),
  //  * once they've actually answered, ~2.5-3.5 s of quiet ends the turn
  //    (a little longer early on, when people pause to think),
  //  * the last ~1.6 s shows a gentle "wrapping up" bar - talking again
  //    cancels it,
  //  * if they never say anything, the question moves on after 25 s.
  // The "I'm done" button still works for anyone who wants it.

  void _onMicLevel(double db) {
    if (!_isRecording || _timerPaused) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!_turn.onLevel(db, now)) return;
    _silenceSeconds = 0;
    if (_firstSpeechMs == 0) _firstSpeechMs = now;
    if (!_isSpeaking || _wrapUp > 0 || _autoFinishIn > 0) {
      _isSpeaking = true;
      _wrapUp = 0;
      _autoFinishIn = 0;
      _push({'isSpeaking': true, 'analysisCardsOpacity': 0.05,
             'wrapUp': 0.0, 'autoFinishIn': 0});
    }
  }

  void _startTurnDetection() {
    _turnTimer?.cancel();
    _turnTimer = Timer.periodic(const Duration(milliseconds: 250), (t) {
      if (!_isRecording) { t.cancel(); return; }
      final now = DateTime.now().millisecondsSinceEpoch;
      if (_timerPaused) { _turn.hold(now); return; } // exit dialog open

      final st = _turn.tick(now);
      if (st.end != TurnEnd.none) {
        appLog(st.end == TurnEnd.answered
          ? 'Turn: answer ended after ${st.quietMs}ms of quiet '
            '(${(_turn.voicedMs / 1000).toStringAsFixed(1)}s spoken)'
          : 'Turn: no answer - moving on');
        t.cancel();
        _wrapUp = 0;
        _autoFinishIn = 0;
        _isSpeaking = false;
        _push({'wrapUp': 0.0, 'autoFinishIn': 0, 'isSpeaking': false});
        _doStopRecording();
        return;
      }
      final updates = <String, dynamic>{};
      if (st.speaking != _isSpeaking) {
        _isSpeaking = st.speaking;
        updates['isSpeaking'] = st.speaking;
      }
      if (st.wrapUp != _wrapUp) {
        _wrapUp = st.wrapUp;
        _autoFinishIn = st.secondsLeft;
        updates['wrapUp'] = st.wrapUp;
        updates['autoFinishIn'] = st.secondsLeft;
      }
      if (updates.isNotEmpty) _push(updates);
    });
  }

  void _doStopRecording() {
    if (!_stopAndReserveResult()) return;

    _push({
      'isRecording':          false,
      'isAnalyzing':          false,
      'speechStatus':         'notListening',
      'analysisCardsOpacity': 0.1,
      'isSpeaking':           false,
      'showingSpeakPrompt':   false,
      'showingFaceWarning':   false,
      'showingFinalCountdown':false,
      'midCoachingMsg':       '',
    });

    // Move on the instant recording ends. Transcription, content
    // scoring, Lizzy's reaction, and question adaptation all now run
    // fully in the background and never hold up the interview.
    _nextQuestion();
  }

  /// Stops the current recording (if any), captures everything its
  /// review will need, reserves its slot in _results immediately, and
  /// kicks off the background review. Does NOT advance to the next
  /// question or touch any UI state - callers decide what happens next.
  /// Used both by the normal end-of-answer flow (_doStopRecording, which
  /// advances afterward) and by exiting mid-answer (fillRemainingWithZero,
  /// which does not - there's no next question to go to). Returns false
  /// if nothing was recording, so callers can skip their own follow-up.
  bool _stopAndReserveResult() {
    if (!_isRecording) return false;
    _isRecording = false;
    _autoFinishIn = 0;
    _turnTimer?.cancel();
    _wrapUp = 0;
    _audio.stopAll(); // stop mic + TTS immediately
    _masterTimer?.cancel();
    _analysisTimer?.cancel();
    _camera.stopFaceDetection();

    // Capture everything this answer's review will need BEFORE anything
    // else resets it (advancing to the next question resets _qIdx, the
    // camera's per-question counters, _confidence, etc. immediately -
    // anything read after that point would silently describe the wrong
    // question).
    final snapQIdx         = _qIdx;
    final snapQuestion     = questions[_qIdx];
    final snapRecDuration  = _recDuration;
    final snapFaceWarnings = _camera.noFaceWarningCount;
    final snapEyeScore     = _camera.eyeContactScore;
    final snapEyeFrames    = _camera.eyeContactFrames;
    final snapTotalFrames  = _camera.totalDetectionFrames;
    final snapFaceDetected = _camera.faceDetected;
    final snapSpoke        = _firstSpeechMs > 0; // mic heard speech
    final snapHesitation   = (_firstSpeechMs > 0 && _qStartMs > 0)
        ? ((_firstSpeechMs - _qStartMs) / 1000.0).clamp(0.0, 60.0) : 0.0;
    // The live estimate tracked continuously during recording - used as
    // an immediate placeholder so the reserved slot is never blank while
    // the real transcript and content score are still being fetched.
    final liveConfidence   = _confidence;
    final liveEmotion      = _emotion;

    // Reserve this question's slot in _results right now, synchronously.
    // This is what makes exiting mid-review safe: _results.length must
    // reflect "answered" the instant recording stops, not once the
    // background review finishes - otherwise fillRemainingWithZero()
    // could mistake an in-progress answer for an unanswered one and
    // overwrite it with a zero score.
    final resultIndex = _results.length;
    _results.add({
      'questionNumber':    snapQIdx + 1,
      'question':          snapQuestion,
      'transcript':        'Processing...',
      'emotion':           liveEmotion,
      'confidence':        liveConfidence,
      'fillerWords':       <String>[],
      'sentimentScore':    0.0,
      'sentiment':         'Neutral',
      'recordingDuration': snapRecDuration,
      'wordCount':         0,
      'wordsPerSecond':    0.0,
      'fillerRatio':       0.0,
      'faceDetectionWarnings': snapFaceWarnings,
      'eyeContactScore':       snapEyeScore,
      'eyeContactFrames':      snapEyeFrames,
      'totalDetectionFrames':  snapTotalFrames,
      'hesitationSeconds':     snapHesitation,
      'scored':                true,
    });

    final reviewFuture = _runBackgroundReview(
      spoke:          snapSpoke,
      resultIndex:    resultIndex,
      qIdx:           snapQIdx,
      question:       snapQuestion,
      recDuration:    snapRecDuration,
      faceWarnings:   snapFaceWarnings,
      faceDetected:   snapFaceDetected,
      eyeScore:       snapEyeScore,
    );
    _pendingReviews.add(reviewFuture);
    return true;
  }

  /// The entire post-answer pipeline for one question: cloud
  /// transcription, filler/sentiment detection, content scoring,
  /// delivery scoring, saving the finished result, Lizzy's reaction, and
  /// next-question adaptation. Runs fully detached from the interview
  /// flow (kicked off from _doStopRecording right after _nextQuestion()
  /// already advanced), so none of it can ever block or delay moving on.
  Future<void> _runBackgroundReview({
    required bool   spoke,
    required int    resultIndex,
    required int    qIdx,
    required String question,
    required int    recDuration,
    required int    faceWarnings,
    required bool   faceDetected,
    required double eyeScore,
  }) async {
    final tag = 'Review Q${qIdx + 1}';
    appLog('$tag: started');
    try {
      String transcript = '';
      try {
        transcript = await _answerRec.stopAndTranscribe()
            .timeout(const Duration(seconds: 60), onTimeout: () {
          appLog('$tag: transcription timed out after 60s');
          return '';
        });
      } catch (e) {
        appLog('$tag: transcription threw: $e');
      }
      if (transcript.trim().isEmpty) {
        if (spoke) {
          // The mic heard them talking but we got no words back (network
          // or transcription failure). Don't pretend they were silent.
          _markUnscored(resultIndex, tag, 'transcription returned nothing');
          return;
        }
        transcript = '[NO RESPONSE - SILENT]';
      }
      appLog('$tag: transcript ready (${transcript.length} chars)');
      // Keep going even if the interview screen has closed - the results
      // screen is waiting for this score.

      final fillers        = AnswerScoring.fillers(transcript);
      final sentimentData  = AnswerScoring.sentiment(transcript);
      final sentimentScore = sentimentData.score;

      double? scored;
      try {
        scored = await _scoreContentFor(
            question: question, transcript: transcript)
            .timeout(const Duration(seconds: 20), onTimeout: () {
          appLog('$tag: content scoring timed out after 20s');
          return null;
        });
      } catch (e) {
        appLog('$tag: content scoring threw: $e');
      }
      if (scored == null) {
        // No fake 60 - say honestly that this answer couldn't be scored.
        _markUnscored(resultIndex, tag, 'content scoring failed',
            transcript: transcript);
        return;
      }
      final double contentScore = scored;
      appLog('$tag: content score = $contentScore');

      final words = AnswerScoring.wordCount(transcript);
      final confidence = AnswerScoring.blend(
        content:    contentScore,
        voice:      AnswerScoring.voice(
            words: words, fillers: fillers.length, seconds: recDuration),
        posture:    AnswerScoring.posture(
            faceDetected: faceDetected, faceWarnings: faceWarnings),
        eye:        eyeScore,
        tone:       AnswerScoring.tone(sentimentScore),
        noResponse: AnswerScoring.isNoResponse(transcript),
      );
      final emotion = AnswerScoring.emotionFor(confidence);

      if (resultIndex < _results.length) {
        _results[resultIndex] = {
          ..._results[resultIndex],
          'transcript':     transcript,
          'confidence':     confidence,
          'emotion':        emotion,
          'fillerWords':    fillers,
          'sentimentScore': sentimentScore,
          'sentiment':      sentimentData.label,
          'wordCount':      words,
          'wordsPerSecond': recDuration > 0 ? words / recDuration : 0.0,
          'fillerRatio':    words > 0 ? fillers.length / words : 0.0,
          'scored':         true,
        };
        resultsVersion.value++;
        appLog('$tag: done - confidence=$confidence');
      } else {
        appLog('$tag: FAILED TO SAVE - resultIndex $resultIndex out of range '
            '(results has ${_results.length} entries)');
      }

      // Cosmetic only - never affects saved results, safe to finish last.
      if (!_disposed) {
        unawaited(_adaptNextQuestion(qIdx + 1, confidence));
      }
    } catch (e, st) {
      // This review must never get permanently stuck on "Processing..."
      // - if anything above threw unexpectedly, write a clear failure
      // marker now instead of leaving the placeholder forever.
      appLog('$tag: CRASHED: $e\n$st');
      if (resultIndex < _results.length &&
          _results[resultIndex]['transcript'] == 'Processing...') {
        _markUnscored(resultIndex, tag, 'review crashed: $e');
      }
    }
  }

  /// Marks an answer as "couldn't score this answer" instead of inventing
  /// a number. Unscored answers are left out of every average.
  void _markUnscored(int resultIndex, String tag, String reason,
      {String transcript = ''}) {
    appLog('$tag: UNSCORED - $reason');
    if (resultIndex >= _results.length) return;
    _results[resultIndex] = {
      ..._results[resultIndex],
      'transcript': transcript,
      'confidence': 0.0,
      'scored':     false,
    };
    resultsVersion.value++;
  }

  /// Waits for background reviews (transcription + scoring) before the
  /// results screen opens. Two-minute answers take longer to transcribe,
  /// so this shows a "scoring your answers" screen instead of racing
  /// ahead with half-finished results.
  void _logCompletion() {
    final scored = _results.where((r) => r['scored'] != false).toList();
    final avg = scored.isEmpty ? 0 : (scored.fold<double>(0,
        (v, r) => v + ((r['confidence'] as num?)?.toDouble() ?? 0)) / scored.length).round();
    Analytics.interviewCompleted(
        questions: _results.length, scored: scored.length, avgScore: avg,
        interviewer: animatedInterviewer ? 'animated' : _avatarLive ? 'anam' : 'voice');
  }

  /// Waits (bounded) for every answer's background review, then marks any
  /// that still haven't finished as "couldn't score". Runs while the
  /// results screen is already showing.
  Future<void> _finishReviews() async {
    if (_pendingReviews.isNotEmpty) {
      try {
        await Future.wait(List.of(_pendingReviews))
            .timeout(const Duration(seconds: 85), onTimeout: () => []);
      } catch (_) {}
    }
    for (int i = 0; i < _results.length; i++) {
      if (_results[i]['transcript'] == 'Processing...') {
        _markUnscored(i, 'Review Q${i + 1}', 'still processing at results time');
      }
    }
  }




  // - NEW: Content-first scoring -

  Future<double?> _scoreContentFor({
    required String question,
    required String transcript,
  }) async {
    final isReal = !transcript.startsWith('[');
    if (!isReal) return 5.0;

    final words = transcript
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    if (words < 3) return 5.0;
    if (words < 8) return 18.0;

    try {
      final res = await CloudFunctionService.callClaude(
          model: 'claude-haiku-4-5-20251001',
          maxTokens: 80,
          messages: [{'role': 'user', 'content':
            'You are scoring a spoken interview answer (up to 2 minutes). '
            'Question: "$question"\n'
            'Answer: "$transcript"\n\n'
            'Score 0-100 on CONTENT ONLY.\n'
            'SCORING GUIDE:\n'
            '90-100: Clear specific answer, directly addresses question\n'
            '70-89: Relevant with a supporting point\n'
            '50-69: Vague but on-topic\n'
            '20-49: Partially relevant or very brief\n'
            '5-19: Gibberish, random words, or off-topic\n'
            '1-4: No meaningful content\n\n'
            'If the answer is random words or makes no sense score 5-15 maximum.\n'
            'Return ONLY valid JSON with one field: {"score": number}',
          }],
        );


        final raw  = CloudFunctionService.extractText(res);
        final data = jsonDecode(
            raw.replaceAll(RegExp(r'```[a-z]*'), '').replaceAll('```', '').trim());
        return (data['score'] as num).toDouble().clamp(0.0, 100.0);
    } catch (_) {}
    return null; // caller shows "couldn't score this answer"
  }





  // - Answer flow -




  Future<void> _adaptNextQuestion(int nextIdx, double confidence) async {
    if (nextIdx >= questions.length) return;
    if (interviewStyle == 'neutral') return; // no adaptation in neutral

    // Only adapt if candidate is struggling - never make questions harder
    if (confidence < 45 && interviewStyle == 'friendly') {
      // Struggling - make next question more supportive
      try {
      final res = await CloudFunctionService.callClaude(
            model: 'claude-haiku-4-5-20251001',
            maxTokens: 80,
            messages: [{'role': 'user', 'content':
              'Make this interview question slightly more approachable '
              'and easier to answer:\n"${questions[nextIdx]}"\n'
              'Return only the new question. Keep it one sentence.'}],
          );

          if (_disposed) return; // interview may have ended while this was in flight
          _adaptedQuestions[nextIdx] =
            (CloudFunctionService.extractText(res)).trim();
      } catch (_) {}
    }
  }

  // - Analysis -

  void _startAnalysisLoop() {
    _analysisTimer = Timer.periodic(const Duration(milliseconds: 600), (t) {
      if (!_isAnalyzing || !_isRecording) { t.cancel(); return; }
      _recalculate();
    });
  }

  void _recalculate() {
    final words  = _transcript.split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty).toList();
    final wCount = words.length;
    double flow = 65.0;
    if (wCount > 0) {
      final ratio = _fillers.length / wCount;
      if      (ratio > 0.15) {
        flow -= 25.0;
      } else if (ratio > 0.08) flow -= 12.0;
      else if (ratio < 0.03) flow += 15.0;
    }
    if      (wCount >= 60) {
      flow += 18.0;
    } else if (wCount >= 30) flow += 8.0;
    else if (wCount  <  8) flow -= 12.0;
    double pace = 65.0;
    if (_recDuration > 0 && wCount > 0) {
      final wps = wCount / _recDuration;
      if      (wps >= 1.5 && wps <= 3.0) {
        pace += 22.0;
      } else if (wps >= 1.0 && wps <= 3.8) pace += 10.0;
      else if (wps  < 0.5 || wps  > 4.5) pace -= 20.0;
    }
    double body = 55.0;
    if (_camera.faceDetected) {
      body += 25.0;
      if (_isSpeaking) body += 12.0;
    }
    body -= (_camera.noFaceWarningCount * 4.0);
    final raw      = (flow * 0.40) + (pace * 0.32) + (body * 0.28);
    final smoothed = _confidence <= 8.0
        ? _confidence  // preserve skip/no-response low score
        : ((_confidence * 0.55) + (raw * 0.45)).clamp(15.0, 95.0);
    final emotion  = AnswerScoring.emotionFor(smoothed);
    _confidence = smoothed;
    _push({
      'confidenceScore':      smoothed,
      'emotion':              emotion,
      'analysisCardsOpacity': _isSpeaking ? 0.05
                            : _showFinalCountdown ? 0.4 : 0.08,
    });
  }

  void _onSpeechResult(String transcript, bool isFinal) {
    if (transcript != _lastSnapshot && transcript.isNotEmpty) {
      _isSpeaking     = true;
      _silenceSeconds = 0;
      if (_firstSpeechMs == 0) { _firstSpeechMs = DateTime.now().millisecondsSinceEpoch; }
      _push({'isSpeaking': true, 'analysisCardsOpacity': 0.05});
    }
    _transcript   = transcript;
    _lastSnapshot = transcript;
    _push({'currentTranscript': transcript});
    _detectFillers(transcript);
    _detectSentiment(transcript);
  }

  void _detectFillers(String text) {
    final detected = AnswerScoring.fillers(text);
    final prev = _fillers.length;
    _fillers = detected;
    _push({'fillerWords': detected});
    if (detected.length > prev) {
      _push({'analysisCardsOpacity': 1.0});
      _fillerTimer?.cancel();
      _fillerTimer = Timer(const Duration(milliseconds: 2200), () {
        _push({'analysisCardsOpacity': _isSpeaking ? 0.05 : 0.18});
      });
    }
  }

  void _detectSentiment(String text) {
    final s = AnswerScoring.sentiment(text);
    _push({'sentiment': s.label, 'sentimentScore': s.score});
  }

  // - Results -

  void _saveResult() {
    final words = _transcript.split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty).toList();
    _results.add({
      'questionNumber':    _qIdx + 1,
      'question':          questions[_qIdx],
      'transcript':        _transcript,
      'emotion':           _emotion,
      'confidence':        _confidence,
      'fillerWords':       List<String>.from(_fillers),
      'sentimentScore':    _sentiment,
      'sentiment':         _sentimentText,
      'recordingDuration': _recDuration,
      'wordCount':         words.length,
      'wordsPerSecond':    _recDuration > 0 ? words.length / _recDuration : 0.0,
      'fillerRatio':       words.isNotEmpty ? _fillers.length / words.length : 0.0,
      'faceDetectionWarnings': _camera.noFaceWarningCount,
      'eyeContactScore':       _camera.eyeContactScore,
      'eyeContactFrames':      _camera.eyeContactFrames,
      'totalDetectionFrames':  _camera.totalDetectionFrames,
      'hesitationSeconds':     (_firstSpeechMs > 0 && _qStartMs > 0) ? ((_firstSpeechMs - _qStartMs) / 1000.0).clamp(0.0, 60.0) : 0.0,
    });
  }

  Future<void> _nextQuestion() async {
    if (_qIdx < questions.length - 1) {
      _qIdx++;
      _resetForQuestion();
      // On a video call she replies almost straight away, like a person.
      Timer(Duration(milliseconds: _faceToFace ? 250 : 1000), startQuestionFlow);
    } else {
      _timerPaused = false;
      _audio.stopAll();
      _cancelAll();
      // She thanks them and says goodbye, like a real interview.
      await _avatarSignOff();
      if (_disposed || _navigated) return; // they exited during the goodbye
      unawaited(avatar?.end());
      _camera.stopAll();
      await Future.delayed(const Duration(milliseconds: 300));
      if (_disposed || _navigated) return;
      _navigated = true;
      // Go straight to the results screen. Answers still being
      // transcribed/scored fill in there as they finish.
      reviewsDone = _finishReviews().then((_) => _logCompletion());
      onNavigateToCompletion(_results);
    }
  }

  void _resetForQuestion() {
    _transcript     = '';
    _fillers        = [];
    _recDuration    = 0;
    _confidence     = 70.0;
    _emotion        = 'Neutral';
    _sentiment      = 0.0;
    _sentimentText  = 'Neutral';
    _isSpeaking     = false;
    _lastSnapshot   = '';
    _timerPaused    = false;
    _midCoachingMsg = '';
    _coachMsgShown  = false;
    _currentAdaptedQ = _qIdx < _adaptedQuestions.length ? _adaptedQuestions[_qIdx] : questions[_qIdx];
    _resetCountdowns();
    _camera.resetForNewQuestion();
    _push({
      'currentQuestionIndex': _qIdx,
      'currentTranscript':    '',
      'fillerWords':          [],
      'recordingDuration':    0,
      'confidenceScore':      70.0,
      'emotion':              'Neutral',
      'sentimentScore':       0.0,
      'sentiment':            'Neutral',
      'analysisCardsOpacity': 0.1,
      'isSpeaking':           false,
      'showingFaceWarning':   false,
      'faceDetected':         false,
      'midCoachingMsg':       '',
      'lizzysReaction':       '',
      'showQuestionReview':   false,
      'currentAdaptedQuestion': _currentAdaptedQ,
    });
  }

  // - Helpers -

  void _resetCountdowns() {
    _preTimer?.cancel();
    _masterTimer?.cancel();
    _showPreCountdown   = false;
    _preCountdown       = 3;
    _preCountdownDone   = false;
    _showFinalCountdown = false;
    _finalCountdown     = 3;
    _ttsCompleted       = false;
    _canRecord          = false;
    _showSpeakPrompt    = false;
  }

  void _cancelAll() {
    _turnTimer?.cancel();
    _masterTimer?.cancel();
    _preTimer?.cancel();
    _analysisTimer?.cancel();
    _fillerTimer?.cancel();
    _countdownTimer?.cancel();
  }

  void _push(Map<String, dynamic> updates) {
    if (_disposed) return; // widget already unmounted
    if (updates.containsKey('currentQuestionIndex'))         _qIdx             = updates['currentQuestionIndex'];
    if (updates.containsKey('isRecording'))                  _isRecording      = updates['isRecording'];
    if (updates.containsKey('isAnalyzing'))                  _isAnalyzing      = updates['isAnalyzing'];
    if (updates.containsKey('currentTranscript'))            _transcript       = updates['currentTranscript'];
    if (updates.containsKey('speechStatus'))                 _speechStatus     = updates['speechStatus'];
    if (updates.containsKey('recordingDuration'))            _recDuration      = updates['recordingDuration'];
    if (updates.containsKey('showingQuestion'))              _showQuestion     = updates['showingQuestion'];
    if (updates.containsKey('showingCamera'))                _showCamera       = updates['showingCamera'];
    if (updates.containsKey('countdown'))                    _countdown        = updates['countdown'];
    if (updates.containsKey('countdownPaused'))              _countdownPaused  = updates['countdownPaused'];
    if (updates.containsKey('cameraInitialized'))            _cameraReady      = updates['cameraInitialized'];
    if (updates.containsKey('ttsCompleted'))                 _ttsCompleted     = updates['ttsCompleted'];
    if (updates.containsKey('recordingCanStart'))            _canRecord        = updates['recordingCanStart'];
    if (updates.containsKey('confidenceScore'))              _confidence       = (updates['confidenceScore'] as num).toDouble();
    if (updates.containsKey('emotion'))                      _emotion          = updates['emotion'];
    if (updates.containsKey('fillerWords'))                  _fillers          = List<String>.from(updates['fillerWords']);
    if (updates.containsKey('sentimentScore'))               _sentiment        = (updates['sentimentScore'] as num).toDouble();
    if (updates.containsKey('sentiment'))                    _sentimentText    = updates['sentiment'];
    if (updates.containsKey('isSpeaking'))                   _isSpeaking       = updates['isSpeaking'];
    if (updates.containsKey('showingPreRecordingCountdown')) _showPreCountdown = updates['showingPreRecordingCountdown'];
    if (updates.containsKey('preRecordingCountdown'))        _preCountdown     = updates['preRecordingCountdown'];
    if (updates.containsKey('showingFinalCountdown'))        _showFinalCountdown = updates['showingFinalCountdown'];
    if (updates.containsKey('finalCountdown'))               _finalCountdown   = updates['finalCountdown'];
    if (updates.containsKey('showingSpeakPrompt'))           _showSpeakPrompt  = updates['showingSpeakPrompt'];
    if (updates.containsKey('coachingTip'))                  _coachingTip      = updates['coachingTip'] as String? ?? '';
    if (updates.containsKey('midCoachingMsg'))               _midCoachingMsg   = updates['midCoachingMsg'] as String? ?? '';
    if (updates.containsKey('autoFinishIn'))                 _autoFinishIn     = updates['autoFinishIn'] as int? ?? 0;
    if (updates.containsKey('currentAdaptedQuestion'))       _currentAdaptedQ = updates['currentAdaptedQuestion'] as String? ?? _currentAdaptedQ;
    if (updates.containsKey('showQuestionReview'))           _showReview       = updates['showQuestionReview'];
    if (updates.containsKey('reviewData') && updates['reviewData'] != null) {
      _reviewData = Map<String, dynamic>.from(updates['reviewData']);
    }

    onStateUpdate({
      'currentQuestionIndex':          _qIdx,
      'isRecording':                   _isRecording,
      'isAnalyzing':                   _isAnalyzing,
      'currentTranscript':             _transcript,
      'speechStatus':                  _speechStatus,
      'recordingDuration':             _recDuration,
      'showingQuestion':               _showQuestion,
      'showingCamera':                 _showCamera,
      'countdown':                     _countdown,
      'countdownPaused':               _countdownPaused,
      'cameraInitialized':             _cameraReady,
      'showingFinalCountdown':         _showFinalCountdown,
      'finalCountdown':                _finalCountdown,
      'ttsCompleted':                  _ttsCompleted,
      'recordingCanStart':             _canRecord,
      'showingPreRecordingCountdown':  _showPreCountdown,
      'preRecordingCountdown':         _preCountdown,
      'preRecordingCountdownFinished': _preCountdownDone,
      'showingSpeakPrompt':            _showSpeakPrompt,
      'coachingTip':                   _coachingTip,
      'midCoachingMsg':                _midCoachingMsg,
      'autoFinishIn':                  _autoFinishIn,
      'wrapUp':                        _wrapUp,
      'confidenceScore':               _confidence,
      'emotion':                       _emotion,
      'fillerWords':                   _fillers,
      'sentimentScore':                _sentiment,
      'sentiment':                     _sentimentText,
      'analysisCardsOpacity': updates['analysisCardsOpacity'] ?? _cardOpacity,
      'isSpeaking':                    _isSpeaking,
      'faceDetected':                  _camera.faceDetected,
      'showingFaceWarning':            _camera.showingFaceWarning,
      'showQuestionReview':            _showReview,
      'currentAdaptedQuestion':       _currentAdaptedQ,
      'reviewData':                    _reviewData,
      ...updates,
    });
  }
}


















