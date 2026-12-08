import 'dart:convert';
import 'app_log.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'paywall.dart';
import 'store_config.dart';
import 'analytics_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:firebase_auth/firebase_auth.dart';
import 'app_theme.dart';
import 'network_check.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'cv_glow_up_screen.dart';
import 'ats_scoring_service.dart';
import 'cv_storage_service.dart';
import 'cv_documents.dart';
import 'cv_library_screen.dart';
import 'cloud_function_service.dart';
import 'review_service.dart';

enum _S { privacy, upload, processing, gapQA, generating, designPicker, download, success }

class _Gap {
  final String field;
  final String question;
  final bool required;
  String? answer;
  _Gap({required this.field, required this.question, this.required = false});
}

class ATSCVBuilderScreen extends StatefulWidget {
  final List<CameraDescription> cameras;

  /// Set when coming from the free "Build your CV" form: skips upload and
  /// AI, generates 4 designs from this data, and has no paywall.
  final Map<String, dynamic>? buildData;

  const ATSCVBuilderScreen({super.key, required this.cameras, this.buildData});
  @override
  State<ATSCVBuilderScreen> createState() => _ATSCVBuilderScreenState();
}

class _ATSCVBuilderScreenState extends State<ATSCVBuilderScreen> {

  static const String _kClaudeModel  = 'claude-haiku-4-5-20251001';
  _S _state = _S.upload;

  @override
  void initState() {
    super.initState();
    _init();
  }

  File?  _file;
  String _fileName = '';
  String _fileExt  = '';
  Map<String, dynamic> _extracted = {};
  List<_Gap> _gaps = [];
  int _gapIndex = 0;
  Map<String, dynamic> _optimized = {};
  final List<Uint8List> _pdfs = [];
  int _selectedDesign = 0;
  final TextEditingController _answerCtrl = TextEditingController();
  String _processingMsg = 'Reading your CV...';
  double _genProgress   = 0.0;
  static const _designNames = CvDocuments.designNames;

  /// Free "Build your CV" path: 4 designs. Revamp (premium): all 6.
  static const _freeDesigns = [0, 2, 3, 4]; // Executive, Minimal, Grid, Ubuntu
  bool get _freeBuild => widget.buildData != null;
  List<int> get _visible => _freeBuild ? _freeDesigns : const [0, 1, 2, 3, 4, 5];
  String? _docErrorType;
  int _savedCount = 0;
  String? _docErrorMsg;

  /// This CV's entry in My CVs once saved. Picking another design updates
  /// that entry instead of adding a duplicate.
  String? _savedCvId;

  static const _sessionKey = 'ats_last_session';

