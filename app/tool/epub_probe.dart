import 'dart:io';

import 'package:reader_app/services/epub_parser.dart';

/// Opens an EPUB and prints its metadata, navigation and lazy chapter blocks.
///
/// Usage (from app/): `fvm dart run tool/epub_probe.dart <epub-path>`.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Usage: dart run tool/epub_probe.dart <epub-path>');
    exitCode = 64;
    return;
  }
  final stopwatch = Stopwatch()..start();
  final source = await const EpubParser().openFile(
    path: args.first,
    bookId: 'probe',
    fallbackTitle: '未命名',
  );
  final openMs = stopwatch.elapsedMilliseconds;
  stdout.writeln('TITLE=${source.title}');
  stdout.writeln('AUTHOR=${source.author}');
  stdout.writeln('FORMAT=${source.formatLabel}');
  stdout.writeln('CHAPTERS=${source.chapters.length}');
  stdout.writeln('TOC=${source.toc.length}');
  stdout.writeln('OPEN_MS=$openMs');
  for (final entry in source.toc) {
    stdout.writeln(
      'TOC_ITEM depth=${entry.depth} chapter=${entry.chapterIndex} '
      'anchor=${entry.anchor ?? '-'} title=${entry.title}',
    );
  }
  for (final info in source.chapters) {
    final chapterWatch = Stopwatch()..start();
    final chapter = await source.loadChapter(info.index);
    final images = chapter.blocks
        .where((block) => block.kind.name == 'image')
        .length;
    stdout.writeln(
      'CHAPTER index=${info.index} blocks=${chapter.blocks.length} '
      'images=$images chars=${chapter.plainText.length} '
      'anchors=${chapter.anchorParagraphs.length} '
      'load_ms=${chapterWatch.elapsedMilliseconds} title=${info.title}',
    );
  }
  await source.dispose();
}
