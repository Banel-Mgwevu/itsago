import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/interviewer_flags.dart';

void main() {
  InterviewerFlags flags(Map<String, Object?> v) => InterviewerFlags(source: MapFlagSource(v));

  group('InterviewerFlags', () {
    test('local defaults: animated on, vector renderer, Anam off', () {
      final f = flags({});
      expect(f.animatedEnabled, isTrue);
      expect(f.renderer, InterviewerRendererKind.vector);
      expect(f.anamEnabled, isFalse);
      expect(f.mode, InterviewerMode.animated);
    });

    test('defaults map matches the documented defaults', () {
      expect(InterviewerFlags.defaults, {
        'animated_interviewer_enabled': true,
        'animated_interviewer_renderer': 'vector',
        'avatar_interviewer_enabled': false,
      });
    });

    test('Remote Config unavailable (no Firebase) falls back to defaults', () {
      // In tests Firebase is not initialised: the real source must not throw.
      final f = InterviewerFlags(source: const RemoteConfigFlagSource());
      expect(f.mode, InterviewerMode.animated);
      expect(f.renderer, InterviewerRendererKind.vector);
    });

    test('animated wins over Anam', () {
      expect(flags({'avatar_interviewer_enabled': true}).mode, InterviewerMode.animated);
    });

    test('Anam only when animated is off and Anam is on', () {
      expect(flags({'animated_interviewer_enabled': false, 'avatar_interviewer_enabled': true}).mode,
          InterviewerMode.anam);
      expect(flags({'animated_interviewer_enabled': false}).mode, InterviewerMode.voice);
    });

    test('string values from Remote Config are parsed', () {
      expect(flags({'animated_interviewer_enabled': 'false'}).animatedEnabled, isFalse);
      expect(flags({'animated_interviewer_enabled': 'TRUE'}).animatedEnabled, isTrue);
      expect(flags({'animated_interviewer_renderer': 'Sprite'}).renderer, InterviewerRendererKind.sprite);
    });

    test('invalid values fall back to safe defaults', () {
      final f = flags({
        'animated_interviewer_enabled': 'maybe',
        'animated_interviewer_renderer': '3d',
        'avatar_interviewer_enabled': 42,
      });
      expect(f.animatedEnabled, isTrue);
      expect(f.renderer, InterviewerRendererKind.vector);
      expect(f.anamEnabled, isFalse);
    });
  });
}
