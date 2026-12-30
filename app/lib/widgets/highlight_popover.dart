import 'package:material_ui/material_ui.dart';

import '../theme/reader_palette.dart';

/// Small floating action bubble shown after a long-press text selection.
///
/// It deliberately carries a single action: highlight the selection, or
/// cancel the highlight already covering it. There is no note field, colour
/// picker, tag chooser or note list here (T3.8 explicitly excludes them).
/// The colours come from [palette], so the highlight stays single-coloured
/// and follows the active reader theme.
class HighlightPopover extends StatelessWidget {
  const HighlightPopover({
    super.key,
    required this.palette,
    required this.highlighted,
    required this.onPressed,
    this.busy = false,
  });

  final ReaderPalette palette;

  /// True when the current selection already overlaps a stored highlight, in
  /// which case the single action becomes "取消高亮".
  final bool highlighted;

  final VoidCallback onPressed;

  /// While a toggle write is in flight the action is disabled.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final label = highlighted ? '取消高亮' : '高亮';
    return Material(
      key: const ValueKey('highlight-popover'),
      color: palette.surface,
      elevation: 4,
      shadowColor: const Color(0x55000000),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('highlight-action'),
        onTap: busy ? null : onPressed,
        child: Container(
          height: 44,
          constraints: const BoxConstraints(minWidth: 88),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          child: Text(
            label,
            key: const ValueKey('highlight-action-label'),
            maxLines: 1,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: highlighted ? palette.accent : palette.ink,
            ),
          ),
        ),
      ),
    );
  }
}
