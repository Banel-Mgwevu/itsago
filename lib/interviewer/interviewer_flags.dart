import 'package:firebase_remote_config/firebase_remote_config.dart';

/// Which interviewer an interview uses.
enum InterviewerMode {
  /// Locally rendered animated interviewer (free, on-device).
  animated,

  /// Paid live avatar (Anam). Dormant: only used if the animated
  /// interviewer is switched off remotely and Anam is switched on.
  anam,

  /// Classic voice-only interviewer with question cards.
  voice,
}

enum InterviewerRendererKind {
  vector,
  sprite;

  static InterviewerRendererKind? tryParse(String? raw) => switch (raw?.trim().toLowerCase()) {
        'vector' => InterviewerRendererKind.vector,
        'sprite' => InterviewerRendererKind.sprite,
        _ => null,
      };
}

/// Reads raw flag values. Production reads Remote Config; tests use a map.
abstract class FlagSource {
  /// Returns the remote value for [key], or null if there is none (not
  /// fetched, never set on the server, or Remote Config unavailable).
  Object? read(String key);
}

/// Remote Config, treating "static" (nothing fetched or set) as missing so
/// local defaults always apply, and never throwing (e.g. Firebase not
/// initialised).
class RemoteConfigFlagSource implements FlagSource {
  const RemoteConfigFlagSource();

  @override
  Object? read(String key) {
    try {
      final v = FirebaseRemoteConfig.instance.getValue(key);
      if (v.source == ValueSource.valueStatic) return null;
      return v.asString();
    } catch (_) {
      return null;
    }
  }
}

class MapFlagSource implements FlagSource {
  MapFlagSource(this.values);
  final Map<String, Object?> values;
  @override
  Object? read(String key) => values[key];
}

/// Feature flags for the interviewer. Every flag has a local default, so
/// the animated interviewer works on first launch and offline. Invalid
/// remote values fall back to the defaults.
class InterviewerFlags {
  InterviewerFlags({FlagSource? source}) : _source = source ?? const RemoteConfigFlagSource();

  final FlagSource _source;

  static const String animatedEnabledKey = 'animated_interviewer_enabled';
  static const String rendererKey = 'animated_interviewer_renderer';
  static const String anamEnabledKey = 'avatar_interviewer_enabled';

  static const bool defaultAnimatedEnabled = true;
  static const InterviewerRendererKind defaultRenderer = InterviewerRendererKind.vector;
  static const bool defaultAnamEnabled = false;

  /// Local defaults, also registered with Remote Config at start-up.
  static const Map<String, Object> defaults = {
    animatedEnabledKey: defaultAnimatedEnabled,
    rendererKey: 'vector',
    anamEnabledKey: defaultAnamEnabled,
  };

  bool get animatedEnabled => _bool(animatedEnabledKey, defaultAnimatedEnabled);
  bool get anamEnabled => _bool(anamEnabledKey, defaultAnamEnabled);
  InterviewerRendererKind get renderer =>
      InterviewerRendererKind.tryParse(_source.read(rendererKey)?.toString()) ?? defaultRenderer;

  /// The animated interviewer wins; Anam only runs if it is switched off
  /// and Anam is explicitly switched on. Available to every user (free and
  /// Premium) - no subscription check here.
  InterviewerMode get mode {
    if (animatedEnabled) return InterviewerMode.animated;
    if (anamEnabled) return InterviewerMode.anam;
    return InterviewerMode.voice;
  }

  bool _bool(String key, bool fallback) {
    final raw = _source.read(key);
    if (raw is bool) return raw;
    final s = raw?.toString().trim().toLowerCase();
    return switch (s) {
      'true' || '1' || 'yes' || 'on' => true,
      'false' || '0' || 'no' || 'off' => false,
      _ => fallback,
    };
  }
}
