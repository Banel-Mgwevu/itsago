import 'package:speech_to_text/speech_to_text.dart';
import 'app_log.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'interviewer/speech_events.dart';

class AudioSpeechManager {
  // Callback functions
  final Function() onTTSComplete;
  final Function(String transcript, bool isFinal) onSpeechResult;
  final Function(String error) onSpeechError;
  final Function(String status) onSpeechStatusChange;

  // Google Cloud Text-to-Speech (Chirp 3: HD voices) - accessed via a
  // Cloud Function so no API key ships in the app.
  final FirebaseFunctions _functions = FirebaseFunctions.instance;
  final String _voiceName = 'en-US-Chirp3-HD-Aoede';

  // Service objects
  late FlutterTts _flutterTts;
  late SpeechToText _speechToText;
  late AudioPlayer _audioPlayer;
  final bool _useGoogleTTS = true;
  bool _googleTTSAvailable = true;
  bool _speechAvailable   = false;
  bool _shouldBeListening = false;
  bool _isRestarting    = false;
  String _accumulatedTranscript = '';

  // TTS state
  bool _faceWarningTtsPlaying = false;
  bool _ttsPlaying = false;

  // Speech monitoring
  Timer? _speechMonitorTimer;
  Timer? _audioTimeoutTimer;
  bool _disposed = false;

  // Interviewer speech timing for the animated interviewer. Additive only:
  // nothing here changes how speech is synthesised or played.
  final StreamController<InterviewerSpeechEvent> _speechEvents =
      StreamController<InterviewerSpeechEvent>.broadcast();
  int _utteranceSeq = 0;
  int _utteranceId = 0;          // current utterance (0 = none yet)
  String _utteranceText = '';
  bool _utteranceStarted = false;
  bool _utteranceEnded = true;
  Duration? _utteranceDuration;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;

  /// Start, progress, word-boundary and end events for everything the
  /// interviewer says, tagged with an utterance id.
  Stream<InterviewerSpeechEvent> get speechEvents => _speechEvents.stream;

  void _emit(InterviewerSpeechEvent e) {
    if (!_speechEvents.isClosed) _speechEvents.add(e);
  }

  int _beginUtterance(String text) {
    _endUtterance(interrupted: true); // a new line replaces any old one
    _utteranceId = ++_utteranceSeq;
    _utteranceText = text;
    _utteranceStarted = false;
    _utteranceEnded = false;
    _utteranceDuration = null;
    _emit(SpeechRequested(_utteranceId, text));
    return _utteranceId;
  }

  void _startUtterance(int id, SpeechSource source) {
    if (id != _utteranceId || _utteranceStarted || _utteranceEnded) return;
    _utteranceStarted = true;
    _emit(SpeechStarted(id, _utteranceText, source, duration: _utteranceDuration));
  }

  void _endUtterance({bool interrupted = false, bool failed = false}) {
    _positionSub?.cancel();
    _positionSub = null;
    _durationSub?.cancel();
    _durationSub = null;
    if (_utteranceEnded || _utteranceId == 0) return;
    _utteranceEnded = true;
    _emit(SpeechEnded(_utteranceId, interrupted: interrupted, failed: failed));
  }

  AudioSpeechManager({
    required this.onTTSComplete,
    required this.onSpeechResult,
    required this.onSpeechError,
    required this.onSpeechStatusChange,
  }) {
    _audioPlayer = AudioPlayer();
    appLog('Google Cloud TTS configured (voice: $_voiceName)');
  }

  // Public interface methods
  Future<void> initializeServices() async {
    await _configureFallbackTTS();
    await _initializeSpeechRecognition();
  }

