import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../reading/reader_controller.dart';
import '../theme/reader_palette.dart';

/// Whole-book progress track with chapter and percentage labels.
///
/// The widget is a self-contained block with two lines:
///
/// 1. the chapter currently being previewed (or the current chapter) and the
///    matching percentage;
/// 2. the slider, followed by any [trailing] controls (for example the font
///    and theme buttons of the reader's bottom toolbar).
///
/// Dragging only updates [ReaderController.previewProgress], so the chapter,
/// page and anchor stay put while the labels follow the pointer. Releasing
/// commits through [ReaderController.commitProgress], which performs the
/// actual navigation. Give it a non-null controller only for paginated
/// documents; PDFs keep using their own progress UI.
class ReadingProgressScrubber extends StatelessWidget {
  const ReadingProgressScrubber({
    super.key,
    required this.controller,
    required this.palette,
    this.enabled = true,
    this.trailing = const <Widget>[],
  });

  final ReaderController controller;
  final ReaderPalette palette;
  final bool enabled;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final preview = controller.progressPreview;
        final value = (preview?.progress ?? controller.pageProgress)
            .clamp(0.0, 1.0)
            .toDouble();
        final title = preview?.chapterTitle ?? controller.currentChapterTitle;
        final percent = (value * 100).round();
        final canDrag = enabled && controller.source.chapters.isNotEmpty;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    key: const ValueKey('reader-toolbar-chapter'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$percent%',
                  key: const ValueKey('reader-toolbar-percent'),
                  style: TextStyle(color: palette.mutedInk, fontSize: 12),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: palette.accent,
                      inactiveTrackColor: palette.divider,
                      thumbColor: palette.accent,
                      overlayColor: palette.accent.withValues(alpha: 0.12),
                      trackHeight: 2,
                    ),
                    child: Slider(
                      key: const ValueKey('reader-toolbar-progress'),
                      value: value,
                      onChanged: canDrag ? controller.previewProgress : null,
                      onChangeEnd: canDrag
                          ? (next) {
                              unawaited(controller.commitProgress(next));
                            }
                          : null,
                    ),
                  ),
                ),
                ...trailing,
              ],
            ),
          ],
        );
      },
    );
  }
}
