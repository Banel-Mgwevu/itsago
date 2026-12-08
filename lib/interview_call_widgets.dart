import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Live captions on the interview call screen.
///
/// High contrast (white on near-black, well above WCAG AA 4.5:1 over any
/// video), follows the system text size (capped at 2x so it can't cover
/// the whole call), and is read out as one block by screen readers.
class InterviewCaptionBox extends StatelessWidget {
  const InterviewCaptionBox({
    super.key,
    required this.speaker,
    required this.text,
    required this.yourTurn,
  });

  /// Who the text belongs to, e.g. the interviewer's name.
  final String speaker;
  final String text;

  /// The candidate is answering: the label reads "QUESTION" instead.
  final bool yourTurn;

  static const Color background = Color(0xE6000000); // 90% black

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context).clamp(minScaleFactor: 1, maxScaleFactor: 2);
    final label = yourTurn ? 'QUESTION' : speaker.toUpperCase();
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scaler),
      child: Semantics(
        container: true,
        label: '${yourTurn ? 'Question' : speaker}: $text',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
          decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: AppText.label.copyWith(color: yourTurn ? Colors.white : AppColors.amber, fontSize: 10)),
              const SizedBox(height: 4),
              Text(text,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body.copyWith(color: Colors.white, fontSize: 15, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round call-control button (mic, captions, done, leave): a 54dp
/// circle, comfortably over the 48dp minimum tap target, with its label
/// underneath. [toggled] makes it a switch for screen readers.
class CallControlButton extends StatelessWidget {
  const CallControlButton({
    super.key,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.label,
    required this.onTap,
    this.wide = false,
    this.toggled,
  });

  final IconData icon;
  final Color background;
  final Color foreground;
  final String label;
  final VoidCallback? onTap;
  final bool wide;

  /// Non-null for on/off controls such as captions.
  final bool? toggled;

  static const double size = 54;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        enabled: onTap != null,
        toggled: toggled,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: wide ? 72 : size,
              height: size,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(size / 2),
                border: AppBorders.ink2,
                boxShadow: const [AppShadows.hard3]),
              child: Icon(icon, color: foreground, size: 24)),
            const SizedBox(height: 6),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
                style: AppText.caption.copyWith(color: Colors.white, fontSize: 11)),
          ]),
        ),
      );
}
