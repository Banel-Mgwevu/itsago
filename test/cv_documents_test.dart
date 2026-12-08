import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/cv_documents.dart';

final _cv = <String, dynamic>{
  'name': 'Thandi Nkosi',
  'headline': 'Customer Service Team Lead',
  'email': 'thandi@example.com',
  'phone': '+27 82 000 0000',
  'location': 'Johannesburg',
  'summary': 'Team lead with 5 years in high-volume contact centres – '
      'cut average wait times by 30%.',
  'experience': [
    {
      'title': 'Team Lead',
      'company': 'Acme Telecoms',
      'duration': '2021 – Present',
      'bullets': ['Led a team of 12 agents', 'Reduced wait times by 30%'],
    },
  ],
  'education': [
    {'degree': 'BCom', 'institution': 'Wits', 'year': '2018'},
  ],
  'skills': ['Coaching', 'CRM', 'Excel'],
  'certifications': ['ITIL Foundation'],
  'achievements': ['Agent of the Year 2022'],
  'awards': <String>[],
  'languages': ['English', 'isiZulu'],
};

bool _isPdf(Uint8List b) => b.length > 1000 && ascii.decode(b.sublist(0, 4)) == '%PDF';

void main() {
  test('there are 6 designs', () {
    expect(CvDocuments.designCount, 6);
  });

  for (var i = 0; i < CvDocuments.designCount; i++) {
    test('design ${CvDocuments.designNames[i]} renders a valid PDF', () async {
      expect(_isPdf(await CvDocuments(_cv).pdf(i)), isTrue);
    });
  }

  test('an almost empty CV still renders every design', () async {
    final docs = CvDocuments({'name': 'A'});
    for (var i = 0; i < CvDocuments.designCount; i++) {
      expect(_isPdf(await docs.pdf(i)), isTrue, reason: 'design $i');
    }
  });

  test('an unknown design number is rejected', () {
    expect(() => CvDocuments(_cv).pdf(6), throwsRangeError);
  });

  test('Word file is a valid .docx containing the CV text', () {
    for (var d = 0; d < CvDocuments.designCount; d++) {
      final bytes = CvDocuments(_cv, designIndex: d).docx();
      final zip = ZipDecoder().decodeBytes(bytes);
      final doc = zip.findFile('word/document.xml');
      expect(doc, isNotNull, reason: 'design $d');
      final xml = utf8.decode(doc!.content as List<int>);
      expect(xml, contains('THANDI NKOSI'));
      expect(xml, contains('Acme Telecoms'));
    }
  });

  test('long dashes are normalised for PDF fonts', () {
    expect(CvDocuments(_cv).s('summary'), isNot(contains('–')));
  });

  test('curly quotes, bullets and ellipses become plain characters', () {
    expect(CvDocuments.pdfSafe('I’m “driven” • results… done ✓'),
        'I\'m "driven" - results... done ');
  });

  test('accented letters are kept', () {
    expect(CvDocuments.pdfSafe('José Müller'), 'José Müller');
  });

  test('AI-style text in bullets is cleaned too', () async {
    final docs = CvDocuments({
      'name': 'A',
      'experience': [
        {'title': 'Lead', 'company': 'X', 'duration': '2020',
         'bullets': ['Grew sales by 20% — “record” year…']},
      ],
    });
    expect(docs.exp().first['bullets'], ['Grew sales by 20% - "record" year...']);
    expect(_isPdf(await docs.pdf(0)), isTrue);
  });
}