  Future<void> speakQuestion(String question) async {
    stopListening();
    _ttsPlaying = true;
    _beginUtterance(question);
    appLog('Speaking question: ${question.substring(0, question.length > 50 ? 50 : question.length)}...');

    bool ttsSuccessful = false;

    // Try Google Cloud TTS (Chirp 3 HD) first
    if (_useGoogleTTS && _googleTTSAvailable) {
      try {
        appLog('Attempting Google Cloud TTS ($_voiceName)');
        await _speakWithGoogle(question);
        ttsSuccessful = true;
        appLog('Google Cloud TTS completed successfully');
      } catch (e) {
        appLog('Google Cloud TTS failed: $e');
        _googleTTSAvailable = false; // Disable for this session
      }
    }

    // Fallback to on-device system TTS if Google Cloud TTS failed
    if (!ttsSuccessful) {
      try {
        appLog('Using fallback system TTS');
        await _speakWithFallback(question);
        ttsSuccessful = true;
        appLog('Fallback TTS completed successfully');
      } catch (fallbackError) {
        appLog('Fallback TTS also failed: $fallbackError');
      }
    }

    // If both TTS methods fail, still continue the interview
    if (!ttsSuccessful) {
      appLog('All TTS methods failed - continuing without audio');
      _endUtterance(failed: true);
      onTTSComplete();
    }
  }

  Future<void> speakFaceWarning(String message) async {
    stopListening();
    try {
      appLog('Playing face warning TTS: $message');

      _faceWarningTtsPlaying = true;
      _beginUtterance(message);
      bool ttsSuccessful = false;

      if (_useGoogleTTS && _googleTTSAvailable) {
        try {
          await _speakWithGoogle(message, isWarning: true);
          ttsSuccessful = true;
        } catch (e) {
          appLog('Google Cloud TTS failed for face warning: $e');
          _googleTTSAvailable = false; // Disable for this session
        }
      }

      if (!ttsSuccessful) {
        // Use fallback TTS
        await _speakWithFallback(message, isWarning: true);
      }

      // Reset flag after warning
      Timer(const Duration(seconds: 3), () {
        _faceWarningTtsPlaying = false;
      });

    } catch (e) {
      appLog('Face warning TTS error: $e');
      _faceWarningTtsPlaying = false;
      _endUtterance(failed: true);
    }
  }

  void startListening() {
    appLog('ðŸŽ¤ startListening called (available=${_speechToText.isAvailable}, speechAvailable=$_speechAvailable)');
    if (!_speechToText.isAvailable || !_speechAvailable) {
      appLog('ðŸŽ¤ âŒ Cannot listen - speech recognition unavailable');
      return;
    }
    _shouldBeListening     = true;
    _accumulatedTranscript = '';
    _isRestarting          = false;
    _doListen();
  }

  /// Resume listening WITHOUT clearing the accumulated transcript.
  /// Use this when the mic needs to restart mid-answer (e.g. after a
  /// face-warning TTS) so the user's earlier words are kept.
  void resumeListening() {
    appLog('ðŸŽ¤ resumeListening called');
    if (!_speechToText.isAvailable || !_speechAvailable) return;
    _shouldBeListening = true;
    _isRestarting      = false;
    _doListen();
  }

  void _doListen() {
    if (_disposed || !_shouldBeListening || _ttsPlaying || _isRestarting) {
      appLog('ðŸŽ¤ _doListen blocked (disposed=$_disposed shouldListen=$_shouldBeListening ttsPlaying=$_ttsPlaying restarting=$_isRestarting)');
      return;
    }
    if (_speechToText.isListening) {
      appLog('ðŸŽ¤ _doListen skipped - already listening');
      return;
    }
    _isRestarting = true;
    // 100ms is too short for Android's SpeechRecognizer teardown and causes
    // error_busy; 350ms gives it time to release before we listen again.
    Future.delayed(const Duration(milliseconds: 350), () async {
      _isRestarting = false;
      if (_disposed || !_shouldBeListening || _ttsPlaying) return;
      if (_speechToText.isListening) return;
      try {
        appLog('ðŸŽ¤ Calling speech.listen() with locale en_ZA...');
        await _speechToText.listen(
          onResult: (result) {
            appLog('ðŸŽ¤ Result: "${result.recognizedWords}" (final=${result.finalResult}, conf=${result.confidence})');
            if (result.recognizedWords.isNotEmpty) {
              final words = result.recognizedWords.trim();
              if (result.finalResult) {
                _accumulatedTranscript = ('$_accumulatedTranscript $words').trim();
                onSpeechResult(_accumulatedTranscript, true);
              } else {
                onSpeechResult(('$_accumulatedTranscript $words').trim(), false);
              }
            }
          },
          onSoundLevelChange: (level) {
            // Log occasionally so we can confirm the mic is actually
            // receiving audio (level changes = mic is live).
            if (level > 0.5) appLog('ðŸŽ¤ Sound level: ${level.toStringAsFixed(1)}');
          },
          listenFor: const Duration(seconds: 20),
          pauseFor:  const Duration(seconds: 20),
          listenOptions: SpeechListenOptions(
            partialResults: true,
            cancelOnError: false,
            listenMode: ListenMode.dictation,
          ),
          localeId: 'en_ZA',
        );
        appLog('ðŸŽ¤ âœ… speech.listen() started (isListening=${_speechToText.isListening})');
      } catch (e) {
        // This exception was previously swallowed silently - if listen()
        // fails, this is the reason the mic never picks anything up.
        appLog('ðŸŽ¤ âŒ speech.listen() FAILED: $e');
      }
    });
  }

