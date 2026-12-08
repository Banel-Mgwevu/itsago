import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/sa_data.dart';

void main() {
  test('nine provinces, no duplicates', () {
    expect(SAData.provinces.length, 9);
    expect(SAData.provinces.toSet().length, 9);
  });

  test('higher-education levels are all real education levels', () {
    for (final l in SAData.higherEducationLevels) {
      expect(SAData.educationLevels, contains(l));
    }
  });

  test('every picker list is non-empty and has no duplicates', () {
    for (final list in [
      SAData.employmentStatuses, SAData.educationLevels, SAData.targetIndustries,
      SAData.careerGoals, SAData.ageRanges,
    ]) {
      expect(list, isNotEmpty);
      expect(list.toSet().length, list.length, reason: '$list');
    }
  });

  test('institutionsFor returns only that type, unique names, each with an Other option', () {
    for (final type in InstitutionType.values) {
      final all = SAData.institutionsFor(type);
      expect(all, isNotEmpty);
      expect(all.every((i) => i.type == type), isTrue, reason: '$type');
      final names = all.map((i) => i.name).toList();
      expect(names.toSet().length, names.length, reason: 'duplicate in $type');
    }
    expect(SAData.institutionsFor(InstitutionType.private_).map((i) => i.name), contains('Other'));
  });

  test('26 public universities', () {
    expect(SAData.universities.where((i) => i.name != 'Other').length, 26);
  });
}
