import 'dart:io';

import 'package:reader_app/services/txt_parser.dart';

/// Generates a deterministic Chinese TXT over 100 MB and times the parser.
///
/// Usage (from app/): `fvm dart run tool/txt_bench.dart <ignored-sample-path>`
Future<void> main(List<String> args) async {
  final path = args.isNotEmpty
      ? args.first
      : '${Directory.systemTemp.path}${Platform.pathSeparator}reader_100mb.txt';
  final file = File(path);
  if (!file.existsSync()) {
    final sink = file.openWrite();
    for (var chapter = 1; chapter <= 1000; chapter++) {
      sink.writeln('第$chapter章 远方来信');
      for (var line = 1; line <= 1000; line++) {
        sink.writeln(
          '这是第$chapter章的第$line段。窗外的风从书页间经过，灯下的字依然清晰，读到这里的人停下来，望了一会儿远方，又继续翻到下一页。',
        );
      }
    }
    await sink.flush();
    await sink.close();
  }
  final bytes = file.lengthSync();
  final sw = Stopwatch()..start();
  final parser = const TxtParser();
  final index = await parser.indexFile(path, fallbackTitle: '一百兆测试书');
  final indexMs = sw.elapsedMilliseconds;
  sw.reset();
  final first = await parser.readChapter(index, 0);
  final firstMs = sw.elapsedMilliseconds;
  stdout.writeln('FILE_BYTES=$bytes');
  stdout.writeln('CHAPTERS=${index.chapters.length}');
  stdout.writeln('ENCODING=${index.encoding.label}');
  stdout.writeln('INDEX_MS=$indexMs');
  stdout.writeln('FIRST_CHAPTER_MS=$firstMs');
  stdout.writeln('FIRST_PARAGRAPHS=${first.textBlocks.length}');
  stdout.writeln('FIRST_CHARS=${first.plainText.length}');
  stdout.writeln('RSS_KB=${ProcessInfo.currentRss ~/ 1024}');
}