  void stopListening() {
    _shouldBeListening     = false;
    _accumulatedTranscript = '';
    _isRestarting          = false;
    _speechMonitorTimer?.cancel();
    try { if (_speechToText.isListening) _speechToText.stop(); } catch (_) {}
  }

  // Google Cloud TTS (Chirp 3: HD voices) - via Cloud Function
  //
  // Chirp 3 HD is Google's most natural, human-sounding voice tier
  // (natural intonation, pacing and pauses baked into the model).
  // Unlike the old Azure SSML approach, Chirp 3 HD does NOT accept
  // SSML markup - only plain text - so no emphasis/break tags are
  // built here; the voice's own prosody handles that naturally.
  Future<void> _speakWithGoogle(String text, {bool isWarning = false}) async {
    if (!_googleTTSAvailable) {
      throw Exception('Google Cloud TTS not available');
    }

    final cleanText = text
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');

    appLog('Speaking with Google Cloud TTS: ${cleanText.length} characters');

    try {
      final result = await _functions.httpsCallable('synthesizeSpeech').call({
        'text': cleanText,
        'voiceName': _voiceName,
      }).timeout(const Duration(seconds: 15));

      final data = Map<String, dynamic>.from(result.data);
      final audioBase64 = data['audioBase64'] as String?;
      if (audioBase64 == null || audioBase64.isEmpty) {
        throw Exception('No audio returned from Google Cloud TTS');
      }

      final audioBytes = base64Decode(audioBase64);
      appLog('Google Cloud TTS response received (${audioBytes.length} bytes)');
      await _playAudioFromBytes(audioBytes);
    } catch (e) {
      appLog('Google Cloud TTS error: $e');
      rethrow;
    }
  }

  
  Future<void> _playAudioFromBytes(Uint8List audioBytes) async {
    final id = _utteranceId;
    try {
      // Save audio to temporary file
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/tts_audio_${DateTime.now().millisecondsSinceEpoch}.mp3');
      await tempFile.writeAsBytes(audioBytes);
      
      appLog('ðŸ”Š Audio file saved: ${tempFile.path} (${audioBytes.length} bytes)');
      
      // Stop any currently playing audio
      await _audioPlayer.stop();
      
      // Set up completion callback BEFORE playing
      StreamSubscription? completionSubscription;
      StreamSubscription? stateSubscription;
      bool playbackCompleted = false; // Guard against double-completion

      completionSubscription = _audioPlayer.onPlayerComplete.listen((_) {
        if (playbackCompleted) return;
        playbackCompleted = true;
        appLog('TTS playback completed');
        _audioTimeoutTimer?.cancel(); // Real completion - kill the safety timeout
        if (id == _utteranceId) _endUtterance();
        _onTTSCompleteInternal();
        
        // Clean up subscriptions
        completionSubscription?.cancel();
        stateSubscription?.cancel();
        
        // Clean up temp file
        tempFile.delete().catchError((e) {
          appLog('Warning: Could not delete temp file: $e');
          return tempFile;
        });
      });

      // Set up state change callback for error handling
      stateSubscription = _audioPlayer.onPlayerStateChanged.listen((state) {
        appLog('ðŸ”Š Audio player state: $state');
        if (state == PlayerState.playing) _startUtterance(id, SpeechSource.cloudAudio);
        if (state == PlayerState.stopped && completionSubscription != null) {
          appLog('ðŸ”Š Audio player stopped unexpectedly');
        }
      });

      // Real playback position and length drive the interviewer's mouth.
      _durationSub = _audioPlayer.onDurationChanged.listen((d) {
        if (id == _utteranceId) _utteranceDuration = d;
      });
      _positionSub = _audioPlayer.onPositionChanged.listen((pos) {
        if (id != _utteranceId || _utteranceEnded) return;
        if (!_utteranceStarted && pos > Duration.zero) _startUtterance(id, SpeechSource.cloudAudio);
        if (_utteranceStarted) _emit(SpeechProgress(id, pos, duration: _utteranceDuration));
      });

      // Play the audio
      appLog('ðŸ”Š Starting audio playback...');
      await _audioPlayer.play(DeviceFileSource(tempFile.path));
      appLog('ðŸ”Š Audio play command sent');
      
      // Store timeout so dispose() can cancel it
      _audioTimeoutTimer?.cancel();
      _audioTimeoutTimer = Timer(const Duration(seconds: 30), () {
        if (!playbackCompleted) {
          playbackCompleted = true;
          appLog('ðŸ”Š âš ï¸ Audio playback timeout - forcing completion');
          if (id == _utteranceId) _endUtterance(interrupted: true);
          completionSubscription?.cancel();
          stateSubscription?.cancel();
          _onTTSCompleteInternal();
          tempFile.delete().catchError((e) {
            appLog('Warning: Could not delete temp file: $e');
            return tempFile;
          });
        }
      });
      
    } catch (e) {
      appLog('ðŸ”Š âŒ Error playing audio: $e');
      // If it never started, the fallback voice may still say it.
      if (id == _utteranceId && _utteranceStarted) _endUtterance(failed: true);
      // Still call completion to continue the flow
      _onTTSCompleteInternal();
      rethrow;
    }
  }