  Future<void> _saveSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final session = jsonEncode({
        'optimized':     _optimized,
        'extracted':     _extracted,
        'selectedDesign': _selectedDesign,
        'savedCvId':     _savedCvId,
      });
      await prefs.setString(_sessionKey, session);
    } catch (_) {}
  }

  Future<bool> _restoreSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw   = prefs.getString(_sessionKey);
      if (raw == null || raw.isEmpty) return false;
      final data  = jsonDecode(raw) as Map<String, dynamic>;
      final opt   = data['optimized']  as Map<String, dynamic>?;
      final ext   = data['extracted']  as Map<String, dynamic>?;
      final des   = data['selectedDesign'] as int? ?? 0;
      if (opt == null || opt.isEmpty) return false;
      setState(() {
        _optimized      = opt;
        _extracted      = ext ?? {};
        _selectedDesign = des;
        _savedCvId      = data['savedCvId'] as String?;
        _state          = _S.generating;
        _genProgress    = 0.0;
      });
      // The PDFs aren't stored in the session - rebuild them locally (no
      // AI call) so download/share work again. Without this the designs
      // showed but every download button silently did nothing.
      await _renderDesigns(const [0, 1, 2, 3, 4, 5]);
      if (mounted) setState(() => _state = _S.designPicker);
      return true;
    } catch (_) { return false; }
  }


  Future<void> _init() async {
    if (_freeBuild) {
      _optimized = Map<String, dynamic>.from(widget.buildData!);
      _selectedDesign = _freeDesigns.first;
      await _generateFreeDesigns();
      return;
    }
    final prefs    = await SharedPreferences.getInstance();
    final accepted = prefs.getBool('ats_privacy_accepted') ?? false;
    if (accepted) {
      final restored = await _restoreSession();
      if (!restored) setState(() => _state = _S.upload);
    } else {
      setState(() => _state = _S.privacy);
    }
    final cvs = await CVStorageService.getCVs();
    if (mounted) setState(() => _savedCount = cvs.length);
  }

  Widget _pp(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 13, color: AppColors.blue),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: AppColors.dim, height: 1.4))),
    ]));

  @override
  void dispose() { _answerCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _state == _S.privacy || _state == _S.upload ||
          (_freeBuild && (_state == _S.designPicker || _state == _S.generating)),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_state == _S.success) {
            setState(() => _state = _S.download);
          } else if (_state == _S.download)     setState(() => _state = _S.designPicker);
          else if (_state == _S.designPicker) setState(() => _state = _S.upload);
          else if (_state == _S.gapQA)        setState(() => _state = _S.upload);
          else if (_state == _S.generating)   setState(() => _state = _S.upload);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(child: Column(children: [
          _header(),
          Expanded(child: _body()),
        ]))));
  }

  Widget _header() {
    final steps = ['PRIVACY','UPLOAD','ANALYZE','Q&A','BUILD','PICK','EXPORT'];
    final idx   = _S.values.indexOf(_state);
    return Container(
      color: AppColors.ink,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(children: [
        GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Container(width: 38, height: 38,
            decoration: const BoxDecoration(color: AppColors.white, border: AppBorders.ink2, boxShadow: [AppShadows.hard3]),
            child: const Icon(Icons.arrow_back_rounded, color: AppColors.ink, size: 18))),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 6, height: 6, color: AppColors.amber),
            const SizedBox(width: 6),
            Text('ATS CV BUILDER', style: AppText.title.copyWith(color: Colors.white, letterSpacing: 1.5)),
          ]),
          Text(steps[idx], style: AppText.caption.copyWith(color: AppColors.amber)),
        ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: AppColors.amber, border: Border.all(color: AppColors.ink, width: 1.5)),
          child: Text('${idx + 1}/${steps.length}',
            style: AppText.label.copyWith(color: AppColors.ink, fontSize: 10))),
      ]));
  }

  Widget _body() {
    switch (_state) {
      case _S.privacy:      return _privacyUI();
      case _S.upload:       return _uploadUI();
      case _S.processing:   return _processingUI();
      case _S.gapQA:        return _gapQAUI();
      case _S.generating:   return _generatingUI();
      case _S.designPicker: return _designPickerUI();
      case _S.download:     return _downloadUI();
      case _S.success:     return _successUI();
    }
  }

  Widget _privacyUI() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(18), color: AppColors.blue,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 40, height: 40,
              decoration: BoxDecoration(color: AppColors.amber, shape: BoxShape.circle),
              child: Icon(Icons.shield_outlined, color: AppColors.ink, size: 20)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('PRIVACY & DATA NOTICE', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
              Text('Please read before continuing', style: TextStyle(fontSize: 10, color: AppColors.amber, fontWeight: FontWeight.w500)),
            ])),
          ])),
        const SizedBox(height: 16),
        Container(width: double.infinity, padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: Colors.white, border: AppBorders.ink2, boxShadow: const [AppShadows.hard4]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _pp(Icons.lock_outline,     'Your CV is sent through ITSAGO\'s servers to Google\'s Gemini AI to create your revamped CV. It is never sold, and never used to train AI models.'),
            _pp(Icons.delete_outline,   'Your CVs and their PDF and Word files are saved to My CVs so you can download them again, and deleted automatically 30 days after they\'re created.'),
            _pp(Icons.gpp_good_outlined,'Processed under POPIA. Data is stored and processed on Google servers outside South Africa.'),
            _pp(Icons.person_outline,   'You own your CV and all generated documents.'),
            _pp(Icons.mail_outline,     'Delete your CVs any time in My CVs or My Data & Privacy, or email support@itsago.app.'),
            _pp(Icons.info_outline,     'By tapping I AGREE you confirm this CV is yours and you have the right to process it.'),
          ])),
        const SizedBox(height: 14),
        Center(child: Text('You only need to accept this once.', style: AppText.caption)),
        const SizedBox(height: 14),
        GestureDetector(
          onTap: () async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool('ats_privacy_accepted', true);
            setState(() => _state = _S.upload);
          },
          child: Container(width: double.infinity, height: 52,
            decoration: const BoxDecoration(color: AppColors.blue, border: AppBorders.ink2, boxShadow: [AppShadows.hard4]),
            child: Center(child: Text('I AGREE - CONTINUE', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2))))),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Container(width: double.infinity, height: 46,
            decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.dim, width: 1)),
            child: Center(child: Text('GO BACK', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.dim, letterSpacing: 1))))),
        const SizedBox(height: 20),
      ]));
  }

  Widget _uploadUI() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_savedCount > 0)
          GestureDetector(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CVLibraryScreen())),
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(color: AppColors.ink, border: AppBorders.ink2, boxShadow: [AppShadows.hard3]),
              child: Row(children: [
                Container(width: 5, height: 36, color: AppColors.amber),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('YOU HAVE $_savedCount SAVED CV${_savedCount == 1 ? "" : "S"}',
                    style: AppText.label.copyWith(color: Colors.white, fontSize: 11)),
                  Text('Tap to view, download or delete',
                    style: AppText.caption.copyWith(color: AppColors.dim)),
                ])),
                const Icon(Icons.arrow_forward_rounded, color: AppColors.amber, size: 18),
              ]))),
        Container(width: double.infinity, padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: AppColors.blue, border: Border.all(color: AppColors.ink, width: 3)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 42, height: 42,
              decoration: BoxDecoration(color: AppColors.amber, shape: BoxShape.circle),
              child: Icon(Icons.auto_fix_high, color: AppColors.ink, size: 20)),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('YOUR DREAM JOB STARTS HERE', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
              const SizedBox(height: 5),
              Text('Upload your CV and we rewrite it to get you noticed by employers - then build 4 job-ready ATS designs you can send today.',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: Colors.white70, height: 1.5)),
            ])),
          ])),
        if (_docErrorType != null) ...[
          const SizedBox(height: 14),
          Container(width: double.infinity,
            decoration: BoxDecoration(color: AppColors.red, border: Border.all(color: AppColors.ink, width: 3)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: double.infinity, padding: const EdgeInsets.all(14), color: AppColors.ink,
                child: Row(children: [
                  Icon(Icons.block, color: AppColors.red, size: 22),
                  const SizedBox(width: 10),
                  Text('WRONG DOCUMENT DETECTED', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.5)),
                ])),
              Padding(padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), color: Colors.white,
                      child: Text(_docErrorType!.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: AppColors.red, letterSpacing: 1))),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_docErrorMsg!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white, height: 1.4))),
                  ]),
                  const SizedBox(height: 12),
                  Container(width: double.infinity, padding: const EdgeInsets.all(10), color: Colors.white24,
                    child: Row(children: [
                      Icon(Icons.lightbulb_outline, color: AppColors.amber, size: 16),
                      const SizedBox(width: 8),
                      Expanded(child: Text('Please upload your CV or resume. This should be a document listing your work experience, education, and skills.',
                        style: TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w500, height: 1.4))),
                    ])),
                ])),
            ])),
        ],
        const SizedBox(height: 14),
        Row(children: [
          _qStep(Icons.upload_file,   'Upload\nYour CV',   AppColors.blue),
          _arrow(),
          _qStep(Icons.quiz_outlined, 'Quick\nQuestions',  AppColors.amber),
          _arrow(),
          _qStep(Icons.auto_fix_high, 'We\nRewrite It',    AppColors.red),
          _arrow(),
          _qStep(Icons.download,      'Ready\nTo Send',    AppColors.blue),
        ]),
        const SizedBox(height: 20),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('UPLOAD YOUR CV', style: AppText.title.copyWith(color: AppColors.blue, letterSpacing: 2)),
          FutureBuilder<int>(
            future: _getRemainingUploads(),
            builder: (ctx, snap) {
              final remaining = snap.data ?? _weeklyLimit;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: remaining > 0 ? AppColors.blue : AppColors.red,
                  border: AppBorders.ink2),
                child: Text('$remaining left this week',
                  style: AppText.label.copyWith(color: Colors.white, fontSize: 9)));
            }),
        ]),
        const SizedBox(height: 4),
        Text('PDF or Word (.docx)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.dim)),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _pickFile,
          child: Container(width: double.infinity, height: 160,
            decoration: BoxDecoration(
              color: _file != null ? AppColors.blue.withValues(alpha: 0.04) : AppColors.white,
              border: Border.all(color: _file != null ? AppColors.blue : AppColors.dim, width: _file != null ? 3 : 2)),
            child: _file != null ? _filePreview() : _dropZoneEmpty())),
        if (_file != null) ...[
          const SizedBox(height: 16),
          GestureDetector(
            onTap: _startProcessing,
            child: Container(width: double.infinity, height: 52,
              decoration: const BoxDecoration(color: AppColors.blue, border: AppBorders.ink2, boxShadow: [AppShadows.hard4]),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.auto_fix_high, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Text('BUILD MY JOB-READY CV', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.5)),
              ]))),
        ],
        const SizedBox(height: 20),
      ]));
  }

  Widget _qStep(IconData icon, String label, Color color) {
    final isY = color == AppColors.amber;
    return Expanded(child: Container(height: 72,
      decoration: BoxDecoration(color: color, border: Border.all(color: AppColors.ink, width: 2)),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 18, color: isY ? AppColors.ink : AppColors.white),
        const SizedBox(height: 5),
        Text(label, style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: isY ? AppColors.ink : AppColors.white, height: 1.3), textAlign: TextAlign.center),
      ])));
  }

  Widget _arrow() => Container(width: 14, height: 72, color: AppColors.cream,
    child: Center(child: Icon(Icons.arrow_forward_ios, size: 9, color: AppColors.dim)));

  Widget _dropZoneEmpty() => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
    Container(width: 52, height: 52, decoration: BoxDecoration(color: AppColors.cream, shape: BoxShape.circle),
      child: Icon(Icons.upload_file, color: AppColors.dim, size: 26)),
    const SizedBox(height: 10),
    Text('TAP TO UPLOAD CV', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 1)),
    const SizedBox(height: 4),
    Text('PDF or Word document', style: TextStyle(fontSize: 11, color: AppColors.dim, fontWeight: FontWeight.w500)),
  ]);

  Widget _filePreview() {
    final isWord = _fileExt == 'docx';
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Container(width: 52, height: 52,
        decoration: BoxDecoration(color: isWord ? AppColors.blue : AppColors.red, shape: BoxShape.circle),
        child: Icon(isWord ? Icons.description : Icons.picture_as_pdf, color: Colors.white, size: 26)),
      const SizedBox(height: 8),
      Text(_fileExt.toUpperCase(), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: AppColors.dim, letterSpacing: 2)),
      const SizedBox(height: 4),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(_fileName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis)),
      const SizedBox(height: 6),
      GestureDetector(onTap: _pickFile,
        child: Text('CHANGE FILE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.blue, decoration: TextDecoration.underline, letterSpacing: 1))),
    ]);
  }

  Widget _processingUI() => Center(child: Padding(padding: const EdgeInsets.all(40),
    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Container(width: 90, height: 90,
        decoration: BoxDecoration(color: AppColors.amber, border: Border.all(color: AppColors.ink, width: 2)),
        child: const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))),
      const SizedBox(height: 28),
      Text(_processingMsg, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 1), textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text('ITSAGO AI is analyzing your CV\nThis may take up to 30 seconds...',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.dim, height: 1.6), textAlign: TextAlign.center),
    ])));

  Widget _gapQAUI() {
    if (_gaps.isEmpty || _gapIndex >= _gaps.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startGenerating());
      return _processingUI();
    }
    final q        = _gaps[_gapIndex];
    final progress = (_gapIndex + 1) / _gaps.length;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Container(height: 6,
            decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.ink, width: 1)),
            child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: progress, child: Container(color: AppColors.amber)))),
          const SizedBox(width: 12),
          Text('${_gapIndex + 1} / ${_gaps.length}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: AppColors.dim)),
        ]),
        const SizedBox(height: 28),
        Container(width: double.infinity,
          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 3)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: double.infinity, padding: const EdgeInsets.all(16), color: q.required ? AppColors.red : AppColors.amber,
              child: Row(children: [
                Container(width: 34, height: 34,
                  decoration: BoxDecoration(color: q.required ? Colors.white : AppColors.ink, shape: BoxShape.circle),
                  child: Center(child: Text('${_gapIndex + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: q.required ? AppColors.red : AppColors.white)))),
                const SizedBox(width: 12),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(q.required ? 'MISSING FROM YOUR CV' : 'QUICK QUESTION', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: q.required ? Colors.white : AppColors.ink, letterSpacing: 1)),
                  Text(q.required ? 'This is required to complete your CV' : 'Optional - skip if you prefer',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: q.required ? Colors.white.withValues(alpha: 0.85) : AppColors.ink.withValues(alpha: 0.6))),
                ]),
              ])),
            Padding(padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(q.question, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.4)),
                const SizedBox(height: 18),
                Container(decoration: BoxDecoration(border: Border.all(color: AppColors.ink, width: 2)),
                  child: TextField(controller: _answerCtrl, maxLines: 4,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.ink),
                    decoration: InputDecoration(hintText: 'Type your answer here...', hintStyle: TextStyle(color: AppColors.dim),
                      border: InputBorder.none, contentPadding: const EdgeInsets.all(14), filled: true, fillColor: AppColors.white))),
              ])),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Row(children: [
                if (!q.required) ...[
                  Expanded(
                    child: GestureDetector(
                      onTap: _skipGap,
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.dim, width: 2)),
                        child: Center(child: Text('SKIP', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.dim, letterSpacing: 1))),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  flex: 2,
                  child: GestureDetector(
                    onTap: _submitAnswer,
                    child: Container(
                      height: 46,
                      color: q.required ? AppColors.red : AppColors.blue,
                      child: Center(child: Text('NEXT', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1))),
                    ),
                  ),
                ),
              ]),
            ),
          ])),
        const SizedBox(height: 20),
        Container(width: double.infinity, padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: AppColors.amber.withValues(alpha: 0.08), border: Border.all(color: AppColors.amber, width: 2)),
          child: Row(children: [
            Icon(Icons.info_outline, color: AppColors.blue, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text('Almost done! We will build your 4 job-ready ATS CV designs right after this.',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.ink, height: 1.4))),
          ])),
      ]));
  }

  Widget _generatingUI() {
    final current = (_genProgress * _visible.length).floor().clamp(0, _visible.length - 1);
    return Center(child: Padding(padding: const EdgeInsets.all(40),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(width: 100, height: 100,
          child: Stack(alignment: Alignment.center, children: [
            Container(width: 100, height: 100, color: AppColors.blue),
            Container(width: 70, height: 70, decoration: BoxDecoration(color: AppColors.amber, shape: BoxShape.circle)),
            Container(width: 40, height: 40, color: AppColors.red),
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3)),
          ])),
        const SizedBox(height: 28),
        Text('BUILDING YOUR DREAM CVS', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.blue, letterSpacing: 2)),
        const SizedBox(height: 6),
        Text('Crafting ${_designNames[_visible[current]]} design...', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.dim, letterSpacing: 1)),
        const SizedBox(height: 24),
        Container(width: double.infinity, height: 10,
          decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.ink, width: 2)),
          child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: _genProgress, child: Container(color: AppColors.blue))),
        const SizedBox(height: 8),
        Text('${(_genProgress * 100).toInt()}%', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.ink)),
        Wrap(alignment: WrapAlignment.center, spacing: 4, runSpacing: 4,

          children: List.generate(_visible.length, (k) {
            final i      = _visible[k];
            final done   = k < current;
            final active = k == current && _genProgress < 1.0;
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: done ? AppColors.blue : active ? AppColors.amber : AppColors.mist,
                border: Border.all(color: AppColors.ink, width: 1)),
              child: Text(_designNames[i], style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900,
                color: done ? AppColors.white : AppColors.ink, letterSpacing: 0.5)));
          })),
      ])));
  }

  Widget _designPickerUI() {
    final tags   = ['CORPORATE', 'CREATIVE', 'UNIVERSAL', 'TECH', 'ENTRY LEVEL', 'CREATIVE'];
    final colors = [const Color(0xFF1C1C3A), const Color(0xFF2E4057), const Color(0xFF333333), AppColors.blue, const Color(0xFF2D6A4F), const Color(0xFF6B2D8B)];
    return Column(children: [
      Container(width: double.infinity, padding: const EdgeInsets.all(16), color: Colors.white,
        child: Column(children: [
          Text('PICK YOUR FAVOURITE LOOK', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppColors.blue, letterSpacing: 2)),
          const SizedBox(height: 6),
          const SizedBox(height: 4),
          Text('Tap a design to preview  -  Select  -  Tap USE to download',
            style: TextStyle(fontSize: 10, color: AppColors.dim), textAlign: TextAlign.center),
          const SizedBox(height: 2),
          Text('Takes about 3 minutes total', style: TextStyle(fontSize: 10, color: AppColors.dim)),
        ])),  // Column + Container
      Expanded(child: ListView.builder(




        itemCount: _visible.length,
        itemBuilder: (ctx, k) {
          final i = _visible[k];
          final isSelected = _selectedDesign == i;
          return GestureDetector(
            onTap: () => setState(() => _selectedDesign = i),
            child: Container(margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(color: Colors.white,
                border: Border.all(color: isSelected ? AppColors.blue : AppColors.ink, width: isSelected ? 3 : 2)),
              child: Column(children: [
                Container(width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: isSelected ? AppColors.blue : colors[i],
                  child: Row(children: [
                    Text(_designNames[i], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
                    const SizedBox(width: 8),
                    Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), color: Colors.white24,
                      child: Text(tags[i], style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1))),
                    const Spacer(),
                    if (isSelected) const Icon(Icons.check_circle, color: Colors.white, size: 18)
                    else Text('TAP TO SELECT', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: Colors.white70, letterSpacing: 1)),
                  ])),
                _cvCardPreview(i),
                Container(width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: isSelected ? AppColors.blue.withValues(alpha: 0.06) : AppColors.mist,
                  child: Row(children: [
                    Text(isSelected ? 'SELECTED  -  TAP AGAIN FOR FULL PREVIEW' : 'TAP TO SELECT THIS DESIGN',
                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: isSelected ? AppColors.blue : AppColors.dim, letterSpacing: 0.8)),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _ATSPreviewPage(
                        data: _optimized, designIndex: i, onSelect: () { Navigator.pop(context); _useDesign(i); }))),
                      child: Icon(isSelected ? Icons.fullscreen : Icons.remove_red_eye, color: isSelected ? AppColors.blue : AppColors.dim, size: 16)),
                  ])),  // Row closes + bottom Container closes
              ]),  // Column children closes
            ),  // outer Container closes
          );  // GestureDetector closes
        },  // itemBuilder closes
      )),  // ListView.builder + Expanded closes
      Container(width: double.infinity, padding: const EdgeInsets.all(16), color: Colors.white,
        child: GestureDetector(
          onTap: () => _useDesign(_selectedDesign, askForReview: true),
          child: Container(width: double.infinity, height: 52,
            decoration: BoxDecoration(color: AppColors.blue, border: Border.all(color: AppColors.ink, width: 2), boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4,4), blurRadius: 0)]),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.check_circle_outline, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Text('USE ${_designNames[_selectedDesign]} DESIGN', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.5)),
            ])))),  // Row + Container + GestureDetector + Container closes
    ]);  // Column closes
  }
  Widget _cvCardPreview(int i) {
    switch (i) {
      case 0: return _execCardPreview();
      case 1: return _specCardPreview();
      case 2: return _minCardPreview();
      case 3: return _gridCardPreview();
      case 4: return _ubuntuCardPreview();
      case 5: return _vividCardPreview();
      default: return _execCardPreview();
    }
  }
  Widget _ubuntuCardPreview() {
    const green = Color(0xFF2D6A4F);
    const lightGreen = Color(0xFF52B788);
    return Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: green, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 2)),
          const SizedBox(height: 3),
          const SizedBox(height: 4),
          Text([_s('email'), _s('phone')].where((v) => v.isNotEmpty).join('  .  '), style: TextStyle(fontSize: 9, color: Colors.grey[600])),
        ])),
      const SizedBox(height: 10),
      Container(width: double.infinity, height: 1, color: lightGreen),
      const SizedBox(height: 10),
      if (_s('summary').isNotEmpty) ...[
        Text('PROFILE', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: green, letterSpacing: 2)),
        const SizedBox(height: 4),
        Text(_s('summary'), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.5)),
        const SizedBox(height: 8),
      ],
      if (_list('skills').isNotEmpty) ...[
        Text('SKILLS', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: green, letterSpacing: 2)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 4, children: _list('skills').take(6).map((s) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          color: lightGreen.withValues(alpha: 0.15),
          child: Text(s, style: TextStyle(fontSize: 9, color: green, fontWeight: FontWeight.w600)))).toList()),
      ],
    ]));
  }

  Widget _vividCardPreview() {
    const purple = Color(0xFF6B2D8B);
    const pink = Color(0xFFE91E8C);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity,
        decoration: BoxDecoration(gradient: LinearGradient(colors: [purple, pink], begin: Alignment.centerLeft, end: Alignment.centerRight)),
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
          const SizedBox(height: 3),
          if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.85), fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text([_s('email'), _s('phone')].where((v) => v.isNotEmpty).join('  .  '), style: TextStyle(fontSize: 9, color: Colors.white.withValues(alpha: 0.7))),
        ])),
      Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[
          Row(children: [Container(width: 16, height: 16, color: pink, child: const SizedBox()), const SizedBox(width: 6), Text('ABOUT ME', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: purple, letterSpacing: 2))]),
          const SizedBox(height: 6),
          Text(_s('summary'), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.5)),
          const SizedBox(height: 10),
        ],
        if (_list('skills').isNotEmpty) ...[
          Row(children: [Container(width: 16, height: 16, color: purple, child: const SizedBox()), const SizedBox(width: 6), Text('SKILLS', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: purple, letterSpacing: 2))]),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: _list('skills').take(6).map((s) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(border: Border.all(color: pink), borderRadius: BorderRadius.circular(12)),
            child: Text(s, style: TextStyle(fontSize: 9, color: purple)))).toList()),
        ],
      ])),
    ]);
  }

  Widget _execCardPreview() {
    const navy = Color(0xFF1C1C3A); const gold = Color(0xFFD4AF37);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, color: navy, padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
          const SizedBox(height: 3), Container(width: 40, height: 2, color: gold), const SizedBox(height: 6),
          if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 11, color: gold, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text([_s('email'), _s('phone'), _s('location')].where((v) => v.isNotEmpty).join('  -  '),
            style: TextStyle(fontSize: 10, color: Colors.white.withValues(alpha: 0.7))),
        ])),
      Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[
          Row(children: [
            Text('PROFESSIONAL SUMMARY', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: navy, letterSpacing: 1.5)),
            const SizedBox(width: 6), Expanded(child: Container(height: 1, color: gold)),
          ]),
          const SizedBox(height: 6),
          Text(_s('summary'), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.5, color: Colors.black87)),
          const SizedBox(height: 10),
        ],
        if (_list('skills').isNotEmpty) ...[
          Row(children: [
            Text('SKILLS', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: navy, letterSpacing: 1.5)),
            const SizedBox(width: 6), Expanded(child: Container(height: 1, color: gold)),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4,
            children: _list('skills').take(6).map((s) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(border: Border.all(color: gold)),
              child: Text(s, style: const TextStyle(fontSize: 9)))).toList()),
        ],
        const SizedBox(height: 4),
      ])),
    ]);
  }

  Widget _specCardPreview() {
    const sidebar = Color(0xFF2E4057); const teal = Color(0xFF048A81);
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(width: 90, color: sidebar, padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').split(' ').first.toUpperCase(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
          if (_s('name').split(' ').length > 1)
            Text(_s('name').split(' ').skip(1).join(' ').toUpperCase(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: teal, letterSpacing: 1)),
          const SizedBox(height: 4), Container(width: 24, height: 2, color: teal), const SizedBox(height: 10),
          Text('SKILLS', style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: teal, letterSpacing: 1)),
          const SizedBox(height: 4),
          ..._list('skills').take(5).map((s) => Padding(padding: const EdgeInsets.only(bottom: 3),
            child: Text(s, style: TextStyle(fontSize: 8, color: Colors.white.withValues(alpha: 0.8)), maxLines: 1, overflow: TextOverflow.ellipsis))),
        ])),
      Expanded(child: Padding(padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 11, color: teal, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (_s('summary').isNotEmpty) Text(_s('summary'), maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.5, color: Colors.black87)),
          const SizedBox(height: 8),
          if (_exp().isNotEmpty) ...[
            Row(children: [Container(width: 3, height: 10, color: teal), const SizedBox(width: 5), Text('EXPERIENCE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: sidebar, letterSpacing: 1))]),
            const SizedBox(height: 4),
            Text((_exp().first['title'] ?? '').toString(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
            Text((_exp().first['company'] ?? '').toString(), style: TextStyle(fontSize: 9, color: teal)),
          ],
        ]))),
    ]));
  }

  Widget _minCardPreview() {
    return Padding(padding: const EdgeInsets.all(16), child: Column(children: [
      Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: 4), textAlign: TextAlign.center),
      const SizedBox(height: 4),
      if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 11, color: Colors.grey[600]), textAlign: TextAlign.center),
      const SizedBox(height: 6),
      Divider(color: Colors.grey[300], thickness: 0.5),
      Text([_s('email'), _s('phone'), _s('location')].where((v) => v.isNotEmpty).join('  .  '), style: TextStyle(fontSize: 10, color: Colors.grey[500]), textAlign: TextAlign.center),
      Divider(color: Colors.grey[300], thickness: 0.5),
      const SizedBox(height: 10),
      if (_s('summary').isNotEmpty) ...[
        Row(children: [const Text('PROFILE', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: 3)), const SizedBox(width: 8), Expanded(child: Divider(color: Colors.grey[300], thickness: 0.5))]),
        const SizedBox(height: 6),
        Text(_s('summary'), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.6, color: Colors.black87)),
      ],
      const SizedBox(height: 8),
      if (_list('skills').isNotEmpty)
        Wrap(spacing: 4, runSpacing: 3, children: _list('skills').take(6).map((s) => Text('$s  .', style: const TextStyle(fontSize: 9, color: Colors.black87))).toList()),
      const SizedBox(height: 4),
    ]));
  }

  Widget _gridCardPreview() {
    const blue = Color(0xFF1565C0); const red = Color(0xFFE53935);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, color: blue, padding: const EdgeInsets.all(14),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.5)),
            const SizedBox(height: 3), Container(width: 30, height: 2, color: red), const SizedBox(height: 4),
            if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 10, color: Colors.white.withValues(alpha: 0.7))),
          ])),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_s('email').isNotEmpty)    Text(_s('email'),    style: TextStyle(fontSize: 9, color: Colors.white.withValues(alpha: 0.7))),
            if (_s('phone').isNotEmpty)    Text(_s('phone'),    style: TextStyle(fontSize: 9, color: Colors.white.withValues(alpha: 0.7))),
            if (_s('location').isNotEmpty) Text(_s('location'), style: TextStyle(fontSize: 9, color: Colors.white.withValues(alpha: 0.7))),
          ]),
        ])),
      Padding(padding: const EdgeInsets.all(14), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_s('summary').isNotEmpty) ...[
            Row(children: [Container(width: 2, height: 11, color: red), const SizedBox(width: 5), Text('SUMMARY', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: blue, letterSpacing: 1))]),
            const SizedBox(height: 5),
            Text(_s('summary'), maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, height: 1.5, color: Colors.black87)),
          ],
          if (_exp().isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(children: [Container(width: 2, height: 11, color: red), const SizedBox(width: 5), Text('EXPERIENCE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: blue, letterSpacing: 1))]),
            const SizedBox(height: 4),
            Text((_exp().first['title'] ?? '').toString(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
            Text((_exp().first['company'] ?? '').toString(), style: TextStyle(fontSize: 9, color: blue, fontWeight: FontWeight.w600)),
          ],
        ])),
        const SizedBox(width: 10),
        Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Container(width: 2, height: 11, color: red), const SizedBox(width: 5), Text('SKILLS', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: blue, letterSpacing: 1))]),
          const SizedBox(height: 5),
          ..._list('skills').take(5).map((s) => Container(margin: const EdgeInsets.only(bottom: 3), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3), color: const Color(0xFFF0F0F0),
            child: Text(s, style: const TextStyle(fontSize: 9), maxLines: 1, overflow: TextOverflow.ellipsis))),
        ])),
      ])),
    ]);
  }

  Widget _downloadUI() {
    final labels   = ['Executive', 'Spectrum', 'Minimal', 'Grid', 'Ubuntu', 'Vivid'];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: double.infinity, padding: const EdgeInsets.all(20), color: AppColors.blue,
          child: Row(children: [
            Container(width: 48, height: 48, decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: Icon(Icons.check_circle, color: AppColors.blue, size: 26)),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('YOUR JOB-READY CV IS SET!', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
              Text(_freeBuild
                  ? '${labels[_selectedDesign]} design - ready to send'
                  : '${labels[_selectedDesign]} design - ATS-optimized', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.amber)),
            ])),
          ])),
        const SizedBox(height: 16),
        Text('YOUR CV PREVIEW', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 2)),
        const SizedBox(height: 10),
        Container(width: double.infinity,
          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6, offset: const Offset(0, 3))]),
          child: _cvCardPreview(_selectedDesign)),
        const SizedBox(height: 24),
        Text('SAVE & SEND YOUR CV', style: AppText.title.copyWith(color: AppColors.blue, letterSpacing: 2)),
        const SizedBox(height: 12),
        _dlOption(Icons.picture_as_pdf, 'SAVE AS PDF',         'Best for sending to employers and job portals', AppColors.red,  _downloadPDF),
        const SizedBox(height: 12),
        _dlOption(Icons.description,    'SAVE AS WORD (.DOCX)', 'Best if you want to make personal edits first', AppColors.blue, _downloadWord),
        const SizedBox(height: 20),

        if (_hasScores) ...[_transformationCard(), AppWidgets.aiDisclaimer(), const SizedBox(height: 12)],

        // - SHARE BUTTONS -
        GestureDetector(onTap: _share,
          child: Container(width: double.infinity, height: 50,
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.share, color: AppColors.ink, size: 18),
              const SizedBox(width: 8),
              Text('SHARE CV', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 10),
        GestureDetector(onTap: _shareWhatsApp,
          child: Container(width: double.infinity, height: 50,
            decoration: BoxDecoration(color: const Color(0xFF25D366), border: Border.all(color: AppColors.ink, width: 2), boxShadow: [AppShadows.hard3]),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 24, height: 24,
                decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: Center(child: Icon(Icons.chat_rounded, color: const Color(0xFF25D366), size: 14))),
              const SizedBox(width: 10),
              Text('SHARE ON WHATSAPP', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 14),
        const SizedBox(height: 14),
        GestureDetector(
          onTap: () => setState(() {
            _file = null; _fileName = ''; _fileExt = '';
            _extracted = {}; _gaps = []; _gapIndex = 0;
            _optimized = {}; _pdfs.clear(); _selectedDesign = 0;
            _state = _S.upload;
          }),
          child: Container(width: double.infinity, padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.dim, width: 1)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.refresh, color: AppColors.dim, size: 15),
              const SizedBox(width: 8),
              Text('OPTIMISE ANOTHER CV', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.dim, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 20),
      ]));
  }

  Widget _dlOption(IconData icon, String title, String subtitle, Color color, VoidCallback onTap) =>
    GestureDetector(onTap: onTap,
      child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2)),
        child: Row(children: [
          Container(width: 48, height: 48, decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 22)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 1)),
            const SizedBox(height: 3),
            Text(subtitle, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: AppColors.dim)),
          ])),
          Icon(Icons.download, color: AppColors.dim, size: 20),
        ])));

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'docx'], allowMultiple: false);
    if (result != null && result.files.isNotEmpty) {
      final f = result.files.first;
      setState(() { _file = File(f.path!); _fileName = f.name; _fileExt = f.extension?.toLowerCase() ?? ''; _docErrorType = null; _docErrorMsg = null; });
    }
  }

  static const _uploadKey    = 'cv_upload_timestamps';
  static const _weeklyLimit   = 2;

  Future<int> _getRemainingUploads() async {
    final prefs   = await SharedPreferences.getInstance();
    final raw     = prefs.getStringList(_uploadKey) ?? [];
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    final recent  = raw.map((s) => DateTime.parse(s))
                      .where((d) => d.isAfter(weekAgo)).length;
    return (_weeklyLimit - recent).clamp(0, _weeklyLimit);
  }

  Future<bool> _checkWeeklyLimit() async {
    final prefs     = await SharedPreferences.getInstance();
    final raw       = prefs.getStringList(_uploadKey) ?? [];
    final now       = DateTime.now();
    final weekAgo   = now.subtract(const Duration(days: 7));
    // Keep only uploads from the last 7 days
    final recent    = raw.map((s) => DateTime.parse(s))
                        .where((d) => d.isAfter(weekAgo)).toList();
    if (recent.length >= _weeklyLimit) {
      // Find when the oldest one expires
      recent.sort();
      final nextUnlock = recent.first.add(const Duration(days: 7));
      final hoursLeft  = nextUnlock.difference(now).inHours;
      // Schedule reminder notification
      await _scheduleUnlockNotification(nextUnlock);
      // Show limit dialog
      if (mounted) {
        showDialog(context: context, barrierDismissible: false,
          builder: (dlg) => Dialog(backgroundColor: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(color: Colors.white,
                border: Border.all(color: AppColors.ink, width: 2),
                boxShadow: const [AppShadows.hard4]),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(width: double.infinity, padding: const EdgeInsets.all(14),
                  color: AppColors.amber,
                  child: Row(children: [
                    const Icon(Icons.lock_clock, color: AppColors.ink, size: 22),
                    const SizedBox(width: 10),
                    Text('WEEKLY LIMIT REACHED',
                      style: AppText.title.copyWith(color: AppColors.ink)),
                  ])),
                Padding(padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    Container(width: double.infinity, padding: const EdgeInsets.all(16),
                      color: AppColors.cream,
                      child: Column(children: [
                        Text('2 / 2', style: TextStyle(fontSize: 36,
                          fontWeight: FontWeight.w900, color: AppColors.ink)),
                        Text('CVs used this week',
                          style: AppText.caption.copyWith(color: AppColors.dim)),
                      ])),
                    const SizedBox(height: 16),
                    Text(hoursLeft < 24
                      ? 'You can upload again in  hours.'
                      : 'You can upload again in  day.',
                      style: AppText.body.copyWith(height: 1.5),
                      textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    Text('We will remind you when your uploads reset.',
                      style: AppText.caption.copyWith(color: AppColors.dim),
                      textAlign: TextAlign.center),
                    const SizedBox(height: 20),
                    GestureDetector(
                      onTap: () => Navigator.pop(dlg),
                      child: Container(width: double.infinity, height: 46,
                        decoration: const BoxDecoration(
                          color: AppColors.blue, border: AppBorders.ink2,
                          boxShadow: [AppShadows.hard3]),
                        child: Center(child: Text('GOT IT',
                          style: AppText.button)))),
                  ])),
              ]))));
      }
      return false;
    }
    // Record this upload
    recent.add(now);
    await prefs.setStringList(_uploadKey,
      recent.map((d) => d.toIso8601String()).toList());
    return true;
  }

  Future<void> _scheduleUnlockNotification(DateTime unlockTime) async {
    try {
      final notif = FlutterLocalNotificationsPlugin();
      const android = AndroidNotificationDetails(
        'cv_unlock', 'CV Upload Reset',
        channelDescription: 'Notifies when weekly CV uploads reset',
        importance: Importance.high, priority: Priority.high,
        color: AppColors.amber);
      const details = NotificationDetails(android: android);
      // Cancel any existing unlock notification
      await notif.cancel(999);
      final tzLoc = tz.local;
      final scheduled = tz.TZDateTime.from(unlockTime, tzLoc);
      await notif.zonedSchedule(
        999,
        'Your CV uploads are back!',
        'You have 2 new CV uploads ready. Build your job-ready ATS CV now.',
        scheduled, details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle);
    } catch (e) { appLog('Unlock notification failed: $e'); }
  }

  Future<void> _startProcessing() async {
    if (_file == null) return;
    // Check weekly upload limit
    final allowed = await _checkWeeklyLimit();
    if (!allowed) { setState(() => _state = _S.upload); return; }
    setState(() { _state = _S.processing; _processingMsg = 'Reading your CV...'; });
    try {
      if (_fileExt == 'pdf') {
        final bytes = await _file!.readAsBytes();
        setState(() => _processingMsg = 'ITSAGO AI is analyzing your CV...');
        await _extractFromPDF(bytes);
      } else {
        final text = _extractDocxText(await _file!.readAsBytes());
        setState(() => _processingMsg = 'ITSAGO AI is analyzing your CV...');
        await _extractFromText(text);
      }
      setState(() { _state = _S.gapQA; _gapIndex = 0; _answerCtrl.clear(); });
      if (_gaps.isEmpty) _startGenerating();
    } on _NotCVException catch (e) {
      setState(() { _state = _S.upload; _docErrorType = e.docType; _docErrorMsg = e.message; _file = null; _fileName = ''; _fileExt = ''; });
    } catch (e) { _err('Could not read your CV: $e', network: true); }
  }

  String _extractDocxText(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final doc     = archive.findFile('word/document.xml');
      if (doc == null) return '';
      return utf8.decode(doc.content as List<int>)
        .replaceAll(RegExp(r'<w:br[^>]*/>'), '\n').replaceAll(RegExp(r'<w:p[ >]'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll('&amp;', '&').replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll(RegExp(r'\s+'), ' ').trim();
    } catch (_) { return ''; }
  }

  Future<void> _extractFromPDF(Uint8List bytes) async {
    final response = await CloudFunctionService.callClaude(
      model: _kClaudeModel, maxTokens: 2500,
      messages: [{'role': 'user', 'content': [
        {'type': 'document', 'source': {'type': 'base64', 'media_type': 'application/pdf', 'data': base64Encode(bytes)}},
        {'type': 'text', 'text': _extractPrompt},
      ]}]);
    _parseExtractionMap(response);
  }

  Future<void> _extractFromText(String text) async {
    final response = await CloudFunctionService.callClaude(
      model: _kClaudeModel, maxTokens: 2500,
      messages: [{'role': 'user', 'content': 'CV content:\n\n$text\n\n$_extractPrompt'}]);
    _parseExtractionMap(response);
  }

  static const _extractPrompt = '''
You are a strict CV/resume validation and extraction specialist.

STEP 1 - DOCUMENT VALIDATION (mandatory, non-negotiable):
Carefully examine this document. A genuine CV or resume contains: applicant personal details, work experience history, education background, professional skills - structured for job applications.

Common non-CV documents to reject: bank statements, invoices, payslips, tax documents, contracts, ID documents, letters, reports, receipts, medical records, utility bills, insurance documents.

If this document is NOT a genuine CV or resume, respond ONLY with this exact JSON and nothing else:
{"error":"NOT_CV","documentType":"[2-4 word description]","message":"[One clear sentence]"}

STEP 2 - CV EXTRACTION (only proceed here if document passed Step 1):
Extract ALL information. NEVER drop certifications, achievements, awards, or courses.
Return ONLY valid JSON, no markdown:
{
  "extractedData": {
    "name":"","email":"","phone":"","location":"","linkedin":"",
    "website":"","headline":"","summary":"",
    "experience":[{"title":"","company":"","duration":"","bullets":["",""]}],
    "education":[{"degree":"","institution":"","year":""}],
    "skills":[],"certifications":[],"achievements":[],"awards":[],"languages":[]
  },
  "gaps":[{"field":"fieldName","question":"Specific question asking for exact details","required":false}]
}
IMPORTANT: Always extract certifications and achievements even if buried in the CV.
EXPERIENCE FORMAT: For each role, write 3-4 short bullet points (not one paragraph) covering what the person actually did and achieved there - based only on what's in the document, never invented. If the source CV already has bullet points, split them out as-is. If it's written as a paragraph, break it into 3-4 separate bullet points at natural points (responsibilities, achievements, tools/skills used). If there's genuinely only enough detail for 1-2 bullets, that's fine - never pad with filler.
GRADUATE RULE: If the person has no formal work experience, look for and extract: academic projects, final year projects, WIL placements, internships, volunteer work, part-time jobs, extracurricular activities, SRC membership, sports teams. Put these in the experience array formatted professionally, as bullets.
If email or phone is missing add required:true. CRITICAL: Be specific - for education ask qualification+institution+year, for experience ask jobtitle+company+duration, never ask vague questions like what is your background.
Max 5 gaps. Return ONLY the JSON.''';


  void _parseExtractionMap(Map<String, dynamic> body) {
    final raw    = (body['content'][0]['text'] as String).replaceAll('`json', '').replaceAll('`', '').trim();
    final parsed = jsonDecode(raw);
    if (parsed['error'] == 'NOT_CV') throw _NotCVException(parsed['documentType'] ?? 'Unknown', parsed['message'] ?? 'Not a CV');
    _extracted   = parsed['extractedData'] ?? {};
    final gapList = parsed['gaps'] as List<dynamic>? ?? [];
    _gaps = gapList.map((g) => _Gap(field: g['field'] ?? '', question: g['question'] ?? '', required: g['required'] ?? false)).toList();
  }


  void _skipGap()  { _answerCtrl.clear(); _nextGap(); }

  void _submitAnswer() {
    final ans = _answerCtrl.text.trim();
    if (ans.isNotEmpty) { _gaps[_gapIndex].answer = ans; _extracted[_gaps[_gapIndex].field] = ans; }
    _answerCtrl.clear();
    _nextGap();
  }

  void _nextGap() {
    if (_gapIndex < _gaps.length - 1) { setState(() => _gapIndex++); }
    else { _validateAndGenerate(); }
  }

  void _validateAndGenerate() {
    final email = (_extracted['email'] ?? '').toString().trim();
    final phone = (_extracted['phone'] ?? '').toString().trim();
    if (email.isEmpty && phone.isEmpty) {
      _showContactDialog('We need at least your email address or phone number to build a complete CV. Employers need a way to contact you.', true);
      return;
    }
    if (email.isEmpty) {
      _showContactDialog('Your CV is missing an email address. Employers need this to contact you - please add it.', true);
      return;
    }
    if (phone.isEmpty) {
      _showContactDialog('Your CV is missing a phone number. Add it so employers can reach you easily.', false);
      return;
    }
    _startGenerating();
  }

  Future<void> _showContactDialog(String message, bool isEmail) async {
    final val = await showDialog<String>(context: context, barrierDismissible: false,
      builder: (_) => ContactDetailDialog(message: message, isEmail: isEmail));
    if (val == null || !mounted) return;
    _extracted[isEmail ? 'email' : 'phone'] = val;
    _validateAndGenerate();
  }

  /// PDF/Word generation for the current CV and chosen design.
  CvDocuments get _docs => CvDocuments(_optimized, designIndex: _selectedDesign);
  String _s(String k, [String fb = '']) => _docs.s(k, fb);
  List<String> _list(String k) => _docs.list(k);
  List<Map<String, dynamic>> _exp() => _docs.exp();
  Uint8List _buildDocx() => _docs.docx();
  List<Future<Uint8List> Function()> get _designGens =>
      [for (var i = 0; i < CvDocuments.designCount; i++) () => _docs.pdf(i)];

  /// Renders the given designs into [_pdfs] locally (no AI call). Slots
  /// that aren't rendered stay empty. Progress runs from [from] to 1.0.
  Future<void> _renderDesigns(List<int> which, {double from = 0.0}) async {
    final gens = _designGens;
    _pdfs
      ..clear()
      ..addAll(List<Uint8List>.filled(gens.length, Uint8List(0)));
    for (int k = 0; k < which.length; k++) {
      final i = which[k];
      try {
        _pdfs[i] = await gens[i]();
      } catch (e) {
        throw Exception('Design ${_designNames[i]} failed: $e');
      }
      if (!mounted) return;
      setState(() => _genProgress = from + ((k + 1) / which.length) * (1 - from));
      // Let the progress bar paint between the heavy PDF builds.
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// "Build your CV" path: no AI, no upload. Renders the designs straight
  /// from the form data. Kept out of the Revamp session so the two never mix.
  Future<void> _generateFreeDesigns() async {
    setState(() { _state = _S.generating; _genProgress = 0.0; });
    try {
      await _renderDesigns(_freeDesigns);
      if (mounted) setState(() => _state = _S.designPicker);
    } catch (e) {
      _err('Could not create your CV designs: $e', network: true);
    }
  }

  Future<void> _startGenerating() async {
    setState(() { _state = _S.generating; _genProgress = 0.0; });
    try {
      await _optimizeWithAI();
      if (!mounted) return;
      setState(() => _genProgress = 0.08);
      // Score the original and the revamped CV together, on one rubric,
      // while the designs render - so before/after is a fair comparison.
      final scoring = ATSScoringService.compare(
        originalCv: _cvText(_extracted),
        revampedCv: _cvText(_optimized),
        jobTitle:   _s('headline'),
      );
      await _renderDesigns(const [0, 1, 2, 3, 4, 5], from: 0.08);
      final scores = await scoring;
      _optimized.removeWhere((k, _) => k.startsWith('score'));
      if (scores != null) {
        _optimized['scoreBefore']        = scores.before.score;
        _optimized['scoreAfter']         = scores.after.score;
        _optimized['scoreBeforeDetails'] = scores.before.toJson();
        _optimized['scoreAfterDetails']  = scores.after.toJson();
      }
      _savedCvId = null; // a new revamp is a new CV
      if (!mounted) return;
      setState(() => _state = _S.designPicker);
      _saveSession();
      if (scores != null && mounted) {
        // The glow-up reveal: before -> after, then back here to pick a design.
        Navigator.of(context).push(MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => CvGlowUpScreen(
            before: scores.before.score,
            after:  scores.after.score,
            tips:   scores.after.quickWins)));
      }
    } catch (e) { _err('Could not create your CVs: $e', network: true); }
  }

  /// CV content as text for scoring (without our own score fields).
  String _cvText(Map<String, dynamic> m) => jsonEncode(Map.of(m)
    ..removeWhere((k, _) => k.startsWith('score') || k == 'atsScore'));

  int  get _scoreBefore => (_optimized['scoreBefore'] as num?)?.toInt() ?? 0;
  int  get _scoreAfter  => (_optimized['scoreAfter']  as num?)?.toInt() ?? 0;
  /// Only revamps that were fairly scored show a before/after comparison.
  bool get _hasScores   => !_freeBuild &&
      _optimized['scoreBefore'] != null && _optimized['scoreAfter'] != null;

  ATSScore? _scoreFrom(String key) {
    final m = _optimized[key];
    if (m is! Map) return null;
    try { return ATSScore.fromJson(Map<String, dynamic>.from(m)); }
    catch (_) { return null; }
  }

  /// Saves the CV the person actually chose (that design's PDF + Word) to
  /// My CVs. Runs when they pick a design. Picking another design later
  /// updates the same entry rather than adding a duplicate.
  Future<void> _saveToMyCvs() async {
    try {
      if (FirebaseAuth.instance.currentUser == null) return;
      final i = _selectedDesign;
      if (i >= _pdfs.length || _pdfs[i].isEmpty) return;
      if (!await CVStorageService.hasConsent()) {
        await CVStorageService.recordConsent();
      }
      final pdf  = _pdfs[i];
      final docx = _buildDocx();

      final existing = _savedCvId;
      if (existing != null &&
          await CVStorageService.updateCVDesign(existing,
              designIndex: i, optimisedPdfBytes: pdf, optimisedDocxBytes: docx)) {
        return;
      }

      final summary = _s('summary');
      _savedCvId = await CVStorageService.saveCVRecord(
        company:            _s('name', 'My CV'),
        jobTitle:           _s('headline'),
        beforeScore:        _hasScores ? _scoreFrom('scoreBeforeDetails') : null,
        afterScore:         _hasScores ? _scoreFrom('scoreAfterDetails')  : null,
        originalPdfBytes:   (!_freeBuild && _file != null) ? await _file!.readAsBytes() : null,
        optimisedPdfBytes:  pdf,
        optimisedDocxBytes: docx,
        designIndex:        i,
        cvName:             _s('name'),
        cvHeadline:         _s('headline'),
        cvSkills:           _list('skills').take(6).toList(),
        cvSummary:          summary.length > 150 ? '${summary.substring(0, 150)}...' : summary,
        source:             _freeBuild ? 'build' : 'revamp',
      );
      if (!_freeBuild) _saveSession();
    } catch (e) { appLog('Saving CV to My CVs failed: $e'); }
  }

  Future<void> _optimizeWithAI() async {
    final answers = _gaps.where((g) => g.answer != null).map((g) => '${g.field}: ${g.answer ?? ''}').join('\n');
    final response = await CloudFunctionService.callClaude(
      model: _kClaudeModel, maxTokens: 2500,
      messages: [{'role': 'user', 'content':
        'You are an ATS CV optimizer and expert CV writer. Rewrite this CV to maximise ATS score AND make the candidate sound strong, capable and confident.\nOriginal data: ${jsonEncode(_extracted)}\nAdditional answers: $answers\nReturn ONLY valid JSON with these fields: name, headline, email, phone, location, linkedin, summary, experience, education, skills, certifications, achievements, awards, languages.\nEXPERIENCE FORMAT: Each experience entry must be {"title":"","company":"","duration":"","bullets":["","",""]} - 3 to 4 short, punchy bullet points per role, NOT a single paragraph. Rewrite existing bullets/description text into this bullet format, strengthening the wording, without inventing achievements that aren\'t supported by the original data or answers.\nSTRONGER LANGUAGE RULE: Rewrite weak, passive or vague phrasing into confident, ownership-taking language. Replace phrases like "responsible for", "helped with", "assisted in", "worked on", "involved in", "duties included" with strong verbs that show the person DID and OWNED the work: led, drove, delivered, built, managed, resolved, improved, launched, coordinated, achieved, streamlined, grew. Where the original data has a number, percentage, timeframe or scale (team size, budget, volume, time saved), keep and foreground it - numbers make someone sound stronger. Never invent numbers or achievements that are not supported by the original data or answers - strengthen the WORDING, not the facts.\nCRITICAL: Preserve ALL certifications achievements and awards.\nGRADUATE RULE: Use academic projects WIL volunteer for experience if no formal work.\nSUMMARY RULE: Write a compelling, confident 2-3 sentence summary that sounds like a capable professional, not a job description - never leave blank.\nHEADLINE RULE: Make the headline sound like a strong professional title/positioning statement, not just a job title copy-paste.\nUse strong action verbs to start every bullet. Return ONLY the JSON.'}]);


    if (response['type'] == 'error') throw Exception('Optimization failed');
    final raw = CloudFunctionService.extractText(response).replaceAll('`json', '').replaceAll('`', '').trim();
    _optimized = jsonDecode(raw);
  }


  /// Generating/previewing a CV always stays free - this is the one gate
  /// for every way the finished file can leave the app (download, share,
  /// WhatsApp), so nobody can bypass the paywall by tapping "share"
  /// instead of "download".
  /// "USE [DESIGN]" / "USE THIS": Premium starts here. Free users see
  /// their generated designs, but the paywall opens as soon as they pick
  /// one to use. The download buttons stay gated too, as a backstop.
  bool _openingDesign = false;
  Future<void> _useDesign(int i, {bool askForReview = false}) async {
    if (_openingDesign) return;
    setState(() => _selectedDesign = i);
    _openingDesign = true;
    // Both paths are Premium now: people build their CV for free, then the
    // paywall opens when they choose a design to use.
    final allowed =
        await Paywall.ensureAccess(context, PaywallFeature.cvDownload);
    _openingDesign = false;
    if (!allowed || !mounted) return;
    Analytics.cvDesignChosen(_designNames[i], _freeBuild);
    setState(() => _state = _S.download);
    // Save exactly the design they chose to My CVs (in the background).
    unawaited(_saveToMyCvs());
    if (askForReview) ReviewService.onCVGenerated();
  }

  Future<bool> _canExport() async {
    if (!mounted) return false;
    return Paywall.ensureAccess(context, PaywallFeature.cvDownload);
  }

  Future<void> _downloadPDF() async {
    if (_pdfs.isEmpty) return;
    if (!await _canExport()) return;
    Analytics.cvExported('pdf', _freeBuild);
    try {
      final dir  = await _saveDir();
      final name = '${_safeName()}_CV_${_designNames[_selectedDesign]}_${_ts()}.pdf';
      await File('${dir.path}/$name').writeAsBytes(_pdfs[_selectedDesign]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(Platform.isIOS ? 'PDF saved to Files > On My iPhone > ITSAGO' : 'PDF saved to Downloads', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        backgroundColor: AppColors.blue, duration: const Duration(seconds: 3)));
      }
    } catch (e) { _err('Could not save PDF: $e'); }
  }

  Future<void> _downloadWord() async {
    if (_optimized.isEmpty) return;
    if (!await _canExport()) return;
    Analytics.cvExported('word', _freeBuild);
    try {
      final dir  = await _saveDir();
      final name = '${_safeName()}_CV_${_designNames[_selectedDesign]}_${_ts()}.docx';
      await File('${dir.path}/$name').writeAsBytes(_buildDocx());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(Platform.isIOS ? 'Word document saved to Files > On My iPhone > ITSAGO' : 'Word document saved to Downloads', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        backgroundColor: AppColors.blue, duration: const Duration(seconds: 3)));
      }
    } catch (e) { _err('Could not save Word document: $e'); }
  }

  Future<void> _share() async {
    if (_pdfs.isEmpty) return;
    if (!await _canExport()) return;
    Analytics.cvExported('share', _freeBuild);
    try {
      final tmp  = await getTemporaryDirectory();
      final file = File('${tmp.path}/${_safeName()}_CV.pdf');
      await file.writeAsBytes(_pdfs[_selectedDesign]);
      await Share.shareXFiles([XFile(file.path)], subject: '${_s('name')} - CV', text: 'My job-ready ATS CV built with ITSAGO AI.');
    } catch (e) { if (mounted) _err('Could not share: $e'); }
  }

  Future<void> _shareWhatsApp() async {
    if (_pdfs.isEmpty) return;
    if (!await _canExport()) return;
    Analytics.cvExported('whatsapp', _freeBuild);
    try {
      final tmp  = await getTemporaryDirectory();
      final file = File('${tmp.path}/${_safeName()}_CV.pdf');
      await file.writeAsBytes(_pdfs[_selectedDesign]);
      final before = _scoreBefore;
      final after  = _scoreAfter;
      await Share.shareXFiles(
        [XFile(file.path)],
        subject: '${_s('name')} - Job-Ready ATS CV',
        text: !_hasScores || after <= before
            ? 'I made my CV job-ready with ITSAGO AI. '
              'Make yours: ${StoreConfig.shareLink}'
            : 'My CV went from $before% to $after% with ITSAGO AI! '
              'Download the free app to build your job-ready ATS CV: '
              '${StoreConfig.shareLink}',
      );
    } catch (e) { if (mounted) _err('Could not share: $e'); }
  }

  Future<Directory> _saveDir() async {
    if (Platform.isAndroid) { final d = Directory('/storage/emulated/0/Download'); if (await d.exists()) return d; }
    return getApplicationDocumentsDirectory();
  }

  String _safeName() => _s('name').replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
  String _ts()       => DateTime.now().millisecondsSinceEpoch.toString();


  /// Before/after ATS score, both measured on the same rubric. Honest: if
  /// the revamp didn't raise the score, it says the CV was already strong
  /// rather than inventing an improvement.
  Widget _transformationCard() {
    final before   = _scoreBefore;
    final after    = _scoreAfter;
    final gain     = after - before;
    final improved = gain > 0;
    final next     = _scoreFrom('scoreAfterDetails')?.quickWins ?? const [];

    Widget scoreBox(String label, int value, Color fill, Color labelColor, Color border) =>
      Expanded(child: Column(children: [
        Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: labelColor, letterSpacing: 2)),
        const SizedBox(height: 8),
        Container(width: 76, height: 76,
          decoration: BoxDecoration(color: fill, border: Border.all(color: border, width: 2)),
          child: Center(child: Text('$value',
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Colors.white)))),
        const SizedBox(height: 6),
        Container(width: double.infinity, height: 8, margin: const EdgeInsets.symmetric(horizontal: 4),
          color: Colors.white12,
          child: FractionallySizedBox(alignment: Alignment.centerLeft,
            widthFactor: (value / 100).clamp(0.0, 1.0),
            child: Container(color: fill))),
      ]));

    return Container(width: double.infinity,
      decoration: const BoxDecoration(color: AppColors.ink, border: AppBorders.ink2, boxShadow: [AppShadows.hard4]),
      child: Column(children: [
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          color: AppColors.blue,
          child: const Row(children: [
            Icon(Icons.trending_up_rounded, color: Colors.white, size: 20),
            SizedBox(width: 10),
            Text('YOUR ATS SCORE', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.5)),
          ])),
        Padding(padding: const EdgeInsets.all(20), child: Column(children: [
          Row(children: [
            scoreBox('BEFORE', before, AppColors.red, AppColors.dim, Colors.white24),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Column(children: [
              const Icon(Icons.arrow_forward_rounded, color: AppColors.amber, size: 28),
              const SizedBox(height: 4),
              Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                color: improved ? AppColors.blue : AppColors.dim,
                child: Text(improved ? '+$gain' : '=',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white))),
            ])),
            scoreBox('AFTER', after, AppColors.blue, AppColors.amber, AppColors.amber),
          ]),
          const SizedBox(height: 16),
          Container(width: double.infinity, padding: const EdgeInsets.all(14),
            color: AppColors.amber,
            child: Column(children: [
              Text(improved
                  ? '${ATSScoringService.gradeFor(after)} ATS MATCH - UP $gain POINTS'
                  : 'YOUR CV WAS ALREADY STRONG',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.ink, letterSpacing: 0.5),
                textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(improved
                  ? 'Both versions were scored the same way - your CV went from $before% to $after%.'
                  : 'We polished the wording and layout. Both versions were scored the same way.',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.ink.withValues(alpha: 0.7)),
                textAlign: TextAlign.center),
            ])),
          if (next.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.tips_and_updates_rounded, color: AppColors.amber, size: 14),
              const SizedBox(width: 8),
              Expanded(child: Text('To score even higher: ${next.first}',
                style: const TextStyle(fontSize: 11, color: Colors.white70, height: 1.4))),
            ]),
          ],
        ])),
      ]));
  }

  Widget _successUI() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Celebration header
        Container(width: double.infinity, padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(color: AppColors.blue, border: AppBorders.ink2, boxShadow: [AppShadows.hard4]),
          child: Column(children: [
            Container(width: 72, height: 72,
              decoration: const BoxDecoration(color: AppColors.amber, shape: BoxShape.circle),
              child: const Icon(Icons.check_rounded, color: AppColors.ink, size: 40)),
            const SizedBox(height: 16),
            Text('YOUR CV IS READY!', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text('Saved to your Downloads folder', style: TextStyle(fontSize: 12, color: Colors.white70), textAlign: TextAlign.center),
          ])),
        const SizedBox(height: 20),
        if (_hasScores) ...[_transformationCard(), AppWidgets.aiDisclaimer(), const SizedBox(height: 12)],
        // Share on WhatsApp - viral button
        GestureDetector(onTap: _shareWhatsApp,
          child: Container(width: double.infinity, height: 56,
            decoration: BoxDecoration(color: const Color(0xFF25D366), border: Border.all(color: AppColors.ink, width: 2), boxShadow: [AppShadows.hard4]),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 28, height: 28, decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: Center(child: Icon(Icons.chat_rounded, color: const Color(0xFF25D366), size: 16))),
              const SizedBox(width: 12),
              Text('SHARE ON WHATSAPP', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 10),
        GestureDetector(onTap: _share,
          child: Container(width: double.infinity, height: 46,
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.share, color: AppColors.ink, size: 16),
              const SizedBox(width: 8),
              Text('SHARE CV', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 20),
        GestureDetector(
          onTap: () => setState(() {
            _file = null; _fileName = ''; _fileExt = '';
            _extracted = {}; _gaps = []; _gapIndex = 0;
            _optimized = {}; _pdfs.clear(); _selectedDesign = 0;
            _state = _S.upload;
          }),
          child: Container(width: double.infinity, padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppColors.cream, border: Border.all(color: AppColors.dim, width: 1)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.refresh, color: AppColors.dim, size: 15),
              const SizedBox(width: 8),
              Text('OPTIMISE ANOTHER CV', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.dim, letterSpacing: 1)),
            ]))),
        const SizedBox(height: 20),
      ]));
  }

  /// Shows a failure without technical detail (that's debug-only). For
  /// steps that need the internet ([network]), says plainly when the
  /// phone is offline.
  Future<void> _err(String msg, {bool network = false}) async {
    if (!mounted) return;
    setState(() => _state = _S.upload);
    final offline = network && !await NetworkCheck.isOnline(timeout: const Duration(seconds: 2));
    if (!mounted) return;
    final text = offline
        ? 'You\'re offline. Connect to mobile data or Wi-Fi and try again.'
        : kDebugMode ? msg : '${msg.split(':').first}. Please try again.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      backgroundColor: AppColors.red, duration: const Duration(seconds: 4)));
  }


}


