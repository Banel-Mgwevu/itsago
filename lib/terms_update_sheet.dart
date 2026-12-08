import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'consent_service.dart';
import 'legal_versions.dart';
import 'privacy_policy_detail_screen.dart';
import 'terms_screen.dart';

/// One-time "We've updated our Terms" sheet for signed-in users who
/// haven't accepted the current [LegalVersions.terms]. Agreeing records
/// the new versions in users/{uid}.consents.
class TermsUpdateSheet extends StatefulWidget {
  const TermsUpdateSheet({super.key, this.onAgree});

  /// Saves the acceptance; defaults to [ConsentService.recordAcceptance].
  final Future<bool> Function()? onAgree;

  /// Shows the sheet if this user still needs to accept the current Terms.
  static Future<void> showIfNeeded(BuildContext context) async {
    if (!await ConsentService.needsAcceptance()) return;
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PopScope(canPop: false, child: TermsUpdateSheet()),
    );
  }

  @override
  State<TermsUpdateSheet> createState() => _TermsUpdateSheetState();
}

class _TermsUpdateSheetState extends State<TermsUpdateSheet> {
  bool _ageConfirmed = false;
  bool _saving = false;
  String? _error;

  Future<void> _agree() async {
    setState(() { _saving = true; _error = null; });
    final ok = await (widget.onAgree ?? ConsentService.recordAcceptance)();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = "Couldn't save that. Check your connection and try again.";
      });
    }
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(AppSpacing.md),
        decoration: AppDecorations.dialog,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true,
                child: Text("We've updated our Terms", style: AppText.headline)),
              const SizedBox(height: AppSpacing.xs),
              Text(LegalVersions.termsLabel, style: AppText.caption),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Our Terms of Use and Privacy Policy now explain who we are, the '
                'minimum age, how AI feedback should be used, subscriptions and '
                'refunds, and how long we keep your data. Your interview answers, '
                "CV details and coach messages are processed by Google's Gemini "
                'AI, on servers that may be outside South Africa.',
                style: AppText.body),
              const SizedBox(height: AppSpacing.sm),
              Wrap(spacing: AppSpacing.sm, children: [
                TextButton(
                  onPressed: () => _open(const TermsScreen(cameras: [])),
                  child: const Text('Read Terms of Use')),
                TextButton(
                  onPressed: () => _open(const PrivacyPolicyDetailScreen()),
                  child: const Text('Read Privacy Policy')),
              ]),
              const SizedBox(height: AppSpacing.sm),
              CheckboxListTile(
                value: _ageConfirmed,
                onChanged: _saving ? null : (v) => setState(() => _ageConfirmed = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  "I'm 18 or older, or 16–17 with my parent or guardian's consent.",
                  style: AppText.body)),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(_error!, style: AppText.body.copyWith(color: AppColors.red)),
              ],
              const SizedBox(height: AppSpacing.md),
              AppWidgets.primaryButton(
                label: _saving ? 'SAVING...' : 'I AGREE',
                color: AppColors.blue,
                onTap: (_ageConfirmed && !_saving) ? _agree : null),
            ],
          ),
        ),
      ),
    );
  }
}
