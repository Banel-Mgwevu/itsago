import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Turns a CV (the structured data from "Build your CV" or a Revamp) into
/// the six PDF designs and a Word file.
///
/// Pure document generation - no Flutter UI state - so screens stay small
/// and the output can be unit-tested.
class CvDocuments {
  CvDocuments(this.data, {this.designIndex = 0});

  /// name, headline, email, phone, location, summary, experience,
  /// education, skills, certifications, achievements, awards, languages...
  final Map<String, dynamic> data;

  /// Which design's colours the Word file uses.
  final int designIndex;

  static const designNames = ['EXECUTIVE', 'SPECTRUM', 'MINIMAL', 'GRID', 'UBUNTU', 'VIVID'];
  static int get designCount => designNames.length;

  /// Renders design [i] (0-5, see [designNames]) as a PDF.
  Future<Uint8List> pdf(int i) => switch (i) {
        0 => _execDesign(),
        1 => _spectrumDesign(),
        2 => _minimalDesign(),
        3 => _gridDesign(),
        4 => _ubuntuDesign(),
        5 => _vividDesign(),
        _ => throw RangeError.range(i, 0, designCount - 1, 'design'),
      };

  /// The CV as a Word (.docx) file in [designIndex]'s colours.
  Uint8List docx() => _buildDocx();

  /// A text field with long dashes normalised (PDF fonts lack them).
  String s(String k, [String fb = '']) => _s(k, fb);
  /// A list field as strings ([] if missing).
  List<String> list(String k) => _list(k);
  /// Experience entries with long dashes normalised.
  List<Map<String, dynamic>> exp() => _exp();

  /// Makes text safe for the built-in PDF fonts, which only cover Latin-1.
  /// AI-written text often has curly quotes, bullets and ellipses that
  /// would otherwise silently vanish from the PDF. Accented letters
  /// (é, ü...) are Latin-1 and are kept.
  static String pdfSafe(String v) {
    final out = v
        .replaceAll(RegExp('[\u2018\u2019\u201A\u201B\u2032]'), "'")
        .replaceAll(RegExp('[\u201C\u201D\u201E\u201F\u2033]'), '"')
        .replaceAll(RegExp('[\u2010-\u2015\u2212]'), '-')
        .replaceAll(RegExp('[\u2022\u2023\u25AA\u25CF\u2043\u2219]'), '-')
        .replaceAll('\u2026', '...')
        .replaceAll(RegExp('[\u00A0\u2007\u202F\u2009\u200A]'), ' ')
        .replaceAll(RegExp('[\u200B-\u200D\uFEFF]'), '');
    // Anything still outside Latin-1 (emoji, symbols) can't be drawn.
    return String.fromCharCodes(out.runes.where((r) => r <= 0xFF));
  }

  Map<String, dynamic> _cleanMap(dynamic e) {
    final m = Map<String, dynamic>.from(e as Map);
    m.updateAll((k, val) => val is String ? pdfSafe(val)
        : val is List ? val.map((x) => pdfSafe(x.toString())).toList() : val);
    return m;
  }

  String _s(String k, [String fb = '']) => pdfSafe((data[k] ?? fb).toString());
  List<String> _list(String k) {
    final v = data[k];
    return v is List ? v.map((e) => pdfSafe(e.toString())).toList() : [];
  }
  List<Map<String, dynamic>> _exp() {
    final v = data['experience'];
    return v is List ? v.whereType<Map>().map(_cleanMap).toList() : [];
  }
  List<Map<String, dynamic>> _edu() {
    final v = data['education'];
    return v is List ? v.whereType<Map>().map(_cleanMap).toList() : [];
  }
  List<String> _bullets(Map<String, dynamic> exp) {
    final b = exp['bullets'];
    if (b is List && b.isNotEmpty) return b.map((e) => pdfSafe(e.toString())).toList();
    final d = exp['description'];
    return d != null && d.toString().isNotEmpty ? [pdfSafe(d.toString())] : [];
  }
  String _contact() => [_s('email'), _s('phone'), _s('location')].where((v) => v.isNotEmpty).join('  |  ');