class _NotCVException implements Exception {
  final String docType;
  final String message;
  _NotCVException(this.docType, this.message);
}

class _ATSPreviewPage extends StatelessWidget {
  final Map<String, dynamic> data;
  final int designIndex;
  final VoidCallback onSelect;
  const _ATSPreviewPage({required this.data, required this.designIndex, required this.onSelect});

  String _s(String k, [String fb = '']) => (data[k] ?? fb).toString();
  List<String> _list(String k) { final v = data[k]; return v is List ? v.map((e) => e.toString()).toList() : []; }
  List<Map<String,dynamic>> _exp() { final v = data['experience']; return v is List ? v.map((e) => Map<String,dynamic>.from(e)).toList() : []; }
  String _contact() => [_s('email'),_s('phone'),_s('location')].where((v) => v.isNotEmpty).join('  -  ');
  List<String> _bullets(Map<String,dynamic> e) { final b = e['bullets']; if (b is List && b.isNotEmpty) return b.map((x) => x.toString()).toList(); final d = e['description']; return d != null && d.toString().isNotEmpty ? [d.toString()] : []; }

  static const _names = ['EXECUTIVE','SPECTRUM','MINIMAL','GRID','UBUNTU','VIVID'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(child: Column(children: [
        Container(height: 60, color: AppColors.ink, child: Row(children: [
          GestureDetector(onTap: () => Navigator.pop(context),
            child: Container(width: 60, height: 60, color: AppColors.red, child: const Icon(Icons.arrow_back, color: Colors.white))),
          Expanded(child: Center(child: Text('${_names[designIndex]} PREVIEW', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)))),
          GestureDetector(onTap: onSelect,
            child: Container(width: 110, height: 60, color: AppColors.blue, child: const Center(child: Text('USE THIS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1))))),
        ])),
        Expanded(child: SingleChildScrollView(child: Container(margin: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 8, offset: const Offset(0,4))]),
          child: _preview()))),
      ])));
  }

  Widget _preview() {
    switch (designIndex) {
      case 0: return _execP();
      case 1: return _specP();
      case 2: return _minP();
      case 3: return _gridP();
      case 4: return _ubuntuP();
      case 5: return _vividP();
      default: return _execP();
    }
  }

  Widget _execP() {
    const navy = Color(0xFF1C1C3A); const gold = Color(0xFFD4AF37);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, color: navy, padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 3)),
        const SizedBox(height: 4), Container(width: 50, height: 3, color: gold), const SizedBox(height: 8),
        if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: gold, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6), Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.7))),
      ])),
      Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[_eH('PROFESSIONAL SUMMARY', gold, navy), const SizedBox(height: 8), Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.6, color: Colors.black87)), const SizedBox(height: 18)],
        if (_exp().isNotEmpty) ...[_eH('PROFESSIONAL EXPERIENCE', gold, navy), const SizedBox(height: 10),
          ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((e['title']??'').toString().toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            Text('${e['company']}  |  ${e['duration']}', style: TextStyle(fontSize: 11, color: Colors.grey[600], fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            ..._bullets(e).take(3).map((b) => Padding(padding: const EdgeInsets.only(bottom: 2), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('- ', style: TextStyle(color: gold, fontSize: 11)),
              Expanded(child: Text(b, style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.black87))),
            ]))),
          ])))],
        if (_list('certifications').isNotEmpty) ...[_eH('CERTIFICATIONS', gold, navy), const SizedBox(height: 8),
          ..._list('certifications').map((c) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [Container(width: 6, height: 6, color: gold), const SizedBox(width: 8), Expanded(child: Text(c, style: const TextStyle(fontSize: 11)))])))],
        if (_list('achievements').isNotEmpty) ...[const SizedBox(height: 10), _eH('ACHIEVEMENTS & AWARDS', gold, navy), const SizedBox(height: 8),
          ..._list('achievements').map((a) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [Container(width: 6, height: 6, color: gold), const SizedBox(width: 8), Expanded(child: Text(a, style: const TextStyle(fontSize: 11)))])))],
        if (_list('skills').isNotEmpty) ...[const SizedBox(height: 10), _eH('CORE COMPETENCIES', gold, navy), const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: _list('skills').map((s) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), decoration: BoxDecoration(border: Border.all(color: gold)), child: Text(s, style: const TextStyle(fontSize: 10)))).toList())],
      ])),
    ]);
  }

  Widget _eH(String t, Color accent, Color titleC) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(t, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: titleC, letterSpacing: 2)),
    const SizedBox(height: 3), Container(height: 1, color: accent),
  ]);

  Widget _specP() {
    const sidebar = Color(0xFF2E4057); const teal = Color(0xFF048A81);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, color: sidebar, padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
        const SizedBox(height: 4), Container(width: 36, height: 3, color: teal), const SizedBox(height: 6),
        if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.7))),
        const SizedBox(height: 8), Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.6))),
      ])),
      if (_list('skills').isNotEmpty)
        Container(color: const Color(0xFFEEF2F6), padding: const EdgeInsets.all(14),
          child: Wrap(spacing: 6, runSpacing: 4, children: _list('skills').take(8).map((s) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), color: teal, child: Text(s, style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600)))).toList())),
      Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[_spH2('ABOUT ME', teal), const SizedBox(height: 8), Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.6, color: Colors.black87)), const SizedBox(height: 16)],
        if (_exp().isNotEmpty) ...[_spH2('EXPERIENCE', teal), const SizedBox(height: 10),
          ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 3, height: 48, color: teal, margin: const EdgeInsets.only(right: 10, top: 2)),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((e['title']??'').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              Text('${e['company']}  -  ${e['duration']}', style: TextStyle(fontSize: 11, color: teal, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              ..._bullets(e).take(3).map((b) => Text('- $b', style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.black87))),
            ])),
          ])))],
        if (_list('certifications').isNotEmpty) ...[_spH2('CERTIFICATIONS', teal), const SizedBox(height: 8),
          ..._list('certifications').map((c) => Text('- $c', style: const TextStyle(fontSize: 11, color: Colors.black87)))],
      ])),
    ]);
  }

  Widget _spH2(String t, Color c) => Row(children: [Container(width: 4, height: 14, color: c), const SizedBox(width: 8), Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF2E4057), letterSpacing: 1.5))]);

  Widget _minP() => Padding(padding: const EdgeInsets.all(24), child: Column(children: [
    Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 5), textAlign: TextAlign.center),
    const SizedBox(height: 6),
    if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: Colors.grey[600]), textAlign: TextAlign.center),
    const SizedBox(height: 8),
    Divider(color: Colors.grey[300], thickness: 0.5),
    Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.grey[500]), textAlign: TextAlign.center),
    Divider(color: Colors.grey[300], thickness: 0.5),
    const SizedBox(height: 16),
    if (_s('summary').isNotEmpty) ...[_mH2('PROFILE'), const SizedBox(height: 8), Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.7, color: Colors.black87)), const SizedBox(height: 16)],
    if (_exp().isNotEmpty) ...[_mH2('EXPERIENCE'), const SizedBox(height: 10),
      ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 80, child: Text((e['duration']??'').toString(), style: TextStyle(fontSize: 10, color: Colors.grey[500]))),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((e['title']??'').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          Text((e['company']??'').toString(), style: TextStyle(fontSize: 11, color: Colors.grey[500])),
          ..._bullets(e).take(3).map((b) => Text('- $b', style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.black87))),
        ])),
      ])))],
    if (_list('certifications').isNotEmpty) ...[_mH2('CERTIFICATIONS'), const SizedBox(height: 8),
      ..._list('certifications').map((c) => Text('- $c', style: const TextStyle(fontSize: 11, color: Colors.black87)))],
    if (_list('skills').isNotEmpty) ...[_mH2('SKILLS'), const SizedBox(height: 8),
      Wrap(spacing: 4, runSpacing: 4, children: _list('skills').map((s) => Text('$s  .', style: const TextStyle(fontSize: 11, color: Colors.black87))).toList())],
  ]));

  Widget _mH2(String t) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(t, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 3)),
    const SizedBox(height: 3), Divider(color: Colors.grey[300], height: 1),
  ]);

  Widget _gridP() {
    const blue = Color(0xFF1565C0); const red = Color(0xFFE53935);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, color: blue, padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
        const SizedBox(height: 4), Container(width: 40, height: 3, color: red), const SizedBox(height: 6),
        if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.7))),
        const SizedBox(height: 6), Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.7))),
      ])),
      Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[_gH2('SUMMARY', blue, red), const SizedBox(height: 8), Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.6, color: Colors.black87)), const SizedBox(height: 16)],
        if (_exp().isNotEmpty) ...[_gH2('EXPERIENCE', blue, red), const SizedBox(height: 10),
          ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text((e['title']??'').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
              Text((e['duration']??'').toString(), style: TextStyle(fontSize: 10, color: Colors.grey[500])),
            ]),
            Text((e['company']??'').toString(), style: TextStyle(fontSize: 11, color: blue, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            ..._bullets(e).take(3).map((b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 4, height: 4, color: red, margin: const EdgeInsets.only(top: 5, right: 6)),
              Expanded(child: Text(b, style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.black87))),
            ])),
          ])))],
        if (_list('certifications').isNotEmpty) ...[_gH2('CERTIFICATIONS', blue, red), const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: _list('certifications').map((s) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), color: Colors.grey[100], child: Text(s, style: const TextStyle(fontSize: 10)))).toList())],
        if (_list('achievements').isNotEmpty) ...[const SizedBox(height: 10), _gH2('ACHIEVEMENTS', blue, red), const SizedBox(height: 8),
          ..._list('achievements').map((a) => Text('- $a', style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.black87)))],
        if (_list('skills').isNotEmpty) ...[const SizedBox(height: 10), _gH2('SKILLS', blue, red), const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: _list('skills').map((s) => Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), color: Colors.grey[100], child: Text(s, style: const TextStyle(fontSize: 10)))).toList())],
      ])),
    ]);
  }

  Widget _ubuntuP() {
    const green = Color(0xFF2D6A4F);
    const lightGreen = Color(0xFF52B788);
    return Padding(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity, padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: green, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 2)),
          const SizedBox(height: 4),
          if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: green, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.grey[600])),
        ])),
      const SizedBox(height: 16),
      Container(width: double.infinity, height: 1, color: lightGreen),
      const SizedBox(height: 16),
      if (_s('summary').isNotEmpty) ...[
        Text('PROFILE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: green, letterSpacing: 2)),
        const SizedBox(height: 6),
        Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.6)),
        const SizedBox(height: 16),
      ],
      if (_exp().isNotEmpty) ...[
        Text('EXPERIENCE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: green, letterSpacing: 2)),
        const SizedBox(height: 8),
        ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((e['title']??'').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          Text('${e['company']}  -  ${e['duration']}', style: TextStyle(fontSize: 11, color: green, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          ..._bullets(e).take(3).map((b) => Text('- $b', style: const TextStyle(fontSize: 11, height: 1.4))),
        ]))),
        const SizedBox(height: 8),
      ],
      if (_list('skills').isNotEmpty) ...[
        Text('SKILLS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: green, letterSpacing: 2)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: _list('skills').map((s) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          color: lightGreen.withValues(alpha: 0.15),
          child: Text(s, style: TextStyle(fontSize: 11, color: green, fontWeight: FontWeight.w600)))).toList()),
      ],
    ]));
  }

  Widget _vividP() {
    const purple = Color(0xFF6B2D8B);
    const pink = Color(0xFFE91E8C);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: double.infinity,
        decoration: BoxDecoration(gradient: LinearGradient(colors: [purple, pink], begin: Alignment.centerLeft, end: Alignment.centerRight)),
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_s('name').toUpperCase(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 2)),
          const SizedBox(height: 4),
          if (_s('headline').isNotEmpty) Text(_s('headline'), style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.85))),
          const SizedBox(height: 6),
          Text(_contact(), style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.7))),
        ])),
      Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[
          Row(children: [Container(width: 16, height: 16, color: pink), const SizedBox(width: 8), Text('ABOUT ME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: purple, letterSpacing: 2))]),
          const SizedBox(height: 8),
          Text(_s('summary'), style: const TextStyle(fontSize: 12, height: 1.6)),
          const SizedBox(height: 16),
        ],
        if (_exp().isNotEmpty) ...[
          Row(children: [Container(width: 16, height: 16, color: purple), const SizedBox(width: 8), Text('EXPERIENCE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: purple, letterSpacing: 2))]),
          const SizedBox(height: 10),
          ..._exp().map((e) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((e['title']??'').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            Text('${e['company']}  -  ${e['duration']}', style: TextStyle(fontSize: 11, color: pink, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            ..._bullets(e).take(3).map((b) => Text('- $b', style: const TextStyle(fontSize: 11, height: 1.4))),
          ]))),
        ],
        if (_list('skills').isNotEmpty) ...[
          Row(children: [Container(width: 16, height: 16, color: pink), const SizedBox(width: 8), Text('SKILLS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: purple, letterSpacing: 2))]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: _list('skills').map((s) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(border: Border.all(color: pink), borderRadius: BorderRadius.circular(12)),
            child: Text(s, style: TextStyle(fontSize: 11, color: purple)))).toList()),
        ],
      ])),
    ]);
  }
  Widget _gH2(String t, Color b, Color r) => Row(children: [
    Container(width: 3, height: 13, color: r), const SizedBox(width: 6),
    Text(t, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: b, letterSpacing: 1.5)),
  ]);
}

