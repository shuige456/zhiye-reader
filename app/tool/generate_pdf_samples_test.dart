import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../test/support/pdf_fixtures.dart';

/// Manual fixture writer, run explicitly from `app/`:
/// `fvm flutter test tool/generate_pdf_samples_test.dart`.
///
/// It lives outside `test/` so a normal test run only reads checked-in samples.
void main() {
  test('write checked-in PDF reading samples', () async {
    final directory = Directory('../samples');
    await directory.create(recursive: true);
    await File('${directory.path}/纸页测试文档.pdf')
        .writeAsBytes(buildSamplePdf(), flush: true);
    await File('${directory.path}/无大纲样例.pdf')
        .writeAsBytes(buildNoOutlinePdf(), flush: true);
  });
}
