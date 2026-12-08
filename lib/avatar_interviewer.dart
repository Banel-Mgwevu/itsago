import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'app_log.dart';
import 'remote_config_service.dart';

enum AvatarState { idle, connecting, live, failed, ended }

/// The interviewer as a live talking video avatar (Anam).
///
/// The avatar runs in a WebView (Anam's JS SDK, bundled with the app in
/// assets/avatar). The app stays in charge of the interview: it tells the
/// avatar exactly what to say with [say], and the avatar never hears the
/// person - the app's own recorder keeps the microphone for answers.
///
/// Everything fails soft: if the avatar can't connect or drops mid-call,
/// [say] returns false and the interview carries on with the normal
/// voice-only interviewer.
class AvatarInterviewer {
  AvatarInterviewer({required this.questionCount});

  final int questionCount;

  final ValueNotifier<AvatarState> state = ValueNotifier(AvatarState.idle);

  /// True while the avatar is talking (drives the "speaking" ring in the UI).
  final ValueNotifier<bool> speaking = ValueNotifier(false);

  /// The interviewer's name for this session (from the server).
  String name = 'Lizzy';

  /// Monthly video-interview allowance (set by the server). When it's
  /// used up, [monthlyLimitReached] is true and the interview runs in
  /// voice mode.
  bool monthlyLimitReached = false;
  int? monthlyLimit;
  int? monthlyUsed;

  WebViewController? _controller;
  WebViewController? get controller => _controller;

  Completer<void>? _loaded;
  Completer<void>? _ready;
  final Map<String, Completer<bool>> _pending = {};
  int _seq = 0;
  bool _disposed = false;

  bool get isLive => state.value == AvatarState.live && !_disposed;

  /// Whether to try the avatar at all (remote kill switch).
  static bool get enabled => RemoteConfigService.avatarInterviewerEnabled;

  /// Starts the avatar session. Resolves true once she's on screen and
  /// ready to talk, false if anything went wrong (the caller then uses
  /// the voice-only interviewer).
  Future<bool> connect({Duration timeout = const Duration(seconds: 20)}) async {
    if (_disposed) return false;
    // Create the WebView first so the screen can mount it while the
    // session starts (some platforms only play WebRTC video on-screen).
    _controller = _createController();
    state.value = AvatarState.connecting;
    try {
      await _connect().timeout(timeout);
      // Ended/skipped while connecting.
      if (_disposed || state.value != AvatarState.connecting) return false;
      state.value = AvatarState.live;
      appLog('Avatar: live ($name)');
      return true;
    } catch (e) {
      appLog('Avatar: connect failed - $e');
      _fail();
      return false;
    }
  }

