import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import 'interviewer_flags.dart';
import 'sprite/character_pack_loader.dart';
import 'vector/vector_character.dart';

/// One interviewer the user can pick.
class InterviewerCharacterOption {
  const InterviewerCharacterOption({required this.id, required this.name, required this.kind});
  final String id;
  final String name;
  final InterviewerRendererKind kind;
}

/// The interviewers installed on this device and the user's choice.
///
/// The built-in vector Lizzy is always available. Sprite packs are offered
/// only when the `animated_interviewer_renderer` flag is `sprite`, and
/// placeholder packs never are. The choice is a local preference only.
class InterviewerCharacters {
  InterviewerCharacters({CharacterPackLoader? loader, InterviewerFlags? flags})
      : _loader = loader ?? CharacterPackLoader(),
        _flags = flags ?? InterviewerFlags();

  static const String prefKey = 'interviewer_character_id';
  static const VectorCharacter builtIn = VectorCharacter.lizzy;

  final CharacterPackLoader _loader;
  final InterviewerFlags _flags;

  CharacterPackLoader get loader => _loader;

  /// Every interviewer the user may choose from (built-in first).
  Future<List<InterviewerCharacterOption>> available() async {
    final options = [
      InterviewerCharacterOption(id: builtIn.id, name: builtIn.name, kind: InterviewerRendererKind.vector),
    ];
    if (_flags.renderer != InterviewerRendererKind.sprite) return options;
    for (final p in await _loader.discover()) {
      if (p.id == builtIn.id) continue; // the built-in id is reserved
      options.add(InterviewerCharacterOption(id: p.id, name: p.manifest.name, kind: InterviewerRendererKind.sprite));
    }
    return options;
  }

  /// Show a picker only when there is a real choice.
  Future<bool> hasChoice() async => (await available()).length > 1;

  /// The saved choice, or null if none (or prefs unavailable).
  Future<String?> selectedId() async {
    try {
      return (await SharedPreferences.getInstance()).getString(prefKey);
    } catch (e) {
      appLog('Interviewer: could not read character choice - $e');
      return null;
    }
  }

  Future<void> select(String id) async {
    try {
      await (await SharedPreferences.getInstance()).setString(prefKey, id);
    } catch (e) {
      appLog('Interviewer: could not save character choice - $e');
    }
  }
}
