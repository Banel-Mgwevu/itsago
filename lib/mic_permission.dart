import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:record/record.dart';

import 'app_theme.dart';

/// Checked before an interview starts. Uses the recorder's own permission
/// check (the same one the answer recorder uses): it asks the first time,
/// and works on iOS, where permission_handler's microphone check is
/// compiled out and would always say "denied".
class MicPermission {
  MicPermission._();

  /// Replaceable in tests.
  static Future<bool> Function() check = _recorderCheck;

  static Future<bool> _recorderCheck() async {
    final rec = AudioRecorder();
    try {
      return await rec.hasPermission();
    } catch (_) {
      return false;
    } finally {
      rec.dispose().catchError((_) {});
    }
  }

  /// True if the microphone can be used. Otherwise shows a friendly dialog
  /// with "Open Settings" and returns false, so the interview doesn't start.
  static Future<bool> ensure(BuildContext context) async {
    if (await check()) return true;
    if (!context.mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (dlg) => AlertDialog(
        title: Text('Turn on your microphone', style: AppText.title.copyWith(color: AppColors.ink)),
        content: Text(
          "ITSAGO needs your microphone to hear your answers and give you "
          "feedback. Turn it on for ITSAGO in Settings, then come back and "
          "start your interview.",
          style: AppText.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlg),
            child: const Text('Not now')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.blue),
            onPressed: () {
              Navigator.pop(dlg);
              openAppSettings();
            },
            child: const Text('Open Settings')),
        ],
      ),
    );
    return false;
  }
}