  Future<Uint8List> _execDesign() async {
    const navy = PdfColor.fromInt(0xFF1C1C3A); const gold = PdfColor.fromInt(0xFFD4AF37);
    const dark = PdfColor.fromInt(0xFF1A1A1A); const muted = PdfColor.fromInt(0xFF666666);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (ctx) => [
      pw.Container(color: navy, padding: const pw.EdgeInsets.all(30), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(_s('name').toUpperCase(), style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 3)),
        pw.SizedBox(height: 6), pw.Container(width: 60, height: 3, color: gold), pw.SizedBox(height: 8),
        if (_s('headline').isNotEmpty) pw.Text(_s('headline'), style: pw.TextStyle(fontSize: 12, color: gold, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 10),
        pw.Text(_contact(), style: pw.TextStyle(fontSize: 10, color: PdfColor(1,1,1,0.7))),
        if (_s('linkedin').isNotEmpty) ...[pw.SizedBox(height: 4), pw.Text(_s('linkedin'), style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.54)))],
      ])),
      pw.Container(padding: const pw.EdgeInsets.all(30), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (_s('summary').isNotEmpty) ...[_eSec('PROFESSIONAL SUMMARY', gold, navy), pw.SizedBox(height: 8), pw.Text(_s('summary'), style: pw.TextStyle(fontSize: 11, color: dark, lineSpacing: 2)), pw.SizedBox(height: 20)],
        if (_exp().isNotEmpty) ...[_eSec('PROFESSIONAL EXPERIENCE', gold, navy), pw.SizedBox(height: 10),
          ..._exp().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 16), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(e['title'].toString().toUpperCase(), style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: dark)),
            pw.SizedBox(height: 2),
            pw.Text('${e['company']}  |  ${e['duration']}', style: pw.TextStyle(fontSize: 10, color: muted, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 5),
            ..._bullets(e).map((b) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('- ', style: pw.TextStyle(fontSize: 10, color: gold)),
                pw.Expanded(child: pw.Text(b, style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 1.5))),
              ]))),
          ]))), pw.SizedBox(height: 10)],
        if (_edu().isNotEmpty) ...[_eSec('EDUCATION', gold, navy), pw.SizedBox(height: 10),
          ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 10), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(e['degree'].toString().toUpperCase(), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: dark)),
            pw.Text('${e['institution']}  |  ${e['year']}', style: pw.TextStyle(fontSize: 10, color: muted)),
          ]))), pw.SizedBox(height: 10)],
        if (_list('certifications').isNotEmpty) ...[_eSec('CERTIFICATIONS', gold, navy), pw.SizedBox(height: 10),
          ..._list('certifications').map((c) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Row(children: [pw.Container(width: 6, height: 6, color: gold), pw.SizedBox(width: 8), pw.Text(c, style: pw.TextStyle(fontSize: 10, color: dark))]))),
          pw.SizedBox(height: 10)],
        if (_list('achievements').isNotEmpty) ...[_eSec('ACHIEVEMENTS & AWARDS', gold, navy), pw.SizedBox(height: 10),
          ..._list('achievements').map((a) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.Row(children: [pw.Container(width: 6, height: 6, color: gold), pw.SizedBox(width: 8), pw.Text(a, style: pw.TextStyle(fontSize: 10, color: dark))]))),
          pw.SizedBox(height: 10)],
        if (_list('skills').isNotEmpty) ...[_eSec('CORE COMPETENCIES', gold, navy), pw.SizedBox(height: 10),
          pw.Wrap(spacing: 8, runSpacing: 6, children: _list('skills').map((s) => pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: pw.BoxDecoration(border: pw.Border.all(color: gold, width: 1)),
            child: pw.Text(s, style: pw.TextStyle(fontSize: 9, color: dark)))).toList())],
      ])),
    ]));
    return doc.save();
  }

  pw.Widget _eSec(String t, PdfColor accent, PdfColor titleC) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Text(t, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: titleC, letterSpacing: 2)),
    pw.SizedBox(height: 4), pw.Container(width: double.infinity, height: 1, color: accent),
  ]);

  Future<Uint8List> _spectrumDesign() async {
    const sidebar = PdfColor.fromInt(0xFF2E4057); const teal = PdfColor.fromInt(0xFF048A81); const dark = PdfColor.fromInt(0xFF1A1A1A);
    const sidebarW = 175.0;
    final mainW = PdfPageFormat.a4.width - sidebarW;
    final doc = pw.Document();
    final sidebarContent = <pw.Widget>[
      pw.Text(_s('name').split(' ').first.toUpperCase(), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 2)),
      if (_s('name').split(' ').length > 1) pw.Text(_s('name').split(' ').skip(1).join(' ').toUpperCase(), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: teal, letterSpacing: 2)),
      pw.SizedBox(height: 6), pw.Container(width: 36, height: 3, color: teal), pw.SizedBox(height: 8),
      if (_s('headline').isNotEmpty) pw.Text(_s('headline'), style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.7))),
      pw.SizedBox(height: 20), _spSH('CONTACT', teal), pw.SizedBox(height: 6),
      if (_s('email').isNotEmpty)    _spST(_s('email')),
      if (_s('phone').isNotEmpty)    _spST(_s('phone')),
      if (_s('location').isNotEmpty) _spST(_s('location')),
      if (_s('linkedin').isNotEmpty) _spST(_s('linkedin')),
      pw.SizedBox(height: 18),
      if (_list('skills').isNotEmpty) ...[_spSH('SKILLS', teal), pw.SizedBox(height: 8),
        ..._list('skills').take(5).map((s) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 4), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(s, style: pw.TextStyle(fontSize: 8, color: PdfColors.white)), pw.SizedBox(height: 3),
          pw.Container(width: 130, height: 3, color: PdfColor(1,1,1,0.2), child: pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Container(width: 100, height: 3, color: teal))),
        ])))],
      if (_list('certifications').isNotEmpty) ...[pw.SizedBox(height: 18), _spSH('CERTIFICATIONS', teal), pw.SizedBox(height: 6),
        ..._list('certifications').take(3).map((c) => pw.Text('- $c', style: pw.TextStyle(fontSize: 8, color: PdfColors.white)))],
      if (_list('languages').isNotEmpty) ...[pw.SizedBox(height: 18), _spSH('LANGUAGES', teal), pw.SizedBox(height: 6),
        ..._list('languages').take(3).map((l) => pw.Text('- $l', style: pw.TextStyle(fontSize: 8, color: PdfColors.white)))],
    ];
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (ctx) => [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Container(width: sidebarW, color: sidebar, padding: const pw.EdgeInsets.all(20),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: sidebarContent)),
          pw.SizedBox(width: mainW, child: pw.Container(padding: const pw.EdgeInsets.all(24),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              if (_s('summary').isNotEmpty) ...[_spH('ABOUT ME', teal), pw.SizedBox(height: 8), pw.Text(_s('summary'), style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 1.9)), pw.SizedBox(height: 18)],
              if (_exp().isNotEmpty) ...[_spH('EXPERIENCE', teal), pw.SizedBox(height: 10),
                ..._exp().take(2).map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 14), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Container(width: 3, height: 40, color: teal, margin: const pw.EdgeInsets.only(right: 10, top: 2)),
                  pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(e['title'].toString(), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: dark)),
                    pw.Text('${e['company']}  -  ${e['duration']}', style: pw.TextStyle(fontSize: 9, color: teal, fontWeight: pw.FontWeight.bold)),
                    pw.SizedBox(height: 4),
                    ..._bullets(e).take(2).map((b) => pw.Text('- $b', style: pw.TextStyle(fontSize: 8.5, color: dark, lineSpacing: 1.5))),
                  ])),
                ])))],
              if (_edu().isNotEmpty) ...[_spH('EDUCATION', teal), pw.SizedBox(height: 8),
                ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 6), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(e['degree'].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: dark)),
                  pw.Text('${e['institution']}  -  ${e['year']}', style: pw.TextStyle(fontSize: 9, color: teal)),
                ])))],
              if (_list('achievements').isNotEmpty) ...[_spH('ACHIEVEMENTS', teal), pw.SizedBox(height: 8),
                ..._list('achievements').map((a) => pw.Text('- $a', style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.5)))],
            ]))),
        ]),
      ]));
    return doc.save();
  }

  pw.Widget _spSH(String t, PdfColor a) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Text(t, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: a, letterSpacing: 2)),
    pw.SizedBox(height: 3), pw.Container(width: 28, height: 1, color: a),
  ]);
  pw.Widget _spST(String t) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4), child: pw.Text(t, style: pw.TextStyle(fontSize: 8, color: PdfColor(1,1,1,0.7))));
  pw.Widget _spH(String t, PdfColor a) => pw.Row(children: [
    pw.Container(width: 4, height: 14, color: a), pw.SizedBox(width: 8),
    pw.Text(t, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: const PdfColor.fromInt(0xFF2E4057), letterSpacing: 1.5)),
  ]);

  Future<Uint8List> _minimalDesign() async {
    const dark = PdfColor.fromInt(0xFF1A1A1A); const gray = PdfColor.fromInt(0xFF888888);
    const line = PdfColor.fromInt(0xFFDDDDDD); const accent = PdfColor.fromInt(0xFF333333);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(48), build: (ctx) => [
      pw.Center(child: pw.Column(children: [
        pw.Text(_s('name').toUpperCase(), style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: dark, letterSpacing: 6)),
        pw.SizedBox(height: 6),
        if (_s('headline').isNotEmpty) pw.Text(_s('headline'), style: pw.TextStyle(fontSize: 11, color: gray, letterSpacing: 1)),
        pw.SizedBox(height: 10), pw.Container(width: double.infinity, height: 0.5, color: line), pw.SizedBox(height: 7),
        pw.Text(_contact(), style: pw.TextStyle(fontSize: 9, color: gray)),
        if (_s('linkedin').isNotEmpty) ...[pw.SizedBox(height: 3), pw.Text(_s('linkedin'), style: pw.TextStyle(fontSize: 9, color: gray))],
        pw.SizedBox(height: 7), pw.Container(width: double.infinity, height: 0.5, color: line),
      ])),
      pw.SizedBox(height: 22),
      if (_s('summary').isNotEmpty) ...[_mSec('PROFILE', line, accent), pw.SizedBox(height: 8), pw.Text(_s('summary'), style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 2)), pw.SizedBox(height: 20)],
      if (_exp().isNotEmpty) ...[_mSec('EXPERIENCE', line, accent), pw.SizedBox(height: 10),
        ..._exp().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 14), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 88, child: pw.Text(e['duration'].toString(), style: pw.TextStyle(fontSize: 8, color: gray))),
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(e['title'].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: dark)),
            pw.Text(e['company'].toString(), style: pw.TextStyle(fontSize: 9, color: gray)),
            pw.SizedBox(height: 4),
            ..._bullets(e).take(3).map((b) => pw.Text('- $b', style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.5))),
          ])),
        ]))), pw.SizedBox(height: 8)],
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (_edu().isNotEmpty) ...[_mSec('EDUCATION', line, accent), pw.SizedBox(height: 8),
            ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 8), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(e['degree'].toString(), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: dark)),
              pw.Text(e['institution'].toString(), style: pw.TextStyle(fontSize: 8, color: gray)),
              pw.Text(e['year'].toString(), style: pw.TextStyle(fontSize: 8, color: gray)),
            ])))],
          if (_list('certifications').isNotEmpty) ...[pw.SizedBox(height: 10), _mSec('CERTIFICATIONS', line, accent), pw.SizedBox(height: 8),
            ..._list('certifications').map((c) => pw.Text('- $c', style: pw.TextStyle(fontSize: 9, color: dark)))],
        ])),
        pw.SizedBox(width: 28),
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (_list('skills').isNotEmpty) ...[_mSec('SKILLS', line, accent), pw.SizedBox(height: 8),
            pw.Wrap(spacing: 5, runSpacing: 4, children: _list('skills').map((s) => pw.Text('$s  .', style: pw.TextStyle(fontSize: 9, color: dark))).toList())],
          if (_list('achievements').isNotEmpty) ...[pw.SizedBox(height: 10), _mSec('ACHIEVEMENTS', line, accent), pw.SizedBox(height: 8),
            ..._list('achievements').map((a) => pw.Text('- $a', style: pw.TextStyle(fontSize: 9, color: dark)))],
        ])),
      ]),
    ]));
    return doc.save();
  }

  pw.Widget _mSec(String t, PdfColor line, PdfColor accent) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Text(t, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: accent, letterSpacing: 3)),
    pw.SizedBox(height: 4), pw.Container(width: double.infinity, height: 0.5, color: line),
  ]);

  Future<Uint8List> _gridDesign() async {
    const blue  = PdfColor.fromInt(0xFF1565C0); const red   = PdfColor.fromInt(0xFFE53935);
    const dark  = PdfColor.fromInt(0xFF212121); const lgray = PdfColor.fromInt(0xFFF0F0F0); const mgray = PdfColor.fromInt(0xFF757575);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (ctx) => [
      pw.Container(color: blue, padding: const pw.EdgeInsets.symmetric(horizontal: 28, vertical: 20), child: pw.Row(children: [
        pw.Expanded(flex: 3, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(_s('name').toUpperCase(), style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 2)),
          pw.SizedBox(height: 4), pw.Container(width: 44, height: 3, color: red), pw.SizedBox(height: 6),
          if (_s('headline').isNotEmpty) pw.Text(_s('headline'), style: pw.TextStyle(fontSize: 10, color: PdfColor(1,1,1,0.7))),
        ])),
        pw.SizedBox(width: 20),
        pw.Expanded(flex: 2, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (_s('email').isNotEmpty)    pw.Text(_s('email'),    style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.7))),
          if (_s('phone').isNotEmpty)    pw.Text(_s('phone'),    style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.7))),
          if (_s('location').isNotEmpty) pw.Text(_s('location'), style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.7))),
          if (_s('linkedin').isNotEmpty) pw.Text(_s('linkedin'), style: pw.TextStyle(fontSize: 8, color: PdfColor(1,1,1,0.54))),
        ])),
      ])),
      if (_s('summary').isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 16, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_gSec('SUMMARY', blue, red), pw.SizedBox(height: 8), pw.Text(_s('summary'), style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 1.8))])),
      if (_list('skills').isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 14, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_gSec('SKILLS', blue, red), pw.SizedBox(height: 8), pw.Wrap(spacing: 6, runSpacing: 4, children: _list('skills').map((s) => pw.Container(padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4), color: lgray, child: pw.Text(s, style: pw.TextStyle(fontSize: 8, color: dark)))).toList())])),
      if (_exp().isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 14, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        _gSec('EXPERIENCE', blue, red), pw.SizedBox(height: 10),
        ..._exp().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 14), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(children: [pw.Expanded(child: pw.Text(e['title'].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: dark))), pw.Text(e['duration'].toString(), style: pw.TextStyle(fontSize: 8, color: mgray))]),
          pw.Text(e['company'].toString(), style: pw.TextStyle(fontSize: 9, color: blue, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          ..._bullets(e).take(3).map((b) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [pw.Container(width: 4, height: 4, color: red, margin: const pw.EdgeInsets.only(top: 4, right: 6)), pw.Expanded(child: pw.Text(b, style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.4)))]))),
        ]))),
      ])),
      if (_edu().isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 14, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_gSec('EDUCATION', blue, red), pw.SizedBox(height: 8), ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 10), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [pw.Text(e['degree'].toString(), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: dark)), pw.Text(e['institution'].toString(), style: pw.TextStyle(fontSize: 8, color: mgray)), pw.Text(e['year'].toString(), style: pw.TextStyle(fontSize: 8, color: mgray))])))])),
      if (_list('certifications').isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 14, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_gSec('CERTIFICATIONS', blue, red), pw.SizedBox(height: 8), ..._list('certifications').map((c) => pw.Text('- $c', style: pw.TextStyle(fontSize: 8, color: dark)))])),
      if (_list('achievements').isNotEmpty) pw.Container(padding: const pw.EdgeInsets.fromLTRB(28, 14, 28, 0), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [_gSec('ACHIEVEMENTS', blue, red), pw.SizedBox(height: 8), ..._list('achievements').map((a) => pw.Text('- $a', style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.5)))])),
    ]));
    return doc.save();
  }

  pw.Widget _gSec(String t, PdfColor b, PdfColor r) => pw.Row(children: [
    pw.Container(width: 3, height: 13, color: r), pw.SizedBox(width: 6),
    pw.Text(t, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: b, letterSpacing: 1.5)),
  ]);

  Uint8List _buildDocx() {
    // Helpers
    String esc(String s) => s.replaceAll('\u2013', '-').replaceAll('\u2014', '-').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');

    // Design colours based on selected design
    final headerBg = ['1C1C3A','2E4057','333333','1565C0','2D6A4F','6B2D8B'][designIndex];
    final accentHex = ['D4AF37','048A81','333333','E53935','D4AF37','F2C14E'][designIndex];



    String subheading(String text, String colorHex, {double size = 11}) =>
      '<w:p><w:pPr><w:spacing w:after="0"/></w:pPr>'
      '<w:r><w:rPr><w:b/><w:color w:val="$colorHex"/><w:sz w:val="${(size*2).toInt()}"/></w:rPr><w:t>${esc(text)}</w:t></w:r></w:p>';

    String sectionHeader(String text) =>
      '<w:p><w:pPr><w:spacing w:before="160" w:after="60"/>'
      '<w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="$accentHex"/></w:pBdr></w:pPr>'
      '<w:r><w:rPr><w:b/><w:color w:val="$headerBg"/><w:sz w:val="22"/><w:caps/></w:rPr><w:t>${esc(text)}</w:t></w:r></w:p>';

    String bodyText(String text, {double size = 10}) =>
      '<w:p><w:pPr><w:spacing w:after="40"/></w:pPr>'
      '<w:r><w:rPr><w:sz w:val="${(size*2).toInt()}"/></w:rPr><w:t xml:space="preserve">${esc(text)}</w:t></w:r></w:p>';

    String bulletItem(String text) =>
      '<w:p><w:pPr><w:ind w:left="360"/><w:spacing w:after="40"/></w:pPr>'
      '<w:r><w:rPr><w:sz w:val="20"/></w:rPr><w:t xml:space="preserve">- ${esc(text)}</w:t></w:r></w:p>';


    String spacer() => '<w:p><w:pPr><w:spacing w:after="80"/></w:pPr></w:p>';

    // Build document body
    final buf = StringBuffer();

    // - HEADER BLOCK -
    buf.write('<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="$headerBg"/>'
      '<w:spacing w:before="200" w:after="40"/></w:pPr>'
      '<w:r><w:rPr><w:b/><w:color w:val="FFFFFF"/><w:sz w:val="52"/></w:rPr>'
      '<w:t>${esc(_s('name').toUpperCase())}</w:t></w:r></w:p>');

    if (_s('headline').isNotEmpty) {
      buf.write('<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="$headerBg"/>'
        '<w:spacing w:after="40"/></w:pPr>'
        '<w:r><w:rPr><w:b/><w:color w:val="$accentHex"/><w:sz w:val="24"/></w:rPr>'
        '<w:t>${esc(_s('headline'))}</w:t></w:r></w:p>');
    }

    if (_contact().isNotEmpty) {
      buf.write('<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="$headerBg"/>'
        '<w:spacing w:after="200"/></w:pPr>'
        '<w:r><w:rPr><w:color w:val="CCCCCC"/><w:sz w:val="18"/></w:rPr>'
        '<w:t>${esc(_contact())}</w:t></w:r></w:p>');
    }

    buf.write(spacer());

    // - SUMMARY -
    if (_s('summary').isNotEmpty) {
      buf.write(sectionHeader('Professional Summary'));
      buf.write(bodyText(_s('summary')));
      buf.write(spacer());
    }

    // - EXPERIENCE -
    if (_exp().isNotEmpty) {
      buf.write(sectionHeader('Professional Experience'));
      for (final e in _exp()) {
        buf.write(subheading('${e['title']}', headerBg, size: 12));
        buf.write(bodyText('${e['company']}  |  ${e['duration']}', size: 10));
        for (final b in _bullets(e)) {
          buf.write(bulletItem(b));
        }
        buf.write(spacer());
      }
    }

    // - EDUCATION -
    if (_edu().isNotEmpty) {
      buf.write(sectionHeader('Education'));
      for (final e in _edu()) {
        buf.write(subheading(e['degree'].toString(), headerBg, size: 11));
        buf.write(bodyText('${e['institution']}  |  ${e['year']}'));
        buf.write(spacer());
      }
    }

    // - SKILLS -
    if (_list('skills').isNotEmpty) {
      buf.write(sectionHeader('Core Competencies'));
      buf.write(bodyText(_list('skills').join('   -   ')));
      buf.write(spacer());
    }

    // - CERTIFICATIONS -
    if (_list('certifications').isNotEmpty) {
      buf.write(sectionHeader('Certifications'));
      for (final c in _list('certifications')) {
        buf.write(bulletItem(c));
      }
      buf.write(spacer());
    }

    // - ACHIEVEMENTS -
    if (_list('achievements').isNotEmpty) {
      buf.write(sectionHeader('Achievements & Awards'));
      for (final a in _list('achievements')) {
        buf.write(bulletItem(a));
      }
      buf.write(spacer());
    }

    // - LANGUAGES -
    if (_list('languages').isNotEmpty) {
      buf.write(sectionHeader('Languages'));
      buf.write(bodyText(_list('languages').join('   -   ')));
    }

    // DOCX package
    const ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '</Types>';

    const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

    const wRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

    final stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:style w:type="paragraph" w:styleId="Normal"><w:name w:val="Normal"/>'
      '<w:rPr><w:sz w:val="20"/></w:rPr></w:style>'
      '</w:styles>';

    final docXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>'
      '<w:sectPr><w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720"/></w:sectPr>'
      '${buf.toString()}'
      '</w:body></w:document>';

    final archive = Archive();
    void add(String n, String c) {
      final b = utf8.encode(c);
      archive.addFile(ArchiveFile(n, b.length, b));
    }
    add('[Content_Types].xml', ct);
    add('_rels/.rels', rels);
    add('word/document.xml', docXml);
    add('word/styles.xml', stylesXml);
    add('word/_rels/document.xml.rels', wRels);
    final encoded = ZipEncoder().encode(archive) ?? ZipEncoder().encode(archive);
    if (encoded == null || encoded.isEmpty) {
      // Fallback: try encoding again
      final encoded2 = ZipEncoder().encode(archive);
      if (encoded2 == null) throw Exception('DOCX encoding failed');
      return Uint8List.fromList(encoded2);
    }
    return Uint8List.fromList(encoded);


  }


  Future<Uint8List> _ubuntuDesign() async {
    const green = PdfColor.fromInt(0xFF2D6A4F);
    const lightGreen = PdfColor.fromInt(0xFF52B788);
    const dark = PdfColor.fromInt(0xFF1A1A1A);
    const gray = PdfColor.fromInt(0xFF555555);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      build: (ctx) => [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Container(width: 4, height: 60, color: green),
          pw.SizedBox(width: 12),
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(_s("name").toUpperCase(), style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: dark, letterSpacing: 2)),
            pw.SizedBox(height: 4),
            if (_s("headline").isNotEmpty) pw.Text(_s("headline"), style: pw.TextStyle(fontSize: 11, color: green, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text(_contact(), style: pw.TextStyle(fontSize: 9, color: gray)),
          ])),
        ]),
        pw.SizedBox(height: 12),
        pw.Container(width: double.infinity, height: 1.5, color: lightGreen),
        pw.SizedBox(height: 16),
        if (_s("summary").isNotEmpty) ...[
          _ubuSec("PROFILE", green, lightGreen),
          pw.SizedBox(height: 8),
          pw.Text(_s("summary"), style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 1.8)),
          pw.SizedBox(height: 16),
        ],
        if (_list("skills").isNotEmpty) ...[
          _ubuSec("SKILLS", green, lightGreen),
          pw.SizedBox(height: 8),
          pw.Wrap(spacing: 8, runSpacing: 6, children: _list("skills").map((s) => pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            color: PdfColor.fromInt(0xFFD8F3DC),
            child: pw.Text(s, style: pw.TextStyle(fontSize: 9, color: green, fontWeight: pw.FontWeight.bold)))).toList()),
          pw.SizedBox(height: 16),
        ],
        if (_exp().isNotEmpty) ...[
          _ubuSec("EXPERIENCE", green, lightGreen),
          pw.SizedBox(height: 10),
          ..._exp().take(3).map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(e["title"].toString(), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: dark)),
              pw.Text('${e['company']}  -  ${e['duration']}', style: pw.TextStyle(fontSize: 9, color: green, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              ..._bullets(e).take(3).map((b) => pw.Text('-  $b', style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.5))),
            ]))),
        ],
        if (_edu().isNotEmpty) ...[
          _ubuSec("EDUCATION", green, lightGreen),
          pw.SizedBox(height: 8),
          ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(e["degree"].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: dark)),
              pw.Text('${e['institution']}  -  ${e['year']}', style: pw.TextStyle(fontSize: 9, color: green)),
            ]))),
        ],
      ]));
    return doc.save();
  }

  pw.Widget _ubuSec(String t, PdfColor green, PdfColor light) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Row(children: [
      pw.Container(width: 20, height: 3, color: green),
      pw.SizedBox(width: 6),
      pw.Text(t, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: green, letterSpacing: 2)),
    ]),
    pw.SizedBox(height: 4),
    pw.Container(width: double.infinity, height: 0.5, color: light),
  ]);

  Future<Uint8List> _vividDesign() async {
    const purple = PdfColor.fromInt(0xFF6B2D8B);
    const pink = PdfColor.fromInt(0xFFE91E8C);
    const dark = PdfColor.fromInt(0xFF1A1A1A);
    const light = PdfColor.fromInt(0xFFF3E5F5);
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (ctx) => [
        pw.Container(
          width: double.infinity,
          color: purple,
          padding: const pw.EdgeInsets.all(28),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(_s("name").toUpperCase(), style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold, color: PdfColors.white, letterSpacing: 3)),
            pw.SizedBox(height: 6),
            if (_s("headline").isNotEmpty) pw.Text(_s("headline"), style: pw.TextStyle(fontSize: 11, color: PdfColor(1,1,1,0.8))),
            pw.SizedBox(height: 8),
            pw.Container(width: 60, height: 3, color: pink),
            pw.SizedBox(height: 8),
            pw.Text(_contact(), style: pw.TextStyle(fontSize: 9, color: PdfColor(1,1,1,0.7))),
          ])),
        pw.Container(
          padding: const pw.EdgeInsets.all(28),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if (_s("summary").isNotEmpty) ...[
              _vividSec("ABOUT ME", purple, pink),
              pw.SizedBox(height: 8),
              pw.Text(_s("summary"), style: pw.TextStyle(fontSize: 10, color: dark, lineSpacing: 1.8)),
              pw.SizedBox(height: 16),
            ],
            if (_list("skills").isNotEmpty) ...[
              _vividSec("SKILLS", purple, pink),
              pw.SizedBox(height: 8),
              pw.Wrap(spacing: 8, runSpacing: 6, children: _list("skills").map((s) => pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: pw.BoxDecoration(border: pw.Border.all(color: pink, width: 1)),
                child: pw.Text(s, style: pw.TextStyle(fontSize: 9, color: purple)))).toList()),
              pw.SizedBox(height: 16),
            ],
            if (_exp().isNotEmpty) ...[
              _vividSec("EXPERIENCE", purple, pink),
              pw.SizedBox(height: 10),
              ..._exp().take(3).map((e) => pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 8),
                padding: const pw.EdgeInsets.all(8),
                color: light,
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(e["title"].toString(), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: dark)),
                  pw.Text('${e['company']}  -  ${e['duration']}', style: pw.TextStyle(fontSize: 9, color: pink, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 4),
                  ..._bullets(e).take(3).map((b) => pw.Text('-  $b', style: pw.TextStyle(fontSize: 9, color: dark, lineSpacing: 1.5))),
                ]))),
            ],
            if (_edu().isNotEmpty) ...[
              _vividSec("EDUCATION", purple, pink),
              pw.SizedBox(height: 8),
              ..._edu().map((e) => pw.Container(margin: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(e["degree"].toString(), style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: dark)),
                  pw.Text('${e['institution']}  -  ${e['year']}', style: pw.TextStyle(fontSize: 9, color: purple)),
                ]))),
            ],
          ])),
      ]));
    return doc.save();
  }

  pw.Widget _vividSec(String t, PdfColor purple, PdfColor pink) => pw.Row(children: [
    pw.Container(width: 16, height: 16, color: pink),
    pw.SizedBox(width: 8),
    pw.Text(t, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: purple, letterSpacing: 2)),
  ]);


}