  void _onTTSCompleteInternal() {
    if (_disposed) return;
    _ttsPlaying = false;
    if (!_faceWarningTtsPlaying) { // Only trigger countdown if not a face warning
      appLog('ðŸ”Š TTS COMPLETION - CALLING CALLBACK');
      onTTSComplete();
    }
  }

  // Fallback TTS Methods
  Future<void> _configureFallbackTTS() async {
    _flutterTts = FlutterTts();
    
    await _flutterTts.setLanguage('en-US');
    await _flutterTts.setSpeechRate(0.4);
    await _flutterTts.setPitch(0.9);
    await _flutterTts.setVolume(0.8);
    await _flutterTts.awaitSpeakCompletion(true);
    
    // Timing for the animated interviewer (word boundaries: Android API 26+,
    // iOS AVSpeechSynthesizer).
    _flutterTts.setStartHandler(() => _startUtterance(_utteranceId, SpeechSource.deviceTts));
    _flutterTts.setProgressHandler((text, start, end, word) {
      if (_utteranceStarted && !_utteranceEnded) {
        _emit(SpeechWordBoundary(_utteranceId, start, end));
      }
    });
    _flutterTts.setCancelHandler(() => _endUtterance(interrupted: true));

    _flutterTts.setCompletionHandler(() {
      _endUtterance();
      if (!_faceWarningTtsPlaying) { // Only trigger countdown if not a face warning
        appLog('ðŸ”Š FALLBACK TTS COMPLETION HANDLER CALLED');
        onTTSComplete();
      }
    });
    
    _flutterTts.setErrorHandler((msg) {
      _endUtterance(failed: true);
      if (!_faceWarningTtsPlaying) { // Only trigger countdown if not a face warning
        appLog('ðŸ”Š FALLBACK TTS ERROR: $msg - STARTING COUNTDOWN ANYWAY');
        onTTSComplete();
      }
    });
    
    appLog('Fallback TTS configured successfully');
  }

