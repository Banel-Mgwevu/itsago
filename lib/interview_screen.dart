import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'app_theme.dart';
import 'avatar_interviewer.dart';
import 'completion_screen.dart';
import 'interview_manager.dart';
import 'interviewer/animated_interviewer_view.dart';
import 'interviewer/interviewer_controller.dart';
import 'interviewer/interviewer_factory.dart';
import 'interviewer/interviewer_flags.dart';

class InterviewScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  final List<String> questions;
  final String company;
  final String interviewStyle;
  const InterviewScreen({super.key,
    required this.cameras, required this.questions,
    required this.company,
    this.interviewStyle = 'friendly'});
  @override
  State<InterviewScreen> createState() => _InterviewScreenState();
}

class _InterviewScreenState extends State<InterviewScreen> {
  late InterviewManager _mgr;

  // UI state
  int    _qIdx = 0;
  bool   _isRecording = false, _isAnalyzing = false;
  String _transcript = '', _speechStatus = 'notListening';
  int    _recDuration = 0;
  bool   _showQuestion = true, _showCamera = false;
  bool   _isExiting = false;
  int    _countdown = InterviewManager.questionCountdownSeconds;
  bool   _countdownPaused = false, _cameraReady = false;
  bool   _showFinalCountdown = false; int _finalCountdown = 3;
  bool   _ttsCompleted = false, _canRecord = false;
  bool   _showPreCountdown = false; int _preCountdown = 3;
  bool   _showSpeakPrompt = false;
  double _confidence = 70.0;
  String _emotion = 'Neutral';
  List<String> _fillers = [];
  double _cardOpacity = 1.0;
  bool   _isSpeaking = false;
  int    _autoFinishIn = 0;
  bool   _faceDetected = false, _showFaceWarning = false;
  String _coachingTip    = '';
  String _midCoachingMsg = '';
  String _currentAdaptedQ = '';
  bool   _showReview     = false;

  // Live video interviewer
  AvatarInterviewer? _avatar;
  bool _avatarMode  = false; // she's on the call
  bool _connecting  = false; // waiting room while she joins
  bool _captions    = true;
  double _wrapUp    = 0; // 0..1 "moving on" after they go quiet

  // On-device animated interviewer (default). Falls back to voice-only.
  InterviewerController? _interviewer;
  bool _animatedMode = false; // she's on screen

  /// Live avatar (Anam) or animated interviewer on the call screen.
  bool get _faceToFace => _avatarMode || _animatedMode;

