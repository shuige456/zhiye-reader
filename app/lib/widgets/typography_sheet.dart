import 'package:material_ui/material_ui.dart';

import '../models/reader_appearance.dart';
import '../reading/chapter_layout.dart';
import '../services/local_font_repository.dart';
import '../theme/reader_palette.dart';

/// Valid ranges for the five typography controls. They match the bounds the
/// reader controller and layout accept (font size 12–36, line height 1.2–2.4,
/// paragraph spacing 0–32, page margin 8–48 logical pixels).
abstract final class _TypographyBounds {
  static const double minFontSize = 12;
  static const double maxFontSize = 36;
  static const double minLineHeight = 1.2;
  static const double maxLineHeight = 2.4;
  static const double minParagraphSpacing = 0;
  static const double maxParagraphSpacing = 32;
  static const double minPageMargin = 8;
  static const double maxPageMargin = 48;
}

/// Opens the typography bottom sheet used by the reader.
///
/// [onChanged] fires synchronously for every user adjustment with the complete
/// next [ReaderAppearance]; the caller owns persisting it and re-laying out
/// the page. In the reader this is wired to
/// `ReaderController.updateAppearance`, which keeps the current character
/// anchor while repaginating.
///
/// The sheet keeps its own copy of the appearance while it is open so sliders
/// and the live preview respond immediately even though the modal route is not
/// rebuilt by the reader page. The barrier dismisses the sheet; the explicit
/// close button sits in the header. The sheet is bottom-safe-area aware.
Future<void> showTypographySheet(
  BuildContext context, {
  required ReaderAppearance appearance,
  required ReaderPalette palette,
  required ValueChanged<ReaderAppearance> onChanged,
  List<LocalFontRecord> localFonts = const <LocalFontRecord>[],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: true,
    useSafeArea: false,
    backgroundColor: palette.surface,
    barrierColor: const Color(0x99000000),
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => TypographySheet(
      appearance: appearance,
      palette: palette,
      onChanged: onChanged,
      localFonts: localFonts,
    ),
  );
}

/// Five typography controls (font, font size, line height, paragraph spacing
/// and page margin) with a short live preview.
///
/// Prefer [showTypographySheet] in the reader. The widget is public so it can
/// be embedded directly, for example in a widget test or a settings surface.
class TypographySheet extends StatefulWidget {
  const TypographySheet({
    super.key,
    required this.appearance,
    required this.palette,
    required this.onChanged,
    this.localFonts = const <LocalFontRecord>[],
    this.onClose,
  });

  /// Appearance the sheet opens with. Later external changes are picked up
  /// when the parent supplies a different value.
  final ReaderAppearance appearance;

  /// Palette used by the sheet surface, controls and preview.
  final ReaderPalette palette;

  /// Receives the full next appearance on every change; never called with an
  /// equal value or with untouched fields altered.
  final ValueChanged<ReaderAppearance> onChanged;
  final List<LocalFontRecord> localFonts;

  /// Overrides the close action. When omitted, closing pops the enclosing
  /// route (the modal sheet opened by [showTypographySheet]).
  final VoidCallback? onClose;

  @override
  State<TypographySheet> createState() => _TypographySheetState();
}

class _TypographySheetState extends State<TypographySheet> {
  late ReaderAppearance _appearance;

  @override
  void initState() {
    super.initState();
    _appearance = widget.appearance;
  }

  @override
  void didUpdateWidget(covariant TypographySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync only when the parent deliberately supplies a new appearance. A
    // rebuild that merely echoes the value captured when the sheet opened
    // must not roll back controls the user already adjusted locally.
    if (oldWidget.appearance != widget.appearance &&
        widget.appearance != _appearance) {
      _appearance = widget.appearance;
    }
  }

  void _apply(ReaderAppearance next) {
    if (next == _appearance) return;
    setState(() => _appearance = next);
    widget.onChanged(next);
  }