  Future<void> _speakWithFallback(String text, {bool isWarning = false}) async {
    try {
      // Configure TTS for warning (slightly different settings)
      if (isWarning) {
        await _flutterTts.setSpeechRate(0.5);
        await _flutterTts.setPitch(1.0);
        await _flutterTts.setVolume(0.9);
      }
      
      await _flutterTts.speak(text);
      
      // Reset TTS settings back to normal after warning
      if (isWarning) {
        Timer(const Duration(seconds: 3), () async {
          await _flutterTts.setSpeechRate(0.4);
          await _flutterTts.setPitch(0.9);
          await _flutterTts.setVolume(0.8);
        });
      }
      
    } catch (e) {
      appLog('âŒ Fallback TTS error: $e');
      rethrow;
    }
  }

  // Speech Recognition Methods
  Future<void> _initializeSpeechRecognition() async {
    _speechToText = SpeechToText();
    bool available = await _speechToText.initialize(
      onError: (val) {
        appLog('Speech recognition error: ${val.errorMsg}');
        String errorMsg = val.errorMsg.toLowerCase();
        bool isSilenceError = errorMsg.contains('no match') ||
                             errorMsg.contains('no speech') ||
                             errorMsg.contains('speech timeout') ||
                             errorMsg.contains('network') ||
                             errorMsg.contains('audio recording error') ||
                             errorMsg.contains('insufficient permissions') ||
                             errorMsg.contains('busy') || // covers error_busy + 'recognition service busy'
                             errorMsg.contains('server') ||
                             errorMsg.contains('timeout') ||
                             errorMsg.contains('cancelled') ||
                             errorMsg.contains('aborted');

        // error_busy means listen() was called before the recognizer finished
        // tearing down - cancel the stuck session and retry after a delay so
        // the mic actually comes back instead of staying dead.
        if (errorMsg.contains('busy')) {
          try { _speechToText.cancel(); } catch (_) {}
          if (_shouldBeListening && !_ttsPlaying && !_disposed) {
            Future.delayed(const Duration(milliseconds: 700), _doListen);
          }
        }

        if (!isSilenceError) {
          appLog('âš ï¸ Speech recognition technical error: ${val.errorMsg}');
          onSpeechError(val.errorMsg);
        } else {
          appLog('âœ… Filtered silence/network error: ${val.errorMsg}');
        }
        
        appLog('ðŸ›¡ï¸ Speech error handled - recording continues normally');
      },
      onStatus: (val) {
        appLog('ðŸŽ¤ Status: $val (shouldListen=$_shouldBeListening ttsPlaying=$_ttsPlaying)');
        onSpeechStatusChange(val);
        if ((val == 'done' || val == 'notListening') &&
            _shouldBeListening && !_ttsPlaying && !_disposed) {
          Future.delayed(const Duration(milliseconds: 300), _doListen);
        }
      },
      debugLogging: true,
    );
    
    if (!available) {
      appLog('Speech recognition not available');
      _speechAvailable = false;
    } else {
      appLog('Speech recognition initialized successfully');
      _speechAvailable = true;
      
      var locales = await _speechToText.locales();
      appLog('Available locales: ${locales.map((l) => l.localeId).toList()}');
    }
  }









  void stopAll() {
    _endUtterance(interrupted: true);
    _speechMonitorTimer?.cancel();
    _speechMonitorTimer = null;
    _audioTimeoutTimer?.cancel();
    _shouldBeListening = false;
    _isRestarting      = false;
    try { _flutterTts.stop(); } catch (_) {}
    try { if (_speechToText.isListening) _speechToText.stop(); } catch (_) {}
    try { _audioPlayer.stop(); } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    stopAll();
    try { _audioPlayer.dispose(); } catch (_) {}
    _speechEvents.close();
  }
}


