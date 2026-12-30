import 'package:material_ui/material_ui.dart';

import '../models/document.dart';
import '../reading/highlight_controller.dart';
import '../reading/reader_controller.dart';
import '../reading/text_reader_view.dart';
import '../services/pdf_book_source.dart';
import '../theme/app_theme.dart';
import 'pdf_reader_view.dart';

/// The single adapter that turns an opened [DocumentSource] into a reader
/// surface. Pages above it stay format-neutral.
class DocumentView extends StatelessWidget {
  const DocumentView({
    super.key,
    required this.source,
    this.controller,
    this.highlightController,
    this.initialPage = 0,
    this.onPageChanged,
    this.pdfViewKey,
    this.backgroundColor,
  });

  final DocumentSource source;
  final ReaderController? controller;

  /// Optional T3.8 highlight integration for EPUB/TXT (ignored for PDF,
  /// where text selection does not apply). Default `null` keeps the old
  /// reader behaviour.
  final HighlightController? highlightController;
  final int initialPage;
  final ValueChanged<int>? onPageChanged;
  final GlobalKey<PdfReaderViewState>? pdfViewKey;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final document = source;
    if (document is PdfBookSource) {
      return PdfReaderView(
        key: pdfViewKey,
        source: document,
        initialPage: initialPage,
        onPageChanged: onPageChanged ?? (_) {},
        backgroundColor: backgroundColor ?? ReaderColors.paper,
      );
    }
    final reader = controller;
    if (reader == null) return const SizedBox.shrink();
    return TextReaderView(
      controller: reader,
      highlightController: highlightController,
    );
  }
}