  void _close() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final appearance = _appearance;
    // The sheet lets its parent constrain the height (the modal route allows
    // the full screen height because it is scroll controlled) and only scrolls
    // when the content cannot fit, for example on a short screen or with
    // large text. No height cap is derived from MediaQuery here.
    return Material(
      key: const ValueKey('typography-sheet'),
      color: palette.surface,
      child: SafeArea(
        key: const ValueKey('typography-safe-area'),
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: SingleChildScrollView(
          key: const ValueKey('typography-scroll'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(palette),
              const SizedBox(height: 8),
              _buildPreview(appearance, palette),
              const SizedBox(height: 14),
              _ControlLabel(
                key: const ValueKey('typography-font-label'),
                label: '字体',
                palette: palette,
              ),
              const SizedBox(height: 8),
              _buildFontChoices(appearance, palette),
              const SizedBox(height: 2),
              _TypographySlider(
                name: 'fontSize',
                label: '字号',
                valueText: '${appearance.fontSize.round()}',
                value: _clamp(
                  appearance.fontSize,
                  _TypographyBounds.minFontSize,
                  _TypographyBounds.maxFontSize,
                ),
                min: _TypographyBounds.minFontSize,
                max: _TypographyBounds.maxFontSize,
                divisions: 24,
                palette: palette,
                onChanged: (raw) =>
                    _apply(_appearance.copyWith(fontSize: raw.roundToDouble())),
              ),
              _TypographySlider(
                name: 'lineHeight',
                label: '行距',
                valueText: appearance.lineHeight.toStringAsFixed(1),
                value: _clamp(
                  appearance.lineHeight,
                  _TypographyBounds.minLineHeight,
                  _TypographyBounds.maxLineHeight,
                ),
                min: _TypographyBounds.minLineHeight,
                max: _TypographyBounds.maxLineHeight,
                divisions: 12,
                palette: palette,
                onChanged: (raw) => _apply(
                  _appearance.copyWith(
                    lineHeight: double.parse(raw.toStringAsFixed(1)),
                  ),
                ),
              ),
              _TypographySlider(
                name: 'paragraphSpacing',
                label: '段距',
                valueText: '${appearance.paragraphSpacing.round()}',
                value: _clamp(
                  appearance.paragraphSpacing,
                  _TypographyBounds.minParagraphSpacing,
                  _TypographyBounds.maxParagraphSpacing,
                ),
                min: _TypographyBounds.minParagraphSpacing,
                max: _TypographyBounds.maxParagraphSpacing,
                divisions: 32,
                palette: palette,
                onChanged: (raw) => _apply(
                  _appearance.copyWith(paragraphSpacing: raw.roundToDouble()),
                ),
              ),
              _TypographySlider(
                name: 'pageMargin',
                label: '页边距',
                valueText: '${appearance.pageMargin.round()}',
                value: _clamp(
                  appearance.pageMargin,
                  _TypographyBounds.minPageMargin,
                  _TypographyBounds.maxPageMargin,
                ),
                min: _TypographyBounds.minPageMargin,
                max: _TypographyBounds.maxPageMargin,
                divisions: 40,
                palette: palette,
                onChanged: (raw) => _apply(
                  _appearance.copyWith(pageMargin: raw.roundToDouble()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _clamp(double value, double min, double max) {
    return value.clamp(min, max).toDouble();
  }

  Widget _buildHeader(ReaderPalette palette) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '排版',
            key: const ValueKey('typography-title'),
            style: TextStyle(
              color: palette.ink,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('typography-close'),
          tooltip: '关闭',
          onPressed: _close,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          icon: Icon(Icons.close_rounded, color: palette.ink),
        ),
      ],
    );
  }

  Widget _buildPreview(ReaderAppearance appearance, ReaderPalette palette) {
    // The same style function feeds pagination and scroll rendering, so the
    // preview shows the real body face, size, line height and ink color.
    final style = readerBodyStyle(appearance, palette);
    final horizontal = _clamp(
      appearance.pageMargin,
      _TypographyBounds.minPageMargin,
      _TypographyBounds.maxPageMargin,
    );
    final paragraphSpacing = _clamp(
      appearance.paragraphSpacing,
      _TypographyBounds.minParagraphSpacing,
      _TypographyBounds.maxParagraphSpacing,
    );
    return Container(
      key: const ValueKey('typography-preview'),
      // Grow with the sample instead of clipping the second paragraph at the
      // largest type settings. The outer sheet remains scrollable if it gets tall.
      constraints: const BoxConstraints(minHeight: 120),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: SingleChildScrollView(
        key: const ValueKey('typography-preview-scroll'),
        physics: const NeverScrollableScrollPhysics(),
        child: Padding(
          key: const ValueKey('typography-preview-margin'),
          padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '字句自有呼吸。',
                key: const ValueKey('typography-preview-text'),
                style: style,
              ),
              SizedBox(
                key: const ValueKey('typography-preview-paragraph-gap'),
                height: paragraphSpacing,
              ),
              Text(
                '这一页，还是刚才那一段。',
                key: const ValueKey('typography-preview-text-2'),
                style: style,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFontChoices(ReaderAppearance appearance, ReaderPalette palette) {
    const presets = ReaderFontPreset.values;
    final width = MediaQuery.sizeOf(context).width;
    final builtInWidth = (width - 32 - 30) / 6;
    final localWidth = (width - 32 - 16) / 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in presets)
              SizedBox(
                width: builtInWidth,
                child: _FontPresetButton(
                  key: ValueKey('typography-font-${preset.name}'),
                  label: preset.label,
                  selected:
                      appearance.customFontFamily == null &&
                      appearance.font == preset,
                  palette: palette,
                  onTap: () => _apply(
                    _appearance.copyWith(font: preset, clearCustomFont: true),
                  ),
                ),
              ),
          ],
        ),
        if (widget.localFonts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final record in widget.localFonts)
                SizedBox(
                  width: localWidth,
                  child: _FontPresetButton(
                    key: ValueKey('typography-local-font-${record.id}'),
                    label: record.label,
                    selected: appearance.customFontFamily == record.family,
                    palette: palette,
                    onTap: () => _apply(
                      _appearance.copyWith(
                        customFontFamily: record.family,
                        customFontLabel: record.label,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ControlLabel extends StatelessWidget {
  const _ControlLabel({super.key, required this.label, required this.palette});

  final String label;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        color: palette.ink,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

class _FontPresetButton extends StatelessWidget {
  const _FontPresetButton({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final ReaderPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? palette.surface : palette.ink;
    return Semantics(
      button: true,
      selected: selected,
      label: '字体 $label',
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        child: Material(
          color: selected ? palette.accent : palette.background,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: selected ? palette.accent : palette.divider,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground,
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TypographySlider extends StatelessWidget {
  const _TypographySlider({
    required this.name,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.palette,
    required this.onChanged,
  });

  final String name;
  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ReaderPalette palette;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _ControlLabel(
                  key: ValueKey('typography-$name-label'),
                  label: label,
                  palette: palette,
                ),
              ),
              Text(
                valueText,
                key: ValueKey('typography-$name-value'),
                style: TextStyle(color: palette.mutedInk, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 48,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: palette.accent,
                inactiveTrackColor: palette.divider,
                thumbColor: palette.accent,
                overlayColor: palette.accent.withValues(alpha: 0.12),
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
              ),
              child: Slider(
                key: ValueKey('typography-$name'),
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                label: valueText,
                semanticFormatterCallback: (_) => '$label $valueText',
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