  Future<void> _connect() async {
    _loaded = Completer<void>();
    _ready = Completer<void>();

    // Fetch the session token while the page loads.
    final tokenFuture = FirebaseFunctions.instance
        .httpsCallable('createAvatarSession',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 20)))
        .call({'questions': questionCount});
    // A refused token (e.g. this month's video interviews are used up)
    // ends the wait straight away instead of after the page loads.
    unawaited(tokenFuture.then((_) {}, onError: (Object e) {
      if (e is FirebaseFunctionsException &&
          e.code == 'resource-exhausted' &&
          e.message == 'avatar_monthly_limit') {
        monthlyLimitReached = true;
        final d = e.details;
        if (d is Map) monthlyLimit = (d['limit'] as num?)?.toInt();
      }
      if (_loaded?.isCompleted == false) _loaded!.completeError(e);
    }));

    final html = await _buildPage();
    final controller = _controller!;
    await controller.loadHtmlString(html,
        // An https origin gives the page a secure context (needed for
        // WebRTC). Nothing is fetched from this address.
        baseUrl: 'https://itsago-2654e.web.app/');
    await _loaded!.future;

    final res = await tokenFuture;
    final data = Map<String, dynamic>.from(res.data as Map);
    final token = data['sessionToken'] as String?;
    if (token == null || token.isEmpty) throw StateError('no session token');
    name = (data['name'] as String?)?.trim().isNotEmpty == true
        ? data['name'] as String : name;
    monthlyLimit = (data['monthlyLimit'] as num?)?.toInt();
    monthlyUsed  = (data['monthlyUsed']  as num?)?.toInt();

    // Gave up already (timed out / left the screen)? Don't start a billed
    // session nobody will see.
    if (_disposed || state.value != AvatarState.connecting) return;
    await controller.runJavaScript('window.itsago.start(${jsonEncode(token)});');
    await _ready!.future;
  }

  static Future<String> _buildPage() async {
    final page = await rootBundle.loadString('assets/avatar/interviewer.html');
    final sdk = await rootBundle.loadString('assets/avatar/anam.js');
    return page.replaceFirst('/*__ANAM_SDK__*/', sdk);
  }

  WebViewController _createController() {
    late final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true,
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }
    final c = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0E0F16))
      ..addJavaScriptChannel('ItsagoBridge', onMessageReceived: (m) => _onMessage(m.message));
    final platform = c.platform;
    if (platform is AndroidWebViewController) {
      // Let her voice play without a tap.
      platform.setMediaPlaybackRequiresUserGesture(false);
    }
    return c;
  }

  void _onMessage(String raw) {
    Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return;
    }
    final id = msg['id'] as String?;
    switch (msg['type']) {
      case 'loaded':
        if (_loaded?.isCompleted == false) _loaded!.complete();
      case 'ready':
        if (_ready?.isCompleted == false) _ready!.complete();
      case 'speechStart':
        speaking.value = true;
      case 'speechEnd':
        speaking.value = false;
        _resolve(id, msg['reason'] != 'not-ready' && msg['reason'] != 'closed');
      case 'speechError':
        speaking.value = false;
        _resolve(id, false);
      case 'error':
        appLog('Avatar: ${msg['message']}');
        if (_ready?.isCompleted == false) {
          _ready!.completeError(StateError('${msg['message']}'));
        } else {
          _fail();
        }
      case 'closed':
        appLog('Avatar: connection closed (${msg['reason']} ${msg['details']})');
        if (_ready?.isCompleted == false) {
          _ready!.completeError(StateError('closed before ready'));
        } else if (state.value == AvatarState.live) {
          _fail();
        }
      case 'log':
        appLog('Avatar JS: ${msg['message']}');
    }
  }

  void _resolve(String? id, bool ok) {
    final c = id == null ? null : _pending.remove(id);
    if (c != null && !c.isCompleted) c.complete(ok);
  }

  void _fail() {
    if (_disposed) return;
    state.value = AvatarState.failed;
    speaking.value = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _pending.clear();
    _controller?.runJavaScript('window.itsago && window.itsago.stop();')
        .catchError((_) {});
  }

  /// Has the avatar say [text]. Resolves when she has finished speaking:
  /// true if she said it, false if the avatar isn't available (the caller
  /// should then speak it some other way).
  Future<bool> say(String text) async {
    if (!isLive || _controller == null) return false;
    final id = 'u${++_seq}';
    final c = Completer<bool>();
    _pending[id] = c;
    // Backstop beyond the page's own cap, in case the bridge goes quiet.
    final words = text.trim().split(RegExp(r'\s+')).length;
    final backstop = Duration(milliseconds: (words / 2.6 * 1000 * 2).round() + 10000);
    try {
      await _controller!.runJavaScript(
          'window.itsago.say(${jsonEncode(text)}, ${jsonEncode(id)});');
    } catch (e) {
      appLog('Avatar: say failed - $e');
      _pending.remove(id);
      return false;
    }
    return c.future.timeout(backstop, onTimeout: () {
      appLog('Avatar: say timed out - moving on');
      _pending.remove(id);
      speaking.value = false;
      return true; // she was probably still heard; don't repeat it
    });
  }

  /// Cuts her off mid-sentence (e.g. the person tapped to answer early).
  void hush() {
    _controller?.runJavaScript('window.itsago.hush();').catchError((_) {});
  }

  /// Ends the call (stops billing straight away).
  Future<void> end() async {
    if (state.value == AvatarState.ended) return;
    state.value = AvatarState.ended;
    speaking.value = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _pending.clear();
    try {
      await _controller?.runJavaScript('window.itsago && window.itsago.stop();');
    } catch (_) {}
  }

  void dispose() {
    if (_disposed) return;
    unawaited(end());
    _disposed = true;
    if (_loaded?.isCompleted == false) _loaded!.completeError(StateError('disposed'));
    if (_ready?.isCompleted == false) _ready!.completeError(StateError('disposed'));
    // Swallow the errors above if nobody is awaiting them.
    _loaded?.future.catchError((_) {});
    _ready?.future.catchError((_) {});
  }
}

/// Shows the avatar's video. Place it once [AvatarInterviewer.connect]
/// has started (the controller exists from then on).
class AvatarView extends StatelessWidget {
  const AvatarView({super.key, required this.avatar});
  final AvatarInterviewer avatar;

  @override
  Widget build(BuildContext context) {
    final c = avatar.controller;
    if (c == null) return const ColoredBox(color: Color(0xFF0E0F16));
    return WebViewWidget(controller: c);
  }
}
