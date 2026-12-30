import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../models/reader_appearance.dart';
import '../reading/reader_appearance_scope.dart';
import '../reading/reader_settings_store.dart';
import '../services/local_font_repository.dart';
import '../theme/app_theme.dart';
import '../theme/reader_palette.dart';
import '../routes/app_routes.dart';

/// App version shown in the about section; keep in sync with pubspec.yaml.
const String kReaderAppVersion = '0.1.0+1';

/// Settings for reading typography, palette and paging.
///
/// Every change is applied to the preview immediately and queued for
/// persistence through [ReaderSettingsStore]. The page can be created without
/// arguments (`const SettingsPage()`), in which case it uses
/// [AppDatabase.instance]; widget tests may inject an in-memory database.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.database});

  final AppDatabase? database;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final ReaderSettingsStore _store;
  late final LocalFontRepository _fonts;

  ReaderAppearance _appearance = const ReaderAppearance();
  List<LocalFontRecord> _localFonts = const <LocalFontRecord>[];
  bool _importingFont = false;
  Future<void> _saves = Future<void>.value();
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    _store = ReaderSettingsStore(widget.database ?? AppDatabase.instance);
    _fonts = LocalFontRepository(widget.database ?? AppDatabase.instance);
    _load();
  }

  Future<void> _load() async {
    try {
      final loaded = await _store.loadAppearance();
      if (!mounted || _touched) return;
      setState(() => _appearance = loaded);
      await _reloadFonts();
    } catch (_) {
      // Storage unavailable (unsupported platform or closed database): keep
      // the default appearance so the page stays usable.
    }
  }

  Future<void> _reloadFonts() async {
    try {
      final records = await _fonts.list();
      if (mounted) setState(() => _localFonts = records);
    } on Object {
      // Missing font metadata behaves like "no local fonts".
    }
  }

  Future<void> _importLocalFont() async {
    if (_importingFont) return;
    setState(() => _importingFont = true);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['ttf', 'otf'],
      );
      final path = files.isEmpty ? null : files.first.path;
      if (path == null || !mounted) return;
      final record = await _fonts.importFont(sourcePath: path);
      await _reloadFonts();
      if (!mounted) return;
      _apply(
        _appearance.copyWith(
          customFontFamily: record.family,
          customFontLabel: record.label,
        ),
      );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已添加本地字体「${record.label}」')));
    } on LocalFontException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开字体文件，请重试')));
      }
    } finally {
      if (mounted) setState(() => _importingFont = false);
    }
  }

  void _apply(ReaderAppearance next) {
    _touched = true;
    setState(() => _appearance = next);
    ReaderAppearanceScope.maybeOf(context)?.onChanged(next);
    final store = _store;
    // Serialize writes so rapid slider drags persist in order and the last
    // value wins. A failed write must not block later writes.
    _saves = _saves
        .then((_) => store.saveAppearance(next))
        .catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _appearance;
    final scope = ReaderAppearanceScope.maybeOf(context);
    final palette = ReaderPalettes.resolve(
      appearance,
      platformBrightness: MediaQuery.platformBrightnessOf(context),
      systemAccentColor: scope?.systemAccentColor,
    );

    // Theme the page from the selected reader palette as well as painting it
    // directly, so controls opened from here (buttons, dialogs, the license
    // route, sliders and text selection) follow day / night / eye-care too.
    final SystemUiOverlayStyle overlayStyle =
        palette.brightness == Brightness.dark
        ? SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: palette.background,
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          )
        : SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: palette.background,
            systemNavigationBarIconBrightness: Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Theme(
        data: ReaderTheme.forPalette(palette),
        child: Scaffold(
          key: const ValueKey('settings-page'),
          backgroundColor: palette.background,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 16, 4),
                  child: Row(
                    children: [
                      TextButton.icon(
                        key: const ValueKey('settings-back'),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        label: const Text('返回'),
                        style: TextButton.styleFrom(
                          foregroundColor: palette.ink,
                          minimumSize: const Size(64, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '设置',
                        key: const ValueKey('settings-title'),
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('settings-scroll'),
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTypographySection(appearance, palette),
                        const SizedBox(height: 14),
                        _buildThemeSection(appearance, palette),
                        const SizedBox(height: 14),
                        _buildPagingSection(appearance, palette),
                        const SizedBox(height: 14),
                        _buildAboutSection(palette),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section({
    required Key key,
    required String title,
    required ReaderPalette palette,
    String? caption,
    required List<Widget> children,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: palette.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(
              caption,
              style: TextStyle(
                color: palette.mutedInk,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildTypographySection(
    ReaderAppearance appearance,
    ReaderPalette palette,
  ) {
    return _section(
      key: const ValueKey('settings_section_typography'),
      title: '排版',
      caption: '字体、字号与段落间距，修改后立即生效并保存在本机。',
      palette: palette,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in ReaderFontPreset.values)
              _ChoicePill(
                key: ValueKey('reader_settings_font_${preset.name}'),
                label: preset.label,
                selected:
                    appearance.customFontFamily == null &&
                    appearance.font == preset,
                palette: palette,
                onTap: () => _apply(
                  appearance.copyWith(font: preset, clearCustomFont: true),
                ),
              ),
            for (final record in _localFonts)
              _ChoicePill(
                key: ValueKey('reader_settings_local_font_${record.id}'),
                label: record.label,
                selected: appearance.customFontFamily == record.family,
                palette: palette,
                onTap: () => _apply(
                  appearance.copyWith(
                    customFontFamily: record.family,
                    customFontLabel: record.label,
                  ),
                ),
              ),
            _ChoicePill(
              key: const ValueKey('reader_settings_import_font'),
              label: _importingFont ? '正在读取…' : '＋ 本地字体',
              selected: false,
              palette: palette,
              onTap: _importingFont ? null : _importLocalFont,
            ),
          ],
        ),
        const SizedBox(height: 14),
        _SliderRow(
          label: '字号',
          valueText: '${appearance.fontSize.round()}',
          sliderKey: const ValueKey('reader_settings_font_size'),
          valueKey: const ValueKey('reader_settings_font_size_value'),
          value: appearance.fontSize,
          min: ReaderSettingsLimits.minFontSize,
          max: ReaderSettingsLimits.maxFontSize,
          divisions: 24,
          palette: palette,
          onChanged: (value) => _apply(appearance.copyWith(fontSize: value)),
        ),
        _SliderRow(
          label: '行距',
          valueText: appearance.lineHeight.toStringAsFixed(1),
          sliderKey: const ValueKey('reader_settings_line_height'),
          valueKey: const ValueKey('reader_settings_line_height_value'),
          value: appearance.lineHeight,
          min: ReaderSettingsLimits.minLineHeight,
          max: ReaderSettingsLimits.maxLineHeight,
          divisions: 12,
          palette: palette,
          onChanged: (value) => _apply(appearance.copyWith(lineHeight: value)),
        ),
        _SliderRow(
          label: '段距',
          valueText: '${appearance.paragraphSpacing.round()}',
          sliderKey: const ValueKey('reader_settings_paragraph_spacing'),
          valueKey: const ValueKey('reader_settings_paragraph_spacing_value'),
          value: appearance.paragraphSpacing,
          min: ReaderSettingsLimits.minParagraphSpacing,
          max: ReaderSettingsLimits.maxParagraphSpacing,
          divisions: 16,
          palette: palette,
          onChanged: (value) =>
              _apply(appearance.copyWith(paragraphSpacing: value)),
        ),
        _SliderRow(
          label: '页边距',
          valueText: '${appearance.pageMargin.round()}',
          sliderKey: const ValueKey('reader_settings_page_margin'),
          valueKey: const ValueKey('reader_settings_page_margin_value'),
          value: appearance.pageMargin,
          min: ReaderSettingsLimits.minPageMargin,
          max: ReaderSettingsLimits.maxPageMargin,
          divisions: 20,
          palette: palette,
          onChanged: (value) => _apply(appearance.copyWith(pageMargin: value)),
        ),
        const SizedBox(height: 6),
        Container(
          key: const ValueKey('reader_settings_preview'),
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: appearance.pageMargin,
            vertical: 14,
          ),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '预览',
                style: TextStyle(
                  color: palette.mutedInk,
                  fontSize: 11,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '风从山谷里来，翻过一页，天就亮了。',
                key: const ValueKey('reader_settings_preview_text'),
                style: TextStyle(
                  color: palette.ink,
                  fontFamily: appearance.effectiveFontFamily,
                  fontFamilyFallback: appearance.effectiveFontFallback,
                  fontSize: appearance.fontSize,
                  height: appearance.lineHeight,
                ),
              ),
              SizedBox(height: appearance.paragraphSpacing),
              Text(
                '字里行间有光。把字号、行距、段距和页边距调到读起来最舒服的位置。',
                key: const ValueKey('reader_settings_preview_text_second'),
                style: TextStyle(
                  color: palette.ink,
                  fontFamily: appearance.effectiveFontFamily,
                  fontFamilyFallback: appearance.effectiveFontFallback,
                  fontSize: appearance.fontSize,
                  height: appearance.lineHeight,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildThemeSection(
    ReaderAppearance appearance,
    ReaderPalette palette,
  ) {
    return _section(
      key: const ValueKey('settings_section_theme'),
      title: '主题',
      caption: '跟随手机深浅色，也可以固定一种纸色和克制的点缀色。',
      palette: palette,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in ReaderPaletteChoice.values)
              _ChoicePill(
                key: ValueKey('reader_settings_palette_${choice.name}'),
                label: _paletteLabel(choice),
                selected: appearance.palette == choice,
                palette: palette,
                onTap: () => _apply(appearance.copyWith(palette: choice)),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text('点缀色', style: TextStyle(color: palette.ink, fontSize: 13.5)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final accent in ReaderAccentChoice.values)
              _ChoicePill(
                key: ValueKey('reader_settings_accent_${accent.name}'),
                label: _accentLabel(accent),
                selected: appearance.accent == accent,
                palette: palette,
                onTap: () => _apply(appearance.copyWith(accent: accent)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPagingSection(
    ReaderAppearance appearance,
    ReaderPalette palette,
  ) {
    return _section(
      key: const ValueKey('settings_section_paging'),
      title: '翻页',
      caption: '选择阅读时的页面推进方式。',
      palette: palette,
      children: [
        Row(
          children: [
            for (final mode in const [
              ReaderViewMode.scroll,
              ReaderViewMode.paged,
            ]) ...[
              if (mode != ReaderViewMode.scroll) const SizedBox(width: 8),
              Expanded(
                child: _ChoicePill(
                  key: ValueKey('reader_settings_mode_${mode.name}'),
                  label: _modeLabel(mode),
                  selected: appearance.mode == mode,
                  palette: palette,
                  onTap: () => _apply(appearance.copyWith(mode: mode)),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildAboutSection(ReaderPalette palette) {
    return _section(
      key: const ValueKey('settings_section_about'),
      title: '关于',
      palette: palette,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '版本',
                style: TextStyle(color: palette.mutedInk, fontSize: 14),
              ),
            ),
            Text(
              kReaderAppVersion,
              key: const ValueKey('reader_settings_version'),
              style: TextStyle(
                color: palette.ink,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, thickness: 1, color: palette.divider),
        ),
        Text(
          '本地存储',
          key: const ValueKey('reader_settings_storage_title'),
          style: TextStyle(
            color: palette.ink,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '导入的书籍副本保存在本机应用文档目录的 books/ 中；元数据、阅读进度、设置、书签和高亮保存在应用文档目录的 reader.sqlite 数据库里，不会离开这台设备。',
          key: const ValueKey('reader_settings_storage_note'),
          style: TextStyle(color: palette.mutedInk, fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          // The license page inherits its theme from the context passed to
          // showLicensePage, so capture from below the local Theme above.
          child: Builder(
            builder: (licenseContext) => TextButton(
              key: const ValueKey('reader_settings_licenses'),
              onPressed: () {
                showLicensePage(
                  context: licenseContext,
                  applicationName: '纸页阅读',
                  applicationVersion: kReaderAppVersion,
                );
              },
              style: TextButton.styleFrom(
                foregroundColor: palette.ink,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                tapTargetSize: MaterialTapTargetSize.padded,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: palette.divider),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '开源许可',
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: palette.mutedInk,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            key: const ValueKey('reader_settings_replay_onboarding'),
            onPressed: () =>
                Navigator.of(context).pushNamed(AppRoutes.onboarding),
            style: TextButton.styleFrom(
              foregroundColor: palette.ink,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: palette.divider),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '重新查看排版引导',
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.mutedInk,
                  size: 22,
                ),
              ],
            ),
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
    ReaderPaletteChoice.day => '日间',
    ReaderPaletteChoice.eyeCare => '护眼',
    ReaderPaletteChoice.night => '夜间',
  };
}

String _accentLabel(ReaderAccentChoice choice) {
  return switch (choice) {
    ReaderAccentChoice.brand => '暖棕',
    ReaderAccentChoice.mist => '雾蓝',
    ReaderAccentChoice.moss => '苔绿',
    ReaderAccentChoice.clay => '陶土',
    ReaderAccentChoice.system => '跟随系统',
  };
}

String _modeLabel(ReaderViewMode mode) {
  switch (mode) {
    case ReaderViewMode.scroll:
      return '滚动';
    case ReaderViewMode.paged:
      return '翻页';
  }
}

class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.palette,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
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
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: selected ? palette.accent : palette.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: 48,
              minWidth: 48,
              maxWidth: 184,
            ),
            // Keep the pill intrinsic-width inside a Wrap so several compact
            // choices share one line. Inside a Row/Expanded the incoming tight
            // width still makes it fill the available slot.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Align(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: selected ? palette.surface : palette.ink,
                    fontSize: 14,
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

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.sliderKey,
    required this.valueKey,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.palette,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final Key sliderKey;
  final Key valueKey;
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
                style: TextStyle(color: palette.ink, fontSize: 14),
              ),
            ),
            Text(
              valueText,
              key: valueKey,
              style: TextStyle(
                color: palette.mutedInk,
                fontSize: 13,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          // Keep the page's palette-derived slider theme (thumb, overlay
          // touch area, disabled colors) and only tune it for this compact
          // settings row.
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: palette.accent,
            inactiveTrackColor: palette.divider,
            thumbColor: palette.accent,
            overlayColor: palette.accent.withValues(alpha: 0.12),
            valueIndicatorColor: palette.accent,
            valueIndicatorTextStyle: TextStyle(color: palette.surface),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            key: sliderKey,
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            label: valueText,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