  @override
  void initState() {
    super.initState();
    final flags = InterviewerFlags();
    switch (flags.mode) {
      case InterviewerMode.animated:
        _interviewer = InterviewerFactory.create(
            flags: flags, interviewStyle: widget.interviewStyle);
        _interviewer!.failure.addListener(_onInterviewerFailure);
      case InterviewerMode.anam:
        _avatar = AvatarInterviewer(questionCount: widget.questions.length);
        _avatar!.state.addListener(_onAvatarState);
      case InterviewerMode.voice:
        break;
    }
    _mgr = InterviewManager(
      avatar: _avatar,
      cameras: widget.cameras, questions: widget.questions,
      company: widget.company,
      onStateUpdate: _onState,
      onNavigateToCompletion: _onComplete,
      interviewStyle: widget.interviewStyle,
      onEarlyStopAttempt: (msg) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg, style: const TextStyle(
              fontWeight: FontWeight.w700, color: Colors.white)),
            backgroundColor: const Color(0xFF1A1C2A),
            behavior: SnackBarBehavior.floating,
            shape: const RoundedRectangleBorder(),
            duration: const Duration(seconds: 2)));
        }
      });

    final interviewer = _interviewer;
    if (interviewer != null) {
      interviewer.attachSpeech(_mgr.speechEvents);
      // Waiting room: camera/mic warm up while she loads (on-device, fast).
      _connecting = true;
      final started = DateTime.now();
      Future.wait<Object?>([_mgr.warmUp(), interviewer.initialize()]).then((r) async {
        final ok = r[1] == true;
        // A short "joining" beat so the room doesn't just flash.
        final wait = const Duration(milliseconds: 1200) - DateTime.now().difference(started);
        if (wait > Duration.zero) await Future.delayed(wait);
        if (!mounted || !_connecting) return; // skipped already
        setState(() { _connecting = false; _animatedMode = ok; });
        _mgr.animatedInterviewer = ok;
        if (ok) _mgr.interviewerName = interviewer.name; // the loaded character's name
        if (!ok) _disposeInterviewer();
        _mgr.startQuestionFlow();
      });
      return;
    }

    if (_avatar == null) {
      _mgr.startQuestionFlow();
      return;
    }
    // Waiting room: camera/mic warm up while the interviewer joins.
    _connecting = true;
    _mgr.warmUp();
    _avatar!.connect().then((ok) {
      if (!mounted || !_connecting) return; // skipped already
      setState(() { _connecting = false; _avatarMode = ok; });
      _mgr.startQuestionFlow();
      _showAllowanceNote(ok);
    });
  }

  /// Video interviews are a monthly allowance - say when it's used up
  /// (this one runs in voice mode) or when this is the last one.
  void _showAllowanceNote(bool live) {
    final a = _avatar;
    if (a == null) return;
    String? msg;
    if (!live && a.monthlyLimitReached) {
      final n = a.monthlyLimit;
      msg = 'You\'ve used your ${n != null ? '$n ' : ''}video interviews this '
          'month, so this one is in voice mode. They reset on the 1st.';
    } else if (live && a.monthlyLimit != null &&
        a.monthlyUsed != null && a.monthlyUsed! >= a.monthlyLimit!) {
      msg = 'This is your last video interview this month.';
    }
    if (msg == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(
        fontWeight: FontWeight.w700, color: Colors.white)),
      backgroundColor: const Color(0xFF1A1C2A),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4)));
  }

  /// "Continue without video" in the waiting room.
  void _skipAvatar() {
    if (!_connecting) return;
    _avatar?.end();
    _disposeInterviewer();
    setState(() { _connecting = false; _avatarMode = false; _animatedMode = false; });
    _mgr.animatedInterviewer = false;
    _mgr.startQuestionFlow();
  }

  /// The animated interviewer failed (renderer, assets): keep going with
  /// the voice-only interviewer, without losing any progress.
  void _onInterviewerFailure() {
    if (_interviewer?.failure.value == null || !mounted) return;
    _mgr.animatedInterviewer = false;
    if (!_animatedMode) return; // still connecting: the init path handles it
    setState(() => _animatedMode = false);
    _disposeInterviewer();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Video interviewer unavailable - continuing with voice.',
        style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
      backgroundColor: Color(0xFF1A1C2A),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 3)));
  }

  void _disposeInterviewer() {
    final c = _interviewer;
    if (c == null) return;
    _interviewer = null;
    c.failure.removeListener(_onInterviewerFailure);
    // After this frame, so nothing still painting holds a disposed renderer.
    WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
  }

  void _onAvatarState() {
    final s = _avatar?.state.value;
    // She dropped mid-interview - switch to the normal camera layout; the
    // manager carries on with the voice interviewer.
    if (_avatarMode && (s == AvatarState.failed) && mounted) {
      setState(() => _avatarMode = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Video interviewer disconnected - continuing with voice.',
          style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
        backgroundColor: Color(0xFF1A1C2A),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 3)));
    }
  }

  @override
  void dispose() {
    _avatar?.state.removeListener(_onAvatarState);
    _mgr.dispose();
    _avatar?.dispose();
    _interviewer?.failure.removeListener(_onInterviewerFailure);
    _interviewer?.dispose();
    _interviewer = null;
    super.dispose();
  }

  void _onState(Map<String, dynamic> s) {
    if (!mounted) return;
    setState(() {
      _qIdx           = s['currentQuestionIndex']      ?? _qIdx;
      _isRecording    = s['isRecording']               ?? _isRecording;
      _isAnalyzing    = s['isAnalyzing']               ?? _isAnalyzing;
      _transcript     = s['currentTranscript']         ?? _transcript;
      _speechStatus   = s['speechStatus']              ?? _speechStatus;
      _recDuration    = s['recordingDuration']         ?? _recDuration;
      _showQuestion   = s['showingQuestion']           ?? _showQuestion;
      _showCamera     = s['showingCamera']             ?? _showCamera;
      _countdown      = s['countdown']                 ?? _countdown;
      _countdownPaused= s['countdownPaused']           ?? _countdownPaused;
      _cameraReady    = s['cameraInitialized']         ?? _cameraReady;
      _showFinalCountdown = s['showingFinalCountdown'] ?? _showFinalCountdown;
      _finalCountdown = s['finalCountdown']            ?? _finalCountdown;
      _ttsCompleted   = s['ttsCompleted']              ?? _ttsCompleted;
      _canRecord      = s['recordingCanStart']         ?? _canRecord;
      _showPreCountdown = s['showingPreRecordingCountdown'] ?? _showPreCountdown;
      _preCountdown   = s['preRecordingCountdown']     ?? _preCountdown;
      _showSpeakPrompt= s['showingSpeakPrompt']        ?? _showSpeakPrompt;
      _confidence     = (s['confidenceScore'] as num?) ?.toDouble() ?? _confidence;
      _emotion        = s['emotion']                   ?? _emotion;
      _fillers        = (s['fillerWords'] as List?)?.cast<String>() ?? _fillers;
      _cardOpacity    = (s['analysisCardsOpacity'] as num?)?.toDouble() ?? _cardOpacity;
      _isSpeaking     = s['isSpeaking']                ?? _isSpeaking;
      _autoFinishIn   = s['autoFinishIn'] as int?    ?? _autoFinishIn;
      _wrapUp         = (s['wrapUp'] as num?)?.toDouble() ?? _wrapUp;
      _faceDetected   = s['faceDetected']              ?? _faceDetected;
      _showFaceWarning  = s['showingFaceWarning']      ?? _showFaceWarning;
      _coachingTip    = s['coachingTip']  as String?  ?? _coachingTip;
      _midCoachingMsg = s['midCoachingMsg'] as String? ?? _midCoachingMsg;
      _showReview     = s['showQuestionReview']          ?? _showReview;
      _currentAdaptedQ = s['currentAdaptedQuestion'] as String? ?? _currentAdaptedQ;

    });
    final c = _interviewer;
    if (c != null && !c.isDisposed) {
      c.setCandidateTurn(_isRecording);
      if (s['interviewerSigningOff'] == true) c.beginGoodbye();
    }
  }

  void _onComplete(List<Map<String, dynamic>> results) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => CompletionScreen(
        allResults: results, company: widget.company,
        reviewsDone: _mgr.reviewsDone,
        resultsChanged: _mgr.resultsVersion)));
  }

  /// Exit flow for both the on-screen X (iPhone has no back button) and
  /// Android back. On confirm, fillRemainingWithZero() replaces this screen
  /// with the results screen itself - nothing else may pop afterwards, or
  /// it would close the results (people who left early never saw them).
  Future<void> _exitTapped() async {
    if (_isExiting) return;
    if (_connecting) {
      // Nothing answered yet - just leave.
      _connecting = false;
      _avatar?.end();
      Navigator.of(context).pop();
      return;
    }
    _mgr.pauseInterviewTimer(true);
    final leave = await _exitDialog() ?? false;
    if (!leave) {
      _mgr.pauseInterviewTimer(false);
      return;
    }
    if (!mounted) return;
    setState(() => _isExiting = true);
    await _mgr.fillRemainingWithZero();
  }

  Widget _exitButton() => Semantics(
    button: true, label: 'Exit interview',
    child: GestureDetector(
      onTap: _exitTapped,
      child: Container(width: 36, height: 36,
        decoration: const BoxDecoration(
          color: AppColors.white, border: AppBorders.ink2),
        child: const Icon(Icons.close_rounded,
          color: AppColors.ink, size: 20))));

  @override
  Widget build(BuildContext context) => PopScope(
    // Never pop directly - back always goes through the exit dialog.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) { if (!didPop) _exitTapped(); },
    child: _isExiting
         ? _loadingScreen(label: 'FINISHING UP YOUR\nLAST ANSWER...')
         : _connecting  ? _waitingRoom()
         : _faceToFace && _showCamera ? _callScreen()
         : _showQuestion ? _questionScreen()
         : _showCamera  ? _cameraScreen()
         : _loadingScreen());

  // ── VIDEO INTERVIEWER ──────────────────────────────────

  // Keeps the same avatar video alive from the waiting room into the call.
  final GlobalKey _avatarKey = GlobalKey();

  final GlobalKey _animatedKey = GlobalKey();

  Widget _avatarVideo() {
    final c = _interviewer;
    if (_animatedMode && c != null) {
      return ClipRRect(
        key: _animatedKey,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedInterviewerView(controller: c));
    }
    if (_avatar == null) return const ColoredBox(color: _callBg);
    return AvatarView(key: _avatarKey, avatar: _avatar!);
  }

  String get _interviewerName =>
      _animatedMode && _interviewer != null ? _interviewer!.name : _avatar?.name ?? 'Lizzy';

  static final ValueNotifier<bool> _silent = ValueNotifier(false);

  /// True while the interviewer is talking (either kind).
  ValueListenable<bool> get _herTurn =>
      _animatedMode && _interviewer != null ? _interviewer!.speaking : _avatar?.speaking ?? _silent;

  String get _questionText => _currentAdaptedQ.isNotEmpty
      ? _currentAdaptedQ : widget.questions[_qIdx];

  /// Your own camera as a rounded call tile. The ring turns blue while
  /// you're talking (like a video call) and red if your face is out of view.
  Widget _selfView({double width = 104, bool big = false}) {
    final aspect = _mgr.cameraAspectRatio; // landscape sensor ratio
    final height = width * 4 / 3;
    final warn = _showFaceWarning;
    final talking = _isRecording && _isSpeaking;
    final ring = warn ? AppColors.red : talking ? AppColors.blue : Colors.white;
    final radius = BorderRadius.circular(big ? 18 : 14);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: width, height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1C2A),
        borderRadius: radius,
        border: Border.all(color: ring, width: talking || warn ? 3 : 2),
        boxShadow: const [AppShadows.hard3]),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(big ? 15 : 11),
        child: Stack(children: [
          Positioned.fill(child: _cameraReady
            ? FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge,
                child: SizedBox(width: width, height: width * aspect,
                  child: _mgr.getCameraPreview()))
            : const Center(child: Icon(Icons.videocam_off_rounded,
                color: Colors.white54, size: 22))),
          Positioned(left: 6, bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: warn ? AppColors.red : Colors.black.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(6)),
              child: Text(warn ? 'MOVE INTO VIEW' : 'You',
                style: AppText.label.copyWith(color: Colors.white, fontSize: 9)))),
        ])));
  }

  /// Waiting room - shown while the interviewer joins the call.
  Widget _waitingRoom() => Scaffold(
    backgroundColor: const Color(0xFF0E0F16),
    body: Stack(children: [
      // Mounted (and painted) now so the video can start, but covered
      // until she's live.
      if (_avatar != null) Positioned.fill(child: _avatarVideo()),
      const Positioned.fill(child: ColoredBox(color: Color(0xFF0E0F16))),
      SafeArea(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(children: [
          Row(children: [
            AppWidgets.badge('INTERVIEW ROOM', bg: AppColors.amber, fg: AppColors.ink),
            const Spacer(),
            _exitButton(),
          ]),
          const Spacer(),
          _selfView(width: 168, big: true),
          const SizedBox(height: 28),
          const SizedBox(width: 34, height: 34,
            child: CircularProgressIndicator(color: AppColors.amber, strokeWidth: 3)),
          const SizedBox(height: 18),
          Text('YOUR INTERVIEWER IS JOINING...',
            style: AppText.title.copyWith(color: Colors.white, letterSpacing: 1.5),
            textAlign: TextAlign.center),
          const SizedBox(height: 10),
          Text(
            widget.company.trim().isNotEmpty
              ? 'Interview with ${widget.company.trim()} · '
                '${widget.questions.length} questions'
              : '${widget.questions.length} questions',
            style: AppText.caption.copyWith(color: AppColors.amber),
            textAlign: TextAlign.center),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white24, width: 1.5)),
            child: Column(children: [
              _tipRow(Icons.face_rounded, 'Sit up, face the camera, keep your head in the tile above'),
              const SizedBox(height: 8),
              _tipRow(Icons.volume_up_rounded, 'Turn your volume up - she will ask the questions out loud'),
              const SizedBox(height: 8),
              _tipRow(Icons.mic_rounded, 'Answer when she finishes - you\'ll see YOUR TURN'),
            ])),
          const Spacer(),
          TextButton(
            onPressed: _skipAvatar,
            child: Text('CONTINUE WITHOUT VIDEO INTERVIEWER',
              style: AppText.label.copyWith(
                color: Colors.white70, fontSize: 10,
                decoration: TextDecoration.underline,
                decorationColor: Colors.white70))),
        ]))),
    ]));

  Widget _tipRow(IconData icon, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: AppColors.amber, size: 16),
    const SizedBox(width: 10),
    Expanded(child: Text(text,
      style: AppText.caption.copyWith(color: Colors.white, height: 1.35))),
  ]);

  // Call look: a video-call layout in ITSAGO's style - rounded tiles and
  // round controls like a meeting app, with the app's bold borders, hard
  // shadows and amber/blue/red accents.
  static const Color _callBg   = Color(0xFF0E0F16);
  static const Color _callTile = Color(0xFF1A1C2A);

  DateTime? _callStartedAt;

  /// The interview itself, laid out like a video call.
  Widget _callScreen() {
    _callStartedAt ??= DateTime.now();
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: _callBg,
      body: Padding(
        padding: EdgeInsets.only(top: pad.top, bottom: pad.bottom),
        child: Column(children: [
          _callTopBar(),
          Expanded(child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
            child: _interviewerTile())),
          _wrapUpBar(),
          _callControls(),
        ])));
  }

  Widget _callTopBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
    child: Row(children: [
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min, children: [
        Text(
          widget.company.trim().isNotEmpty
            ? '${widget.company.trim()} interview'
            : 'Job interview',
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: AppText.title.copyWith(color: Colors.white, fontSize: 16)),
        const SizedBox(height: 2),
        Row(children: [
          Container(width: 7, height: 7,
            decoration: const BoxDecoration(
              color: AppColors.red, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          StreamBuilder<int>(
            stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
            builder: (_, __) {
              final s = DateTime.now().difference(_callStartedAt!).inSeconds;
              return Text('Live · ${_fmt(s)}',
                style: AppText.caption.copyWith(color: Colors.white70, fontSize: 12));
            }),
        ]),
      ])),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.amber,
          borderRadius: BorderRadius.circular(20),
          border: AppBorders.ink2),
        child: Text('Question ${_qIdx + 1} of ${widget.questions.length}',
          style: AppText.label.copyWith(color: AppColors.ink, fontSize: 10))),
    ]));

  Widget _interviewerTile() => ValueListenableBuilder<bool>(
    valueListenable: _herTurn,
    builder: (_, herTurn, __) {
      return Stack(children: [
        // Her video. Rounded corners come from the page itself.
        Positioned.fill(child: RepaintBoundary(child: _avatarVideo())),

        // Speaking ring (drawn over the video, transparent inside).
        Positioned.fill(child: IgnorePointer(child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: herTurn ? AppColors.amber : Colors.white.withValues(alpha: 0.12),
              width: herTurn ? 3 : 1.5))))),

        // Sound bars while she talks, top right (like a call app).
        if (herTurn)
          Positioned(top: 12, right: 12, child: _soundBadge(AppColors.amber)),

        // Name tag
        Positioned(left: 12, top: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(8)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_interviewerName,
                style: AppText.label.copyWith(color: Colors.white, fontSize: 11)),
              const SizedBox(width: 6),
              Text('Interviewer',
                style: AppText.caption.copyWith(color: AppColors.amber, fontSize: 11)),
            ]))),

        // You, floating in the corner
        Positioned(right: 12, bottom: 12, child: _selfView(width: 96)),

        // Captions (bottom left, beside your tile)
        if (_captions)
          Positioned(left: 12, right: 120, bottom: 12, child: _captionBox(herTurn)),

        // Mid-answer nudge
        if (_midCoachingMsg.isNotEmpty)
          Positioned(top: 56, left: 12, right: 12,
            child: IgnorePointer(child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.ink.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.amber, width: 2)),
              child: Row(children: [
                const Icon(Icons.tips_and_updates_rounded,
                  color: AppColors.amber, size: 18),
                const SizedBox(width: 10),
                Expanded(child: Text(_midCoachingMsg,
                  style: AppText.title.copyWith(
                    color: Colors.white, fontSize: 13, height: 1.4))),
              ])))),

        // Last seconds of the 2-minute limit
        if (_showFinalCountdown && _isRecording &&
            _recDuration >= InterviewManager.maxAnswerSeconds - 3)
          Positioned(left: 12, top: 56,
            child: _countdownWidget(_finalCountdown, AppColors.red, 'TIME')),
      ]);
    });

  Widget _soundBadge(Color color) => Container(
    width: 34, height: 34,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle,
      border: AppBorders.ink2),
    child: const Icon(Icons.graphic_eq_rounded, color: AppColors.ink, size: 20));

  Widget _captionBox(bool herTurn) {
    final yourTurn = _isRecording;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Container(
        key: ValueKey('cap$_qIdx$yourTurn'),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min, children: [
          Text(yourTurn ? 'QUESTION' : _interviewerName.toUpperCase(),
            style: AppText.label.copyWith(
              color: yourTurn ? Colors.white60 : AppColors.amber, fontSize: 9)),
          const SizedBox(height: 4),
          Text(_questionText,
            maxLines: 5, overflow: TextOverflow.ellipsis,
            style: AppText.body.copyWith(
              color: Colors.white, fontSize: 14, height: 1.4)),
        ])));
  }

  /// "Wrapping up" - they've gone quiet after answering; the bar fills
  /// and the interview moves on unless they keep talking.
  Widget _wrapUpBar() {
    final show = _isRecording && _wrapUp > 0;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      child: !show ? const SizedBox(width: double.infinity) : Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Icon(Icons.check_circle_rounded, color: AppColors.amber, size: 15),
            const SizedBox(width: 6),
            Expanded(child: Text('Got it - moving on. Keep talking to add more.',
              style: AppText.caption.copyWith(color: Colors.white, fontSize: 12))),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: _wrapUp, minHeight: 4,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation(AppColors.amber))),
        ])));
  }

  /// Round call controls + whose turn it is.
  Widget _callControls() => ValueListenableBuilder<bool>(
    valueListenable: _herTurn,
    builder: (_, herTurn, __) {
      final String status;
      if (_isRecording) {
        status = _isSpeaking
          ? 'Your turn · listening'
          : _voiceHeard ? 'Your turn · take your time'
          : 'Your turn · answer when you\'re ready';
      } else if (herTurn || !_ttsCompleted) {
        status = '$_interviewerName is speaking';
      } else {
        status = 'Connecting...';
      }
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        decoration: const BoxDecoration(
          color: _callTile,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(status,
            style: AppText.label.copyWith(
              color: _isRecording ? AppColors.blue : Colors.white70, fontSize: 11)),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            // Mic: shows your mic is live and when it hears you.
            _roundButton(
              icon: _isRecording
                ? (_isSpeaking ? Icons.graphic_eq_rounded : Icons.mic_rounded)
                : Icons.mic_none_rounded,
              bg: _isRecording && _isSpeaking ? AppColors.blue
                : _isRecording ? Colors.white : const Color(0xFF2A2D3E),
              fg: _isRecording && !_isSpeaking ? AppColors.ink : Colors.white,
              label: _isRecording ? 'Mic on' : 'Mic',
              onTap: null),
            _roundButton(
              icon: Icons.closed_caption_rounded,
              bg: _captions ? AppColors.amber : const Color(0xFF2A2D3E),
              fg: _captions ? AppColors.ink : Colors.white,
              label: 'Captions',
              onTap: () => setState(() => _captions = !_captions)),
            // Optional: finish now instead of waiting for the pause.
            _roundButton(
              icon: Icons.check_rounded,
              bg: _isRecording ? Colors.white : const Color(0xFF2A2D3E),
              fg: _isRecording ? AppColors.ink : Colors.white38,
              label: 'Done',
              onTap: _isRecording ? () => _mgr.stopRecording() : null),
            // Hang up
            _roundButton(
              icon: Icons.call_end_rounded,
              bg: AppColors.red, fg: Colors.white,
              label: 'Leave', wide: true,
              onTap: _exitTapped),
          ]),
        ]));
    });

  bool get _voiceHeard => _recDuration > 0 && _isRecording && !_showSpeakPrompt;

  Widget _roundButton({
    required IconData icon,
    required Color bg,
    required Color fg,
    required String label,
    required VoidCallback? onTap,
    bool wide = false,
  }) => Semantics(
    button: onTap != null, label: label,
    child: GestureDetector(
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: wide ? 72 : 54, height: 54,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(27),
            border: AppBorders.ink2,
            boxShadow: const [AppShadows.hard3]),
          child: Icon(icon, color: fg, size: 24)),
        const SizedBox(height: 6),
        Text(label, style: AppText.caption.copyWith(
          color: Colors.white70, fontSize: 11)),
      ])));

  // ── QUESTION SCREEN ────────────────────────────────────
  Widget _questionScreen() => Scaffold(
    backgroundColor: AppColors.cream,
    body: SafeArea(child: Column(children: [
      // Header poster
      Container(width: double.infinity, color: AppColors.ink,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(children: [
          Container(width: 44, height: 44,
            decoration: const BoxDecoration(
              color: AppColors.amber, border: AppBorders.ink2,
              boxShadow: [AppShadows.hard3]),
            child: Center(child: Text('${_qIdx + 1}',
              style: AppText.title.copyWith(color: AppColors.ink)))),
          const SizedBox(width: 12),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('QUESTION ${_qIdx + 1} OF ${widget.questions.length}',
              style: AppText.label.copyWith(color: Colors.white)),
            Text(widget.company.toUpperCase(),
              style: AppText.label.copyWith(
                color: AppColors.amber, letterSpacing: 1.5)),
          ])),
          AppWidgets.badge(
            '${((_qIdx + 1) / widget.questions.length * 100).round()}%',
            bg: AppColors.red, fg: Colors.white),
          const SizedBox(width: 10),
          _exitButton(),
        ])),

      // Progress bar
      Container(height: 4, color: AppColors.mist,
        child: FractionallySizedBox(
          widthFactor: (_qIdx + 1) / widget.questions.length,
          alignment: Alignment.centerLeft,
          child: Container(color: AppColors.amber))),

      Expanded(child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(children: [

          // Question card
          Container(
            decoration: AppDecorations.card,
            child: Column(children: [
              Container(width: double.infinity,
                padding: const EdgeInsets.all(14),
                color: AppColors.amber,
                child: Row(children: [
                  Container(width: 36, height: 36,
                    color: AppColors.ink,
                    child: const Icon(Icons.quiz_rounded,
                      color: Colors.white, size: 18)),
                  const SizedBox(width: 12),
                  Text('YOUR QUESTION',
                    style: AppText.label.copyWith(
                      color: AppColors.ink, fontSize: 11)),
                ])),
              Padding(padding: const EdgeInsets.all(20),
                child: Text(_currentAdaptedQ.isNotEmpty ? _currentAdaptedQ : widget.questions[_qIdx],
                  style: AppText.body.copyWith(fontSize: 16, height: 1.5),
                  textAlign: TextAlign.center)),
            ])),

          const SizedBox(height: 20),

          // Countdown card
          Container(
            decoration: AppDecorations.card,
            child: Column(children: [
              Container(width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 10),
                color: _countdownPaused ? AppColors.amber : AppColors.red,
                child: Text(
                  _countdownPaused ? 'PAUSED' : 'STARTING IN',
                  style: AppText.label.copyWith(
                    color: _countdownPaused
                      ? AppColors.ink : Colors.white,
                    fontSize: 11),
                  textAlign: TextAlign.center)),
              Padding(padding: const EdgeInsets.all(24),
                child: Column(children: [
                  Container(width: 100, height: 100,
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _countdownPaused
                          ? AppColors.amber : AppColors.red, width: 4),
                      boxShadow: [AppShadows.colored(
                        _countdownPaused ? AppColors.amber : AppColors.red)]),
                    child: Center(child: Text('$_countdown',
                      style: AppText.display.copyWith(
                        color: _countdownPaused
                          ? AppColors.amber : AppColors.red,
                        fontSize: 44)))),
                  const SizedBox(height: 16),
                  Text(
                    _countdownPaused
                      ? 'TAP RESUME TO CONTINUE'
                      : 'INTERVIEWER WILL ASK QUESTION',
                    style: AppText.caption.copyWith(letterSpacing: 1),
                    textAlign: TextAlign.center),
                  const SizedBox(height: 20),
                  Row(children: [
                    Expanded(child: GestureDetector(
                      onTap: () => _mgr.pauseCountdown(),
                      child: Container(height: 48,
                        decoration: BoxDecoration(
                          color: _countdownPaused
                            ? AppColors.blue : AppColors.amber,
                          border: AppBorders.ink2,
                          boxShadow: const [AppShadows.hard3]),
                        child: Center(child: Text(
                          _countdownPaused ? 'RESUME' : 'PAUSE',
                          style: AppText.button.copyWith(
                            color: _countdownPaused
                              ? Colors.white : AppColors.ink)))))),
                    const SizedBox(width: 10),
                    Expanded(child: GestureDetector(
                      onTap: () => _mgr.startNow(),
                      child: Container(height: 48,
                        decoration: const BoxDecoration(
                          color: AppColors.ink,
                          border: AppBorders.ink2,
                          boxShadow: [AppShadows.hard3]),
                        child: Center(child: Text('BEGIN NOW',
                          style: AppText.button))))),
                  ]),
                ])),
            ])),
        ]))),
    ])));

  // ── CAMERA SCREEN ──────────────────────────────────────
  Widget _cameraScreen() {
    if (!_cameraReady) return _loadingScreen();
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        Positioned.fill(child: _mgr.getCameraPreview()),

        // Face warning
        if (_showFaceWarning)
          Positioned.fill(child: Container(
            color: AppColors.redAt(0.25),
            child: Center(child: Container(
              margin: const EdgeInsets.all(24),
              decoration: const BoxDecoration(
                color: Colors.black87,
                border: Border.fromBorderSide(
                  BorderSide(color: AppColors.red, width: 2))),
              padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.face_retouching_off_rounded,
                  color: AppColors.red, size: 44),
                const SizedBox(height: 12),
                Text('FACE NOT DETECTED',
                  style: AppText.title.copyWith(
                    color: Colors.white, letterSpacing: 1.5)),
                const SizedBox(height: 8),
                Text('Position yourself in front of the camera',
                  style: AppText.caption.copyWith(color: AppColors.amber),
                  textAlign: TextAlign.center),
              ]))))),

        // Mid-answer coaching overlay
        if (_midCoachingMsg.isNotEmpty)
          Positioned(top: 0, left: 0, right: 0, bottom: 0,
            child: IgnorePointer(child: Center(child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 32),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.ink.withValues(alpha: 0.88),
                border: Border.all(color: AppColors.amber, width: 2),
                boxShadow: const [AppShadows.hard4]),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.tips_and_updates_rounded,
                  color: AppColors.amber, size: 20),
                const SizedBox(width: 12),
                Expanded(child: Text(_midCoachingMsg,
                  style: AppText.title.copyWith(
                    color: Colors.white, fontSize: 14, height: 1.4))),
              ]))))),

        // Top question header
        Positioned(top: 0, left: 0, right: 0,
          child: Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 12,
              left: 14, right: 14, bottom: 14),
            color: Colors.black.withValues(alpha: 0.75),
            child: Column(children: [
              Row(children: [
                Container(width: 36, height: 36,
                  decoration: const BoxDecoration(
                    color: AppColors.amber, border: AppBorders.ink2),
                  child: Center(child: Text('${_qIdx + 1}',
                    style: AppText.label.copyWith(
                      color: AppColors.ink, fontSize: 14)))),
                const SizedBox(width: 10),
                Expanded(child: Text(
                  'Q${_qIdx + 1} / ${widget.questions.length}',
                  style: AppText.title.copyWith(color: Colors.white))),
                if (_isRecording)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.red,
                      border: Border.all(color: Colors.white, width: 1)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 6, height: 6,
                        decoration: const BoxDecoration(
                          color: Colors.white, shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      Text('${_fmt(_recDuration)} / ${_fmt(InterviewManager.maxAnswerSeconds)}',
                        style: AppText.label.copyWith(
                          color: Colors.white, fontSize: 10)),
                    ])),
                const SizedBox(width: 8),
                _exitButton(),
              ]),
              const SizedBox(height: 10),
              Container(width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3), width: 1)),
                child: Text(_currentAdaptedQ.isNotEmpty ? _currentAdaptedQ : widget.questions[_qIdx],
                  style: AppText.caption.copyWith(
                    color: Colors.white, height: 1.4, fontSize: 12),
                  textAlign: TextAlign.center)),
            ]))),

        // Speaking indicator - honest, mic-level only (no live scoring)
        if (_isRecording)
          Positioned(
            right: 12,
            top: MediaQuery.of(context).padding.top + 180,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _isSpeaking ? AppColors.blue : Colors.black.withValues(alpha: 0.6),
                border: Border.all(color: Colors.white, width: 1.5)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(_isSpeaking ? Icons.graphic_eq_rounded : Icons.mic_none_rounded,
                  color: Colors.white, size: 16),
                const SizedBox(width: 6),
                Text(_isSpeaking ? 'SPEAKING' : 'LISTENING',
                  style: AppText.label.copyWith(color: Colors.white, fontSize: 9)),
              ]))),

        if (_showSpeakPrompt && _isRecording)
          Positioned(
            left: 16, right: 16,
            top: MediaQuery.of(context).size.height * 0.48,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.blue.withValues(alpha: 0.92),
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: const [AppShadows.hard4]),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                const Icon(Icons.mic_rounded,
                  color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Text('START SPEAKING NOW',
                  style: AppText.button.copyWith(letterSpacing: 2)),
              ]))),

        // Coaching tip during pre-recording countdown
        if (_showPreCountdown && _coachingTip.isNotEmpty)
          Positioned(bottom: 140, left: 16, right: 16,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.ink.withValues(alpha: 0.88),
                border: Border.all(color: AppColors.amber, width: 1.5)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                const Icon(Icons.tips_and_updates_rounded,
                  color: AppColors.amber, size: 14),
                const SizedBox(width: 8),
                Expanded(child: Text(_coachingTip,
                  style: AppText.caption.copyWith(
                    color: Colors.white, height: 1.4))),
              ]))),


        // Pre-recording countdown
        if (_showPreCountdown && !_isRecording && _ttsCompleted)
          Positioned(left: 16, top: MediaQuery.of(context).size.height * 0.35,
            child: _countdownWidget(_preCountdown, AppColors.blue, 'READY')),

        // Final countdown
        if (_showFinalCountdown && _isRecording &&
            _recDuration >= InterviewManager.maxAnswerSeconds - 3)
          Positioned(left: 16, top: MediaQuery.of(context).size.height * 0.35,
            child: _countdownWidget(_finalCountdown, AppColors.red, 'TIME')),

        // Bottom controls
        Positioned(bottom: 0, left: 0, right: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.of(context).padding.bottom),
            color: Colors.black.withValues(alpha: 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_isRecording) ...[
                GestureDetector(
                  onTap: () => _mgr.stopRecording(),
                  child: Container(
                    width: double.infinity, height: 56,
                    decoration: const BoxDecoration(
                      color: AppColors.red,
                      border: AppBorders.ink2,
                      boxShadow: [AppShadows.hard4]),
                    child: Center(child: Text('COMPLETE ANSWER',
                      style: AppText.button.copyWith(
                        letterSpacing: 2, fontSize: 15))))),
              ] else ...[
                if (!_ttsCompleted && !_canRecord)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: AppColors.blue.withValues(alpha: 0.6), width: 1.5)),
                    child: Column(children: [
                      Row(mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                        Container(width: 8, height: 8,
                          decoration: const BoxDecoration(
                            color: AppColors.blue, shape: BoxShape.circle)),
                        const SizedBox(width: 10),
                        Text('INTERVIEWER IS ASKING...',
                          style: AppText.label.copyWith(
                            color: Colors.white, fontSize: 10)),
                      ]),
                      const SizedBox(height: 8),
                      Text('LISTEN CAREFULLY — YOUR TURN IS NEXT',
                        style: AppText.caption.copyWith(
                          color: AppColors.blue, letterSpacing: 1),
                        textAlign: TextAlign.center),
                    ])),
              ],
            ]))),

        // They've gone quiet after answering - moving on automatically
        // unless they keep talking (or they can tap COMPLETE ANSWER now).
        if (_autoFinishIn > 0 && _isRecording)
          Positioned(left: 16, right: 16,
            bottom: 110 + MediaQuery.of(context).padding.bottom,
            child: IgnorePointer(child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.ink.withValues(alpha: 0.9),
                border: Border.all(color: AppColors.amber, width: 1.5),
                boxShadow: const [AppShadows.hard4]),
              child: Row(children: [
                Container(width: 36, height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.amber, border: AppBorders.ink2),
                  child: Center(child: Text('$_autoFinishIn',
                    style: AppText.title.copyWith(color: AppColors.ink)))),
                const SizedBox(width: 12),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                  Text('ALL DONE? MOVING ON IN $_autoFinishIn',
                    style: AppText.label.copyWith(
                      color: Colors.white, fontSize: 11)),
                  const SizedBox(height: 4),
                  Text('Keep talking to carry on with your answer',
                    style: AppText.caption.copyWith(color: AppColors.amber)),
                ])),
              ])))),
      ]));
  }







  Widget _countdownWidget(int count, Color accent, String label) =>
    Container(width: 90,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.88),
        border: Border.all(color: accent, width: 2.5),
        boxShadow: [AppShadows.colored(accent, size: 3)]),
      child: Column(children: [
        Container(width: double.infinity, height: 34,
          color: accent,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(label == 'TIME'
              ? Icons.timer_rounded : Icons.mic_rounded,
              color: Colors.white, size: 14),
            const SizedBox(width: 5),
            Text(label, style: AppText.label.copyWith(
              color: Colors.white, fontSize: 9)),
          ])),
        Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text('$count',
            style: AppText.display.copyWith(
              color: accent, fontSize: 44),
            textAlign: TextAlign.center)),
        Text('SEC', style: AppText.label.copyWith(
          color: accent.withValues(alpha: 0.7), fontSize: 8)),
        const SizedBox(height: 10),
      ]));

  // ── LOADING SCREEN ─────────────────────────────────────
  Widget _loadingScreen({String label = 'PREPARING CAMERA...'}) => Scaffold(
    backgroundColor: AppColors.ink,
    body: Center(child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
      Container(width: 72, height: 72,
        decoration: BoxDecoration(
          color: AppColors.cream,
          border: AppBorders.ink3,
          boxShadow: [AppShadows.colored(AppColors.amber)]),
        child: const CircularProgressIndicator(
          color: AppColors.amber, strokeWidth: 4)),
      const SizedBox(height: 24),
      Text(label,
        style: AppText.title.copyWith(
          color: Colors.white, letterSpacing: 2),
        textAlign: TextAlign.center),
    ])));

  // ── EXIT DIALOG ────────────────────────────────────────
  Future<bool?> _exitDialog() => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dlg) => Dialog(backgroundColor: Colors.transparent,
      child: Container(
        decoration: AppDecorations.dialog,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: double.infinity,
            padding: const EdgeInsets.all(16), color: AppColors.red,
            child: Row(children: [
              const Icon(Icons.warning_rounded,
                color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Text('EXIT INTERVIEW?', style: AppText.title.copyWith(
                color: Colors.white, letterSpacing: 2)),
            ])),
          Padding(padding: const EdgeInsets.all(20),
            child: Column(children: [
              // Progress
              Row(children: [
                Container(width: 46, height: 46,
                  decoration: const BoxDecoration(
                    color: AppColors.amber, border: AppBorders.ink2),
                  child: Center(child: Text('${_qIdx + 1}',
                    style: AppText.headline.copyWith(color: AppColors.ink)))),
                const SizedBox(width: 14),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Q ${_qIdx + 1} OF ${widget.questions.length}',
                    style: AppText.title),
                  const SizedBox(height: 6),
                  Container(height: 6,
                    decoration: const BoxDecoration(
                      color: AppColors.mist, border: AppBorders.ink2),
                    child: FractionallySizedBox(
                      widthFactor: (_qIdx + 1) / widget.questions.length,
                      alignment: Alignment.centerLeft,
                      child: Container(color: AppColors.amber))),
                ])),
              ]),
              const SizedBox(height: 20),
              Row(children: [
                Expanded(child: GestureDetector(
                  onTap: () => Navigator.pop(dlg, false),
                  child: Container(height: 52,
                    decoration: const BoxDecoration(
                      color: AppColors.blue, border: AppBorders.ink2,
                      boxShadow: [AppShadows.hard3]),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                      const Icon(Icons.play_arrow_rounded,
                        color: Colors.white, size: 20),
                      const SizedBox(width: 6),
                      Text('CONTINUE', style: AppText.button),
                    ])))),
                const SizedBox(width: 12),
                Expanded(child: GestureDetector(
                  onTap: () => Navigator.pop(dlg, true),
                  child: Container(height: 52,
                    decoration: const BoxDecoration(
                      color: AppColors.red, border: AppBorders.ink2,
                      boxShadow: [AppShadows.hard3]),
                    child: Center(child: Text('EXIT',
                      style: AppText.button.copyWith(letterSpacing: 2)))))),
              ]),
            ])),
        ]))));

  String _fmt(int s) =>
    '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}



















