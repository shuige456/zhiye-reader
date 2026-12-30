import 'dart:typed_data';

import 'package:pdf_reader/pdf_reader.dart';

const samplePdfTitle = 'The Paper Reader Sample';
const samplePdfAuthor = 'Paper Pages Studio';
const samplePdfBookmarks = <String>[
  '1. A Quiet First Page',
  '2. Turning Leaves',
  '3. Lines of Thought',
  '4. The Last Leaf',
];
const samplePdfPageCount = 4;

/// Builds a small real PDF 1.7 byte stream with four pages and an outline.
///
/// The content is ASCII on purpose: the builder's base fonts are Latin, while
/// Chinese metadata/fallback titles are covered separately by the source tests.
Uint8List buildSamplePdf() {
  final builder = PdfDocumentBuilder(
    title: samplePdfTitle,
    author: samplePdfAuthor,
    subject: 'Local reading sample',
    keywords: 'local, reading, sample',
    creator: 'Reader sample fixture',
    producer: 'Reader test tools',
  );
  builder.addPage(
    bookmarkTitle: samplePdfBookmarks[0],
    build: (page) {
      page
        ..addHeading('A Quiet First Page', level: 1)
        ..addParagraph(
          'A book opens best when nothing asks for attention. No banner, no '
          'badge and no recommendation is placed above the words.',
        )
        ..addParagraph(
          'This page exists so the reader can prove three quiet things: the '
          'type is drawn at the right size, the paper stays warm, and one '
          'gentle swipe reaches the next leaf.',
        )
        ..addBulletList(const <String>[
          'Original proportions are kept.',
          'Pinch to look closer.',
          'The toolbar belongs to the reader, never to the page.',
        ]);
    },
  );
  builder.addPage(
    bookmarkTitle: samplePdfBookmarks[1],
    build: (page) {
      page
        ..addHeading('Turning Leaves', level: 1)
        ..addParagraph(
          'A page turn should feel like paper rather than a page reload. The '
          'surface keeps only the current leaf in focus and builds its '
          'neighbours when they are needed.',
        )
        ..addParagraph(
          'Outlines travel with the file. Each bookmark points at the page it '
          'describes, and nested entries keep their depth when mapped to the '
          'reader table of contents.',
        );
    },
  );
  builder.addPage(
    bookmarkTitle: samplePdfBookmarks[2],
    build: (page) {
      page
        ..addHeading('Lines of Thought', level: 1)
        ..addParagraph(
          'The same page description serves presentation and plain text. '
          'Text runs retain stable character offsets, so a later marker or '
          'progress record never has to depend on pixels.',
        )
        ..addParagraph(
          'What you see is what the file contains: no reflow, no invented '
          'chapters and no rewritten wording.',
        );
    },
  );
  builder.addPage(
    bookmarkTitle: samplePdfBookmarks[3],
    build: (page) {
      page
        ..addHeading('The Last Leaf', level: 1)
        ..addParagraph(
          'The last page ends without an upsell. Close the book and the shelf '
          'is still there, exactly where the reader left it.',
        );
    },
  );
  return builder.toPdfBytes(compressStreams: true);
}

/// Two pages with no embedded outline. The source must report an empty TOC.
Uint8List buildNoOutlinePdf() {
  final builder = PdfDocumentBuilder(
    title: 'Pages Without Outline',
    author: samplePdfAuthor,
    subject: 'No outline fixture',
    keywords: 'reader, fixture',
    creator: 'Reader sample fixture',
    producer: 'Reader test tools',
  );
  builder.addPage(
    build: (page) {
      page
        ..addHeading('A Page Without a Map', level: 1)
        ..addParagraph('There is no outline in this file, only two leaves.');
    },
  );
  builder.addPage(
    build: (page) {
      page
        ..addHeading('Still Reading', level: 1)
        ..addParagraph('The reader keeps going without inventing chapters.');
    },
  );
  return builder.toPdfBytes(compressStreams: true);
}

/// A minimal encrypted-looking payload, enough to exercise the pre-parse gate.
Uint8List buildEncryptedPdfFixture() => Uint8List.fromList(
  '%PDF-1.7\n1 0 obj\n<< /Type /Catalog /Encrypt 2 0 R >>\nendobj\n'
          '%%EOF\n'
      .codeUnits,
);

Uint8List buildCorruptPdfFixture() =>
    Uint8List.fromList('%PDF-1.7\nthis is not a pdf body\n'.codeUnits);
