import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import 'interviewer_characters.dart';
import 'interviewer_monitor.dart';

/// Settings: choose which interviewer appears in video interviews. Only
/// reachable when more than one valid character is installed.
class CharacterPickerScreen extends StatefulWidget {
  const CharacterPickerScreen({super.key, this.characters, this.onSelected});

  /// Injectable for tests.
  final InterviewerCharacters? characters;

  /// Called after a choice is saved (e.g. analytics).
  final void Function(String id)? onSelected;

  @override
  State<CharacterPickerScreen> createState() => _CharacterPickerScreenState();
}

class _CharacterPickerScreenState extends State<CharacterPickerScreen> {
  late final InterviewerCharacters _chars = widget.characters ?? InterviewerCharacters();
  List<InterviewerCharacterOption>? _options;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final options = await _chars.available();
    final saved = await _chars.selectedId();
    if (!mounted) return;
    setState(() {
      _options = options;
      _selected = options.any((o) => o.id == saved) ? saved : options.first.id;
    });
  }

  Future<void> _choose(InterviewerCharacterOption o) async {
    if (o.id == _selected) return;
    HapticFeedback.selectionClick();
    setState(() => _selected = o.id);
    await _chars.select(o.id);
    (widget.onSelected ?? const FirebaseInterviewerMonitor().characterSelected)(o.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${o.name} will interview you next time.'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(children: [
        AppWidgets.header(
          title: 'INTERVIEWER',
          context: context,
          leading: Semantics(
            button: true,
            label: 'Back',
            child: SizedBox(width: 48, height: 48, child: Center(child: AppWidgets.backButton(context))))),
        Expanded(
          child: options == null
              ? const Center(child: CircularProgressIndicator(color: AppColors.ink))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                  children: [
                    Text('Choose who interviews you in video interviews.', style: AppText.body),
                    const SizedBox(height: 16),
                    for (final o in options) ...[
                      _tile(o),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
        ),
      ]),
    );
  }

  Widget _tile(InterviewerCharacterOption o) {
    final on = o.id == _selected;
    return Semantics(
      selected: on,
      button: true,
      label: 'Interviewer ${o.name}${on ? ', selected' : ''}',
      excludeSemantics: true,
      onTap: () => _choose(o),
      child: InkWell(
        onTap: () => _choose(o),
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.ink, width: on ? 3 : 2),
            boxShadow: const [AppShadows.hard3]),
          child: Row(children: [
            Container(
              width: 40, height: 40,
              color: on ? AppColors.amber : AppColors.light,
              child: const Icon(Icons.person_rounded, color: AppColors.ink)),
            const SizedBox(width: 14),
            Expanded(child: Text(o.name, style: AppText.title)),
            Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: AppColors.ink),
          ]),
        ),
      ),
    );
  }
}
