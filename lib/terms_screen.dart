import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'app_theme.dart';
import 'legal_versions.dart';
import 'store_config.dart';

class TermsScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  const TermsScreen({super.key, required this.cameras});
  @override
  State<TermsScreen> createState() => _TermsScreenState();
}

class _TermsScreenState extends State<TermsScreen>
    with TickerProviderStateMixin {

  late final AnimationController _entryCtrl = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 600))..forward();

  @override
  void dispose() { _entryCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(child: Column(children: [

        AppWidgets.header(
          title:   'TERMS & CONDITIONS',
          context: context,
          leading: AppWidgets.backButton(context)),

        Expanded(child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [

            // Intro banner
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                color: AppColors.ink,
                boxShadow: [AppShadows.hard5]),
              child: Column(children: [
                Container(height: 4, color: AppColors.amber),
                Padding(padding: const EdgeInsets.all(16),
                  child: Row(children: [
                  Container(width: 44, height: 44,
                    decoration: const BoxDecoration(
                      color: AppColors.amber, border: AppBorders.ink2),
                    child: const Icon(Icons.description_rounded,
                      color: AppColors.ink, size: 20)),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Text('LAST UPDATED',
                      style: AppText.label.copyWith(
                        color: AppColors.amber)),
                    Text(LegalVersions.termsLabel,
                      style: AppText.body.copyWith(color: Colors.white)),
                  ])),
                ])),
              ])),

            const SizedBox(height: 20),

            // Term sections
            ..._terms.asMap().entries.map((e) {
              final s = e.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: _termCard(
                  title:  s['title'] as String,
                  body:   s['body']  as String,
                  accent: s['color'] as Color));
            }),

            const SizedBox(height: 8),

            // Contact block
            Container(
              decoration: AppDecorations.card,
              child: Column(children: [
                Container(width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  color: AppColors.amber,
                  child: Row(children: [
                    Container(width: 36, height: 36,
                      color: AppColors.ink,
                      child: const Icon(Icons.contact_support_rounded,
                        color: AppColors.amber, size: 18)),
                    const SizedBox(width: 12),
                    Text('CONTACT & SUPPORT',
                      style: AppText.title.copyWith(
                        color: AppColors.ink, letterSpacing: 1.5)),
                  ])),
                Padding(padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Text('Data, privacy or account deletion requests, and general support:',
                      style: AppText.body),
                    const SizedBox(height: 12),
                    Container(padding: const EdgeInsets.all(12),
                      color: AppColors.cream,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                        _link('📧', 'support@itsago.app'),
                        const SizedBox(height: 6),
                        _link('🌐', 'www.itsago.app'),
                        const SizedBox(height: 6),
                        _link('🔒', 'www.itsago.app/privacy'),
                        const SizedBox(height: 6),
                        _link('⚖️', 'www.itsago.app/terms'),
                      ])),
                    const SizedBox(height: 10),
                    Text('To cancel a paid subscription, use your ${StoreConfig.storeBrand} '
                      'subscription settings directly - this keeps cancellation in your '
                      'control at all times. Email us if you need help finding it.',
                      style: AppText.caption.copyWith(height: 1.5)),
                  ])),
              ])),

            const SizedBox(height: 16),

            // Compliance badge
            Container(
              width: double.infinity, padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppColors.amber,
                border: AppBorders.ink2,
                boxShadow: [AppShadows.hard4]),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                const Icon(Icons.verified_user_rounded,
                  color: AppColors.ink, size: 20),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('COMPLIANCE',
                    style: AppText.label.copyWith(color: AppColors.ink)),
                  Text('POPIA (South Africa)',
                    style: AppText.caption.copyWith(
                      color: AppColors.ink,
                      fontWeight: FontWeight.w900)),
                ]),
              ])),
          ]))),
      ])));
  }

  Widget _termCard({
    required String title,
    required String body,
    required Color accent,
  }) {
    final isAmber = accent == AppColors.amber;
    return Container(
      decoration: AppDecorations.cardSmall,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          color: accent,
          child: Text(title.toUpperCase(),
            style: AppText.label.copyWith(
              color: isAmber ? AppColors.ink : Colors.white,
              fontSize: 10))),
        Padding(padding: const EdgeInsets.all(14),
          child: Text(body, style: AppText.body)),
      ]));
  }

  Widget _link(String emoji, String text) => Row(children: [
    Text(emoji, style: const TextStyle(fontSize: 13)),
    const SizedBox(width: 8),
    Text(text, style: AppText.body.copyWith(
      color: AppColors.blue, fontWeight: FontWeight.w900)),
  ]);

  // ── Content ────────────────────────────────────────────
  static const _terms = [
    {
      'title': 'ACCEPTANCE OF TERMS',
      'body':  'By downloading, installing or using ITSAGO, you agree to be bound by these Terms and Conditions. If you do not agree, please uninstall the app and discontinue use immediately. These terms apply to all users of the ITSAGO AI platform.',
      'color': AppColors.red,
    },
    {
      'title': 'WHO WE ARE',
      'body':  'ITSAGO is operated by ITSAGO (Pty) Ltd, a private company registered in South Africa (registration number 2026/313686/07). Website: itsago.app. Email: support@itsago.app.',
      'color': AppColors.ink,
    },
    {
      'title': 'SERVICE DESCRIPTION',
      'body':  'ITSAGO is an AI-powered career preparation platform providing: AI mock interview sessions with real-time scoring, an AI career coach, an ATS CV Builder that rewrites and redesigns your CV, eye contact and filler word tracking, confidence scoring, and push notification reminders. Features may change or be updated at any time.',
      'color': AppColors.blue,
    },
    {
      'title': 'AI GUIDANCE - NO GUARANTEED OUTCOME',
      'body':  'ITSAGO is a preparation tool. Interview scores, feedback, coaching replies and CV suggestions are generated by artificial intelligence. They are guidance only and may be incomplete or wrong. Please check anything important yourself. ITSAGO does not guarantee any interview invitation, job offer, employment or other outcome, and is not a recruitment agency or a substitute for professional advice.',
      'color': AppColors.red,
    },
    {
      'title': 'ELIGIBILITY & AGE REQUIREMENT',
      'body':  "You must be 18 or older to use ITSAGO on your own. If you are 16 or 17, you may use ITSAGO only with the consent of a parent or guardian, who agrees to these Terms on your behalf. ITSAGO is not intended for anyone under 16. If we learn that someone under 16 has an account, we will delete it and its data.",
      'color': AppColors.amber,
    },
    {
      'title': 'SIGN-IN (GOOGLE, MICROSOFT, APPLE)',
      'body':  'We use Google, Microsoft or Apple Sign-In (your choice) for authentication via Firebase Auth. By signing in you authorise us to access your basic profile (name, email, profile photo) from your chosen provider to create and manage your ITSAGO account. You are responsible for maintaining the security of your account.',
      'color': AppColors.ink,
    },
    {
      'title': 'CAMERA & MICROPHONE ACCESS',
      'body':  'ITSAGO requires access to your device camera and microphone during mock interview sessions. Camera video is analysed on your device for eye contact and face detection - full video is not uploaded. Your spoken answers ARE sent to Google Cloud for speech-to-text transcription so we can score your answer; audio recordings are deleted after transcription completes.',
      'color': AppColors.red,
    },
    {
      'title': 'GOOGLE CALENDAR INTEGRATION',
      'body':  'The AI Coach can optionally connect to your Google Calendar (read-only access) to identify upcoming interviews by scanning event titles for interview-related keywords. Only the title and date of matching events - never the location, attendees, or description - is shared with Google\'s Gemini AI to help the coach give timely, relevant advice. Calendar data is not stored on our servers beyond your active session. You may revoke calendar access at any time through your Google account settings.',
      'color': AppColors.amber,
    },
    {
      'title': 'CV UPLOAD & PROCESSING',
      'body':  'When you use the ATS CV Builder, your CV is uploaded and processed by Google\'s Gemini AI to generate optimised CV designs. Unlike a one-time processing tool, ITSAGO stores your CVs and generated designs in your account (the CV Library) so you can access them again later. You may delete any stored CV at any time. We do not sell or share your CV with third parties. You confirm any CV you upload belongs to you.',
      'color': AppColors.blue,
    },
    {
      'title': 'AI PROCESSING & THIRD PARTIES',
      'body':  'ITSAGO uses the following third-party services to deliver its features: Google Gemini (interview scoring, coaching feedback, CV optimisation, question generation), Google Cloud (speech-to-text transcription, text-to-speech voice output), and Google Firebase (authentication, data storage, Cloud Functions). By using ITSAGO you consent to data being processed by these services in accordance with their respective privacy policies.',
      'color': AppColors.amber,
    },
    {
      'title': 'USER DATA & PRIVACY',
      'body':  'We collect interview session results, CV data, profile answers (province, employment status, education, and similar), and usage analytics to provide personalised coaching. We never sell your personal information. Interview transcripts, scores, and CVs are stored securely in Firebase under your account. You may request full deletion of your data at any time through the My Data & Privacy section of the app.',
      'color': AppColors.ink,
    },
    {
      'title': 'PUSH NOTIFICATIONS',
      'body':  'ITSAGO sends push notifications for interview reminders, daily motivation, practice nudges, and coaching tips. You may disable notifications at any time in your device settings. Disabling notifications will not affect your ability to use the app.',
      'color': AppColors.blue,
    },
    {
      'title': 'HOW LONG WE KEEP YOUR DATA',
      'body':  '• CVs: CVs you upload or create, and their PDF and Word files, are deleted automatically 30 days after they\'re created.\n'
               '• Interview history and profile: kept while your account is active, so you can track your progress.\n'
               '• Deleting your account: you can delete your account and data at any time in the menu → My Data & Privacy. We delete it within 30 days of your request.\n'
               '• On your phone: some information stays on your device, such as coach chats and CV drafts, until you clear the app\'s data or uninstall it.\n'
               '• Purchase records: kept for as long as the law requires for financial and tax purposes.',
      'color': AppColors.amber,
    },
    {
      'title': 'INFORMATION OFFICER & COMPLAINTS',
      'body':  "Our Information Officer under POPIA is Banele Mgwevu, contactable at support@itsago.app. You can ask to see, correct or delete your personal information, or object to how we use it. If you're not satisfied with our response, you may complain to the Information Regulator (South Africa): https://inforegulator.org.za.",
      'color': AppColors.blue,
    },
    {
      'title': 'ACCEPTABLE USE',
      'body':  'You agree not to: use ITSAGO for any unlawful purpose; upload a CV or content that is not your own or that infringes someone else\'s rights; attempt to reverse-engineer, scrape, or extract the underlying AI models or system prompts; use automated tools (bots) to interact with the service; interfere with or disrupt the service or its servers; or attempt to bypass usage limits or subscription requirements. If you break these rules, we may suspend or close your account. Refunds for any unused period are handled by the App Store or Google Play under their processes, subject to your rights under the law.',
      'color': AppColors.red,
    },
    {
      'title': 'LICENSE TO YOUR CONTENT',
      'body':  'You retain ownership of any CV, answer, or content you provide. By using ITSAGO, you grant us a limited licence to process, store, and display that content solely to provide the service to you (e.g. generating your CV designs, scoring your answers, showing your session history). This licence ends when you delete the content or your account, except where we are required to retain data by law.',
      'color': AppColors.blue,
    },
    {
      'title': 'ACCOUNT SUSPENSION & TERMINATION',
      'body':  'We may suspend or terminate your account if you violate these Terms, engage in fraudulent or abusive behaviour, or if required by law. Where reasonably possible, we will notify you first. If your account is terminated for cause, any active subscription may be cancelled; refunds are handled by the App Store or Google Play under their processes, subject to your rights under the law. You may also close your own account at any time.',
      'color': AppColors.ink,
    },
    {
      'title': 'SERVICE AVAILABILITY',
      'body':  'ITSAGO depends on third-party services (including Google Gemini and Google Cloud) to function. We do not guarantee uninterrupted availability and are not liable for outages, delays, or errors caused by these third-party providers or other events outside our reasonable control (including load-shedding, network outages, or force majeure events).',
      'color': AppColors.amber,
    },
    {
      'title': 'INDEMNIFICATION',
      'body':  "You are responsible for the content you upload. If you upload content that isn't yours, or use ITSAGO in breach of these Terms or the law, and someone claims against us because of it, you agree to cover our reasonable losses and costs from that claim, to the extent the law allows.",
      'color': AppColors.red,
    },
    {
      'title': 'INTELLECTUAL PROPERTY',
      'body':  'All ITSAGO content, AI models, CV designs, branding, and functionality are the intellectual property of ITSAGO. You may not copy, reverse-engineer, resell or redistribute any part of the service. Generated CVs and interview feedback belong to the user who created them.',
      'color': AppColors.ink,
    },
    {
      'title': 'SUBSCRIPTIONS & PAYMENTS',
      'body':  "Some features, such as video practice interviews, CV downloads and unlimited AI Coach messages, need a paid ITSAGO Premium subscription. Before you subscribe, the app shows the plan, how often you'll be billed and the price, which comes from the App Store or Google Play. You pay through that store, and your subscription renews automatically at the end of each period unless you cancel at least 24 hours before it renews. You can cancel at any time in your App Store or Google Play subscription settings; you keep Premium until the end of the period you've paid for. Refunds are handled by Apple or Google under their refund processes, which you can request through the store. Nothing in these Terms limits any right you have under the Consumer Protection Act or other law. If we change prices, the store will tell you before the new price applies.",
      'color': AppColors.red,
    },
    {
      'title': 'DISCLAIMER & LIMITATION OF LIABILITY',
      'body':  "We provide ITSAGO with reasonable care and skill. Except for rights you have under the Consumer Protection Act or other law that can't be excluded: (a) we are not liable for any indirect or consequential loss, such as lost income or opportunities; (b) we are not responsible for decisions made by employers, recruiters or anyone else, including hiring decisions; and (c) our total liability to you for any claim about the service is limited to the amount you paid us for ITSAGO in the 12 months before the claim. Nothing in these Terms excludes liability for gross negligence, fraud, or anything else that the law doesn't allow us to exclude.",
      'color': AppColors.blue,
    },
    {
      'title': 'GOVERNING LAW',
      'body':  "These Terms are governed by the laws of the Republic of South Africa. Any dispute will be heard by a South African court with jurisdiction. Before going to court, please contact us at support@itsago.app so we can try to resolve it.",
      'color': AppColors.amber,
    },
    {
      'title': 'GENERAL PROVISIONS',
      'body':  'If any part of these Terms is found unenforceable, the rest remains in full effect. These Terms are the entire agreement between you and ITSAGO regarding the service. Our failure to enforce any provision is not a waiver of our right to do so later. We may assign these Terms in connection with a merger, acquisition, or sale of assets; you may not assign your rights under these Terms without our consent.',
      'color': AppColors.blue,
    },
    {
      'title': 'CHANGES TO TERMS',
      'body':  'We may update these Terms at any time. Material changes - including changes to pricing or which features require a subscription - will be communicated through an in-app notice at least 7 days before taking effect. Continued use of ITSAGO after changes constitutes your acceptance of the updated Terms. The current version is always available within the app.',
      'color': AppColors.ink,
    },
  ];
}