/// Asks for a missing email or phone number before generating a CV.
/// Owns (and disposes) its text controller and validates inline.
class ContactDetailDialog extends StatefulWidget {
  const ContactDetailDialog({super.key, required this.message, required this.isEmail});
  final String message;
  final bool isEmail;

  /// Null when valid, otherwise a short message to show under the field.
  static String? validate(String value, {required bool isEmail}) {
    final v = value.trim();
    if (v.isEmpty) return isEmail ? 'Enter your email address' : 'Enter your phone number';
    if (isEmail) {
      return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$').hasMatch(v)
          ? null : 'That doesn\'t look like an email address';
    }
    final digits = v.replaceAll(RegExp(r'[^0-9]'), '');
    final ok = RegExp(r'^\+?[0-9 ()\-]+$').hasMatch(v) && digits.length >= 9 && digits.length <= 15;
    return ok ? null : 'Enter a phone number, e.g. 071 234 5678';
  }

  @override
  State<ContactDetailDialog> createState() => _ContactDetailDialogState();
}

class _ContactDetailDialogState extends State<ContactDetailDialog> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  void _submit() {
    final err = ContactDetailDialog.validate(_ctrl.text, isEmail: widget.isEmail);
    if (err != null) { setState(() => _error = err); return; }
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final isEmail = widget.isEmail;
    return Dialog(backgroundColor: Colors.transparent,
      child: SingleChildScrollView(child: Container(
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: AppColors.ink, width: 2), boxShadow: const [AppShadows.hard4]),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: double.infinity, padding: const EdgeInsets.all(14), color: AppColors.red,
            child: Row(children: [
              const Icon(Icons.warning_rounded, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Flexible(child: Text(isEmail ? 'EMAIL REQUIRED' : 'PHONE REQUIRED',
                style: AppText.title.copyWith(color: Colors.white))),
            ])),
          Padding(padding: const EdgeInsets.all(20),
            child: Column(children: [
              Text(widget.message, style: AppText.body.copyWith(height: 1.5)),
              const SizedBox(height: 16),
              TextField(
                controller: _ctrl,
                autofocus: true,
                keyboardType: isEmail ? TextInputType.emailAddress : TextInputType.phone,
                autofillHints: [isEmail ? AutofillHints.email : AutofillHints.telephoneNumber],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                onChanged: (_) { if (_error != null) setState(() => _error = null); },
                style: const TextStyle(fontSize: 13, color: AppColors.ink),
                decoration: AppDecorations.inputDecoration(
                  isEmail ? 'EMAIL' : 'PHONE',
                  hint: isEmail ? 'your@email.com' : '071 234 5678').copyWith(errorText: _error)),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: AppWidgets.secondaryButton(
                  label: 'GO BACK', height: 48, onTap: () => Navigator.pop(context))),
                const SizedBox(width: 12),
                Expanded(child: AppWidgets.primaryButton(
                  label: 'ADD & CONTINUE', height: 48, color: AppColors.blue, onTap: _submit)),
              ]),
            ])),
        ]))));
  }
}
