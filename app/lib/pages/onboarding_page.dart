import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../models/reader_appearance.dart';
import '../reading/reader_appearance_scope.dart';
import '../reading/reader_settings_store.dart';
import '../routes/app_routes.dart';
import '../theme/app_theme.dart';
import '../theme/reader_palette.dart';

const String _sampleTitle = '多年以后，当灯光重新落在纸页上';
const String _sampleBody =
    '多年以后，面对行刑队，奥雷里亚诺·布恩迪亚上校将会回想起父亲带他去见识冰块的那个遥远的下午。'
    '那时的马孔多还是一个二十户人家的村落。';

/// One-time welcome before the shelf is ever shown. It is intentionally a
/// typography ritual rather than a feature tour: the reader sees the exact
/// paper, type and spacing they choose, and nothing is saved as "seen" until
/// they tap [开始阅读].
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, this.database});

  final AppDatabase? database;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  ReaderAppearance _local = const ReaderAppearance();
  bool _touched = false;
  bool _finishing = false;

  void _apply(ReaderAppearance next) {
    _touched = true;
    setState(() => _local = next);
    ReaderAppearanceScope.maybeOf(context)?.onChanged(next);
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      final store = ReaderSettingsStore(
        widget.database ?? AppDatabase.instance,
      );
      await store.saveAppearance(
        ReaderAppearanceScope.maybeOf(context)?.appearance ?? _local,
      );
      await store.markOnboardingCompleted();
      if (!mounted) return;
      await Navigator.of(context)
          .pushNamedAndRemoveUntil(AppRoutes.shelf, (route) => false);
    } catch (_) {
      if (!mounted) return;
      setState(() => _finishing = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂时无法保存，请再试一次')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = ReaderAppearanceScope.maybeOf(context);
    final appearance = scope != null && !_touched ? scope.appearance : _local;
    final palette = ReaderPalettes.resolve(
      appearance,
      platformBrightness: MediaQuery.platformBrightnessOf(context),
      systemAccentColor: scope?.systemAccentColor,
    );
    final theme = ReaderTheme.forPalette(palette);
    final bodyStyle = TextStyle(
      inherit: false,
      color: palette.ink,
      fontFamily: appearance.effectiveFontFamily,
      fontFamilyFallback: appearance.effectiveFontFallback,
      fontSize: appearance.fontSize,
      height: appearance.lineHeight,
    );

    return Theme(
      data: theme,
      child: Scaffold(
        key: const ValueKey('onboarding-page'),
        backgroundColor: palette.background,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: palette.accent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.auto_stories_rounded,
                              color: palette.surface,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '纸页',
                            style: TextStyle(
                              color: palette.ink,
                              fontFamilyFallback: ReaderTheme.uiFontFallback,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '先调好这一页',
                            style: TextStyle(
                              color: palette.mutedInk,
                              fontSize: 12,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 26),
                      Text(
                        '把书页\n调成你喜欢的样子',
                        style: TextStyle(
                          color: palette.ink,
                          fontFamilyFallback: ReaderTheme.uiFontFallback,
                          fontSize: 30,
                          height: 1.24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '下面看到的，就是接下来读书时的样子。慢慢调，随时可以再改。',
                        style: TextStyle(
                          color: palette.mutedInk,
                          fontSize: 13.5,
                          height: 1.65,
                        ),
                      ),
                      const SizedBox(height: 22),
                      _ReadingPreview(
                        appearance: appearance,
                        palette: palette,
                        titleStyle: bodyStyle.copyWith(
                          fontFamilyFallback: ReaderTheme.uiFontFallback,
                          fontSize: (appearance.fontSize * 0.72).clamp(13, 22),
                          height: 1.4,
                          fontWeight: FontWeight.w700,
                          color: palette.accent,
                        ),
                        bodyStyle: bodyStyle,
                      ),
                      const SizedBox(height: 22),
                      _OnboardingSection(
                        palette: palette,
                        title: '字的样子',
                        hint: '跟随手机字体，或换一种气质',
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in ReaderFontPreset.values)
                              _Chip(
                                key: ValueKey('onboarding_font_${preset.name}'),
                                label: preset.label,
                                selected:
                                    appearance.customFontFamily == null &&
                                    appearance.font == preset,
                                palette: palette,
                                onTap: () => _apply(
                                  appearance.copyWith(
                                    font: preset,
                                    clearCustomFont: true,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _OnboardingSection(
                        palette: palette,
                        title: '纸的颜色',
                        hint: '默认跟随手机深浅色；也可以一直用某一种纸',
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final choice in ReaderPaletteChoice.values)
                              _Chip(
                                key: ValueKey(
                                  'onboarding_palette_${choice.name}',
                                ),
                                label: _paletteLabel(choice),
                                selected: appearance.palette == choice,
                                palette: palette,
                                onTap: () => _apply(
                                  appearance.copyWith(palette: choice),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _OnboardingSection(
                        palette: palette,
                        title: '留白',
                        hint: '拖到觉得舒服为止，上面的文字会立刻变化',
                        child: Column(
                          children: [
                            _OnboardingSlider(
                              label: '字号',
                              valueLabel: '${appearance.fontSize.round()}',
                              value: appearance.fontSize,
                              min: ReaderSettingsLimits.minFontSize,
                              max: ReaderSettingsLimits.maxFontSize,
                              divisions: 24,
                              key: const ValueKey('onboarding_font_size'),
                              palette: palette,
                              onChanged: (value) =>
                                  _apply(appearance.copyWith(fontSize: value)),
                            ),
                            _OnboardingSlider(
                              label: '行距',
                              valueLabel: appearance.lineHeight.toStringAsFixed(
                                1,
                              ),
                              value: appearance.lineHeight,
                              min: ReaderSettingsLimits.minLineHeight,
                              max: ReaderSettingsLimits.maxLineHeight,
                              divisions: 12,
                              key: const ValueKey('onboarding_line_height'),
                              palette: palette,
                              onChanged: (value) => _apply(
                                appearance.copyWith(lineHeight: value),
                              ),
                            ),
                            _OnboardingSlider(
                              label: '段距',
                              valueLabel:
                                  '${appearance.paragraphSpacing.round()}',
                              value: appearance.paragraphSpacing,
                              min: ReaderSettingsLimits.minParagraphSpacing,
                              max: ReaderSettingsLimits.maxParagraphSpacing,
                              divisions: 16,
                              key: const ValueKey(
                                'onboarding_paragraph_spacing',
                              ),
                              palette: palette,
                              onChanged: (value) => _apply(
                                appearance.copyWith(paragraphSpacing: value),
                              ),
                            ),
                            _OnboardingSlider(
                              label: '页边距',
                              valueLabel: '${appearance.pageMargin.round()}',
                              value: appearance.pageMargin,
                              min: ReaderSettingsLimits.minPageMargin,
                              max: ReaderSettingsLimits.maxPageMargin,
                              divisions: 20,
                              key: const ValueKey('onboarding_page_margin'),
                              palette: palette,
                              onChanged: (value) => _apply(
                                appearance.copyWith(pageMargin: value),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton(
                        key: const ValueKey('onboarding-confirm'),
                        onPressed: _finishing ? null : _finish,
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                        ),
                        child: Text(_finishing ? '正在整理…' : '开始阅读'),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '只保存在本机 · 离线可用',
                      style: TextStyle(
                        color: palette.mutedInk,
                        fontSize: 11.5,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReadingPreview extends StatelessWidget {
  const _ReadingPreview({
    required this.appearance,
    required this.palette,
    required this.titleStyle,
    required this.bodyStyle,
  });

  final ReaderAppearance appearance;
  final ReaderPalette palette;
  final TextStyle titleStyle;
  final TextStyle bodyStyle;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('onboarding_preview'),
      padding: EdgeInsets.fromLTRB(
        appearance.pageMargin.clamp(16, 36),
        appearance.pageMargin.clamp(16, 36),
        appearance.pageMargin.clamp(16, 36),
        22,
      ),
      constraints: const BoxConstraints(minHeight: 170),
      decoration: BoxDecoration(
        // The preview really is the reading surface: its fills come from the
        // same resolved palette, so switching paper/dark mode is immediate.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            palette.background,
            Color.alphaBlend(
              palette.accent.withValues(alpha: 0.045),
              palette.background,
            ),
          ],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: palette.divider),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.ink.withValues(alpha: 0.055),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '试读 · $_sampleTitle',
            key: const ValueKey('onboarding_preview_title'),
            style: titleStyle,
          ),
          SizedBox(height: appearance.paragraphSpacing.clamp(8, 24)),
          Text(
            _sampleBody,
            key: const ValueKey('onboarding_preview_body'),
            style: bodyStyle,
          ),
        ],
      ),
    );
  }
}

class _OnboardingSection extends StatelessWidget {
  const _OnboardingSection({
    required this.title,
    required this.hint,
    required this.child,
    required this.palette,
  });

  final String title;
  final String hint;
  final Widget child;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              color: palette.ink,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            hint,
            style: TextStyle(
              color: palette.mutedInk,
              fontSize: 11.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 11),
          child,
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.palette,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? palette.accent : palette.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: selected ? palette.accent : palette.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46, minWidth: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? palette.surface : palette.ink,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OnboardingSlider extends StatelessWidget {
  const _OnboardingSlider({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.palette,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ReaderPalette palette;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: palette.ink, fontSize: 13.5),
              ),
            ),
            Text(
              valueLabel,
              style: TextStyle(
                color: palette.mutedInk,
                fontSize: 12.5,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: palette.accent,
            inactiveTrackColor: palette.divider,
            thumbColor: palette.accent,
            overlayColor: palette.accent.withValues(alpha: 0.12),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

String _paletteLabel(ReaderPaletteChoice choice) {
  return switch (choice) {
    ReaderPaletteChoice.auto => '自动',
    ReaderPaletteChoice.pureWhite => '纯白',
    ReaderPaletteChoice.day => '暖纸',
    ReaderPaletteChoice.eyeCare => '护眼',
    ReaderPaletteChoice.night => '夜间',
  };
}
