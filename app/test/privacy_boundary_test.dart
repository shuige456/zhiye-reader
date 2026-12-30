// ignore_for_file: avoid_print
// Findings are printed deliberately so a failing boundary check is actionable.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// T5.2 / E2 / E4 static privacy boundary for v1.0's local-only reader.
///
/// Scope: app/lib Dart source, direct pubspec dependencies, and app Android
/// source-set manifests. This is a deterministic source guard, not a runtime
/// network capture or a proof about plugin/native code or the compiler.
/// Generated Drift code is excluded: app_database.g.dart is schema plumbing,
/// not a hand-written feature surface.

class _Rule {
  const _Rule(this.id, this.pattern, {this.allow});
  final String id;
  final RegExp pattern;
  final bool Function(String path, String token)? allow;
}

class _SourceFile {
  _SourceFile(this.path, this.raw) : code = _stripDartComments(raw);
  final String path;
  final String raw;
  final String code;
}

class _Finding {
  const _Finding(this.rule, this.path, this.line, this.token, this.excerpt);
  final String rule, path, token, excerpt;
  final int line;

  @override
  String toString() =>
      '$path:$line [$rule] "$token" | ${excerpt.isEmpty ? '<blank>' : excerpt}';
}

class _Dependency {
  const _Dependency(this.name, this.section, this.line, this.rawLine);
  final String name, section, rawLine;
  final int line;
}

final List<_Rule> _packageRules = [
  _Rule(
    'dependency-network',
    RegExp(
      r'^(?:http|http2|dio|dio_\w+|web|web_socket|web_socket_channel|shelf|shelf_\w+|grpc|grpc_\w+|graphql|graphql_flutter|socket_io_client|chopper|retrofit|retrofit_flutter|http_multi_server|universal_html|webview_flutter(?:_\w+)?|flutter_inappwebview(?:_\w+)?|url_launcher(?:_\w+)?|connectivity_plus|internet_connection_checker(?:_\w+)?)$',
    ),
  ),
  _Rule(
    'dependency-telemetry-ads',
    RegExp(
      r'^(?:sentry(?:_flutter)?|bugsnag(?:_flutter)?|firebase_analytics|firebase_crashlytics|firebase_performance|firebase_messaging|mixpanel(?:_flutter)?|amplitude(?:_flutter)?|segment|segment_analytics|datadog(?:_flutter_plugin)?|appcenter(?:_\w+)?|newrelic(?:_\w+)?|instabug(?:_flutter)?|flutter_bugly|bugly|umeng(?:_\w+)?|talkingdata(?:_\w+)?|growingio(?:_\w+)?|sensorsdata(?:_\w+)?|countly(?:_flutter_sdk)?|smartlook(?:_flutter)?|posthog(?:_flutter)?|matomo(?:_flutter)?|appmetrica(?:_\w+)?|adjust(?:_flutter)?|appsflyer(?:_flutter)?|branch(?:_flutter)?|kochava|tenjin|singular(?:_flutter)?|google_mobile_ads|admob|ad_mob|facebook_audience_network|audience_network|unity_ads|ironsource|applovin(?:_\w+)?|pangle(?:_flutter)?|bytedance_ads|tencent_ads|huawei_ads|onesignal_flutter|jpush_flutter(?:_plugin)?|getui(?:_\w+)?|umeng_push_sdk)$',
    ),
  ),
  _Rule(
    'dependency-auth-cloud',
    RegExp(
      r'^(?:firebase_\w+|supabase(?:_\w+)?|appwrite|pocketbase|parse_server_sdk(?:_flutter)?|amplify(?:_\w+)?|google_sign_in|sign_in_with_apple|flutter_facebook_auth|facebook_auth|oauth2|openid_client|wechat_kit|fluwx|tencent_kit)$',
    ),
  ),
  _Rule(
    'dependency-ai-tts',
    RegExp(
      r'^(?:google_generative_ai|openai|openai_dart|anthropic(?:_sdk)?|langchain(?:_\w+)?|llamaindex(?:_\w+)?|flutter_tts|tts|tts_flutter|speech_to_text|dart_openai|mistralai|ollama|pdf_reflow\w*)$',
    ),
  ),
  _Rule(
    'dependency-payment',
    RegExp(
      r'^(?:in_app_purchase(?:_\w+)?|purchases_flutter|purchases_ui_flutter|flutter_inapp_purchase|billing(?:_\w+)?|paywall(?:_\w+)?|superwall(?:_\w+)?|adapty(?:_flutter)?|revenuecat|purchases_\w+|stripe(?:_flutter)?|flutter_paystack|pay)$',
    ),
  ),
];

final Set<String> _networkPermissions = {
  'android.permission.INTERNET',
  'android.permission.ACCESS_NETWORK_STATE',
};
const Set<String> _forbiddenDartImports = {
  'dart:html',
  'dart:js',
  'dart:js_util',
  'dart:js_interop',
  'dart:web_gl',
};

final RegExp _dartImport = RegExp(
  r'''^[ \t]*(?:import|export)[ \t]+r?['"]([^'"]+)['"]''',
  multiLine: true,
);
final RegExp _permission = RegExp(
  r'''<uses-permission(?:-[a-zA-Z0-9_]+)?\b[^>]*?\bandroid:name\s*=\s*["']([^"']+)["']''',
  dotAll: true,
);

/// Narrow syntax allowlists; these are not whole-feature exemptions.
/// `tag` in the EPUB tokenizer is an HTML element name (`tagPattern`,
/// `_blockTags`); book-label identifiers such as `tagId`/`tagName` or `标签`
/// still fail even in that file. `folder` in import_service is the local
/// app-private `documents/books` directory, not a folder-organization feature.
bool _allowKnownSyntax(String path, String token) {
  return (path == 'lib/services/epub_parser.dart' && token == 'tag') ||
      (path == 'lib/services/import_service.dart' && token == 'folder');
}

/// The user explicitly asked (2026-12-30) for a shelf entry that opens the
/// Z-Library site in the system browser. Only the label/key and the single
/// external-link service are allowed to mention it; no fetching, book-source
/// parsing, or in-app browsing exists, and other files still fail the rule.
bool _allowExplicitZLibraryLink(String path, String token) {
  final lower = token.toLowerCase();
  return (lower == 'z-library' || lower == 'zlibrary') &&
      (path == 'lib/pages/shelf_page.dart' ||
          path == 'lib/services/system_platform_service.dart');
}

String _allowNote(String token) {
  final lower = token.toLowerCase();
  if (token == 'tag') {
    return 'HTML element variable in EPUB tokenizer; not a book-label feature';
  }
  if (token == 'AnnotatedRegion') {
    return 'Flutter framework widget for status-bar icon brightness; not an annotation feature';
  }
  if (lower == 'z-library' || lower == 'zlibrary') {
    return 'User-requested external browser link on the shelf; no in-app book source or fetching';
  }
  return 'local app-private books directory variable; not folder organization';
}

/// Blanks Dart comments while preserving every character offset and newline,
/// so findings point at the original line and string literals stay scannable.
String _stripDartComments(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      out.write('  ');
      i += 2;
      while (i < source.length && source[i] != '\n' && source[i] != '\r') {
        out.write(' ');
        i++;
      }
      continue;
    }
    if (source.startsWith('/*', i)) {
      var depth = 1;
      out.write('  ');
      i += 2;
      while (i < source.length && depth > 0) {
        if (source.startsWith('/*', i)) {
          depth++;
          out.write('  ');
          i += 2;
        } else if (source.startsWith('*/', i)) {
          depth--;
          out.write('  ');
          i += 2;
        } else {
          out.write(source[i] == '\n' ? '\n' : ' ');
          i++;
        }
      }
      continue;
    }
    final quote = source[i];
    if (quote == "'" || quote == '"') {
      final raw =
          i > 0 &&
          source[i - 1] == 'r' &&
          (i < 2 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(source[i - 2]));
      final triple =
          i + 2 < source.length &&
          source[i + 1] == quote &&
          source[i + 2] == quote;
      final delimiter = source.substring(i, i + (triple ? 3 : 1));
      out.write(delimiter);
      var j = i + delimiter.length;
      while (j < source.length) {
        if (!raw && source[j] == '\\' && j + 1 < source.length) {
          out.write(source.substring(j, j + 2));
          j += 2;
        } else if (source.startsWith(delimiter, j)) {
          out.write(delimiter);
          j += delimiter.length;
          break;
        } else if (!triple && (source[j] == '\n' || source[j] == '\r')) {
          break; // Unterminated single-line literal: let the outer loop resume.
        } else {
          out.write(source[j]);
          j++;
        }
      }
      i = j;
      continue;
    }
    out.write(source[i]);
    i++;
  }
  return out.toString();
}

int _lineAt(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

String _lineText(String text, int offset) {
  final start = text.lastIndexOf('\n', offset) + 1;
  final endAt = text.indexOf('\n', offset);
  final end = endAt < 0 ? text.length : endAt;
  final line = text.substring(start, end).trim();
  return line.length > 220 ? '${line.substring(0, 217)}...' : line;
}

_Finding _finding(String rule, _SourceFile file, int offset, String token) =>
    _Finding(
      rule,
      file.path,
      _lineAt(file.raw, offset),
      token,
      _lineText(file.raw, offset),
    );

List<_Finding> _scanContent(
  Iterable<_Rule> rules,
  Iterable<_SourceFile> files, {
  List<String>? allowed,
}) {
  final found = <_Finding>[];
  for (final rule in rules) {
    for (final file in files) {
      for (final match in rule.pattern.allMatches(file.code)) {
        final token = match.group(0)!;
        if (rule.allow?.call(file.path, token) ?? false) {
          allowed?.add(
            '${file.path}:${_lineAt(file.raw, match.start)} '
            '"$token" - ${_allowNote(token)}',
          );
        } else {
          found.add(_finding(rule.id, file, match.start, token));
        }
      }
    }
  }
  return found;
}

List<_Finding> _scanImports(Iterable<_SourceFile> files, List<_Rule> rules) {
  final found = <_Finding>[];
  for (final file in files) {
    for (final match in _dartImport.allMatches(file.code)) {
      final uri = match.group(1)!;
      if (_forbiddenDartImports.contains(uri)) {
        found.add(
          _finding('import-network-capable-sdk', file, match.start, uri),
        );
      }
      if (!uri.startsWith('package:')) continue;
      final name = uri.substring('package:'.length).split('/').first;
      for (final rule in rules) {
        if (rule.pattern.hasMatch(name)) {
          found.add(_finding('import-${rule.id}', file, match.start, uri));
        }
      }
    }
  }
  return found;
}

void _report(String label, List<_Finding> findings) {
  for (final finding in findings) {
    print('[privacy-boundary][$label] VIOLATION $finding');
  }
  print('[privacy-boundary][$label] ${findings.length} violation(s)');
}

List<_Dependency> _directDependencies(String yaml) {
  const sections = {'dependencies', 'dev_dependencies', 'dependency_overrides'};
  final found = <_Dependency>[];
  String? section;
  final lines = yaml.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final top = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*):').firstMatch(line);
    if (top != null) {
      section = top.group(1);
      continue;
    }
    if (!sections.contains(section)) continue;
    final entry = RegExp(r'^  ([A-Za-z_][A-Za-z0-9_]*):').firstMatch(line);
    if (entry != null) {
      found.add(_Dependency(entry.group(1)!, section!, i + 1, line));
    }
  }
  return found;
}

String _normalize(String path) => path.replaceAll('\\', '/');

String _relative(Directory root, File file) {
  final prefix = '${_normalize(root.path).replaceAll(RegExp(r'/+$'), '')}/';
  final full = _normalize(file.path);
  return full.startsWith(prefix) ? full.substring(prefix.length) : full;
}

Directory _appRoot() {
  final cwd = Directory.current;
  if (File('${cwd.path}${Platform.pathSeparator}pubspec.yaml').existsSync()) {
    return cwd;
  }
  final nested = Directory('${cwd.path}${Platform.pathSeparator}app');
  if (File('${nested.path}${Platform.pathSeparator}pubspec.yaml')
      .existsSync()) {
    return nested;
  }
  throw StateError(
    'Run from app/ or the workspace root; no pubspec.yaml in ${cwd.path}',
  );
}

String _stripXmlComments(String raw) => raw.replaceAllMapped(
  RegExp(r'<!--[\s\S]*?-->'),
  (match) => match.group(0)!.replaceAll(RegExp(r'[^\n]'), ' '),
);

List<_Rule> get _networkApiRules => [
  _Rule(
    'network-dart-io-client',
    RegExp(
      r'\b(?:HttpClient\w*|HttpServer|HttpOverrides|WebSocket|Socket|RawSocket|RawServerSocket|RawSynchronousSocket|ServerSocket|RawDatagramSocket|SecureSocket|InternetAddress|NetworkInterface)\b',
    ),
  ),
  _Rule(
    'network-flutter-assets',
    RegExp(r'\b(?:NetworkImage|NetworkAssetBundle)\b|\bImage\.network\b'),
  ),
];

final List<_Rule> _contentRules = [
  _Rule(
    'redline-auth-account',
    RegExp(
      r'''\b(?:logged[ _-]?in|login\w*|logout\w*|sign[ _-]?in\w*|sign[ _-]?up\w*|signin\w*|signup\w*|register\w*|registration\w*|createAccount\w*|deleteAccount\w*|accounts?|account(?:Id|Name|Email|Info|Manager|Service|Repository|Page|Screen|Controller|Provider|Api|Model|Table|Dao|Store|Settings?)\w*|oauth\w*|auth(?:enticat\w*|oriz\w*|Token\w*|Header\w*|Provider\w*|Service\w*|Manager\w*|Session\w*|Client\w*|Repo\w*)|sessionToken\w*|accessToken\w*|refreshToken\w*|cloudSync\w*|syncToCloud\w*|cloudBackup\w*|multiDevice\w*|sso|saml)\b|登录|注册|账号|账户|注销|云同步|云备份|找回密码''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-ads-recommendation',
    RegExp(
      r'''\b(?:ads?|advert\w*|adMob\w*|adsense\w*|bannerAd\w*|adBanner\w*|adUnit\w*|adSlot\w*|rewardedAd\w*|interstitialAd\w*|nativeAd\w*|sponsor\w*|promo\w*|recommend\w*|marketingPopup\w*|ratingPrompt\w*|ratingDialog\w*|rateApp\w*|inAppReview\w*|reviewPrompt\w*|(?:load|show|display|request|create|initialize?)\w*Ads?)\b|广告|推广|推荐|评分弹窗|评分请求|引导弹窗''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-ai-identifiers',
    RegExp(
      r'\b(?:AI|Ai|ai)(?:[A-Z][A-Za-z0-9]*|_[a-zA-Z0-9_]+)?\b|\b(?:LLM|GPT|ChatGPT|OpenAI|Anthropic|Claude|Gemini|OCR)\b',
    ),
  ),
  _Rule(
    'redline-ai-services',
    RegExp(
      r'''\b(?:openai|anthropic|claude|gemini|chatgpt|gpt\w*|qwen\w*|deepseek\w*|llm\w*|ocr\w*|chatbot\w*|chatService\w*|chatClient\w*|chatPage\w*|chatScreen\w*|chatMessage\w*|chatRoom\w*|chatProvider\w*|chatRepository\w*|chatApi\w*|summarize\w*|summarization\w*|summarizer\w*|(?:book|chapter|text|ai|generate)Summary\w*|summary(?:Service|Provider|Repository|Generator|Engine|Panel|Card|Sheet|Page)\w*|inference(?:Api|Client|Service|Engine)\w*|transformerModel\w*)\b|ai摘要|智能摘要|摘要生成|智能问答|问答助手''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-tts-translation',
    RegExp(
      r'''\b(?:TTS|textToSpeech\w*|speechSynthesis\w*|speechSynthesizer\w*|flutterTts\w*|ttsService\w*|ttsPlayer\w*|ttsEngine\w*|readAloud\w*|speechToText\w*|voiceReader\w*|voiceService\w*|speak\w*|dictionary(?:Service|Lookup|Popup|Page|Entry|Query|Repository|Provider)\w*|lookupDictionary\w*|translate(?:Book|Text|Chapter|Selection|Page|Service|Client|Api|Provider)\w*|translation(?:Service|Provider|Repository|Page|Popup|Engine|Api|Client)?\w*|translator(?:Service|Client|Api|Engine)?\w*)\b|朗读|听书|语音合成|语音播报|语音朗读|词典|翻译|划词翻译|整本翻译''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-pdf-reflow',
    RegExp(
      r'''\b(?:pdf\w*reflow\w*|reflow\w*pdf\w*|rewrapPdf\w*|reflow(?:Engine|Service|Page|Layout|Mode)\w*)\b|PDF\s*重排|重排\s*PDF''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-notes-annotations',
    RegExp(
      r'''\b(?:annotat\w*|notes?|note(?:Id|Name|Title|Content|Text|List|Editor|Book|Page|Card|Item|Service|Repository|Provider|Controller|Exporter|Export|Search|Manager|Store|Dao|Table|Model)\w*|(?:add|save|edit|delete|remove|export|import|search|create|load|list)Notes?\w*)\b|批注|笔记|笔记导出|批注导出|笔记搜索''',
      caseSensitive: false,
    ),
    // Flutter's AnnotatedRegion<SystemUiOverlayStyle> sets status-bar and
    // navigation-bar icon brightness on reading and settings screens. It is
    // framework presentation syntax, not a note/annotation feature.
    allow: (path, token) =>
        (path == 'lib/pages/reader_page.dart' ||
            path == 'lib/pages/settings_page.dart' ||
            path == 'lib/app.dart') &&
        token == 'AnnotatedRegion',
  ),
  _Rule(
    'redline-tags-organization',
    RegExp(
      r'''\b(?:tags?|categor(?:y|ies|ize|ized|ization|ise|ised|isation)\w*|folders?|smartFilter\w*|customSort\w*|customOrder\w*|tabManager\w*|documentTabs?\w*|folderPicker\w*|folderPage\w*|folderService\w*)\b|标签|分类|文件夹|收藏夹|书单|分组|标签页|智能筛选|自定义排序|多文档标签''',
      caseSensitive: false,
    ),
    allow: _allowKnownSyntax,
  ),
  _Rule(
    'redline-reading-stats',
    RegExp(
      r'''\b(?:readingStats?\w*|bookStats?\w*|userStats?\w*|libraryStats?\w*|statsService\w*|statistics\w*|analytics\w*|telemetry\w*|achievements?\w*|readingStreak\w*|streakDays?\w*|readingTime\w*|readingDuration\w*|readingTimer\w*|readingSession\w*|trackReading\w*|timeSpentReading\w*|usageDuration\w*|sessionDuration\w*|trackEvent\w*|logEvent\w*|reportEvent\w*|crashReport\w*|crashlytics\w*|bugReport\w*|bugsnag\w*|sentry\w*)\b|阅读统计|阅读时长|时长记录|统计时长|阅读成就|打卡|学习统计''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-monetization',
    RegExp(
      r'''\b(?:inAppPurchase\w*|iap\w*|purchases?\w*|billing\w*|paidSubscription\w*|premiumSubscription\w*|vipSubscription\w*|membershipSubscription\w*|billingSubscription\w*|renewSubscription\w*|cancelSubscription\w*|restoreSubscription\w*|subscription(?:Plan|Manager|Service|Status|Tier|Level|Page|Screen|Offer|Product|Model|Info|Details?|Repository|Provider|Controller|Store|Purchase|Billing|Payment|Account|Expiry|Renewal|Button|Card|Popup)\w*|membership\w*|vip\w*|premium\w*|entitlement\w*|paywall\w*|checkout\w*|stripe\w*|revenuecat\w*|adapty\w*|payment\w*)\b|会员|内购|付费|订阅|购买|支付|解锁全部|解锁章节|升级会员''',
      caseSensitive: false,
    ),
  ),
  _Rule(
    'redline-remote-book-sources',
    RegExp(
      r'''\b(?:onlineLibrary\w*|onlineBookstore\w*|onlineBooks?\w*|bookSource\w*|remoteSource\w*|remoteLibrary\w*|remoteBook\w*|z-?library|libgen\w*|annasArchive\w*|gutenberg\w*|standardEbooks\w*|opds\w*|calibreServer\w*|webdav\w*)\b|书源|在线书库|在线书城|在线图书|盗版|第三方书源''',
      caseSensitive: false,
    ),
    allow: _allowExplicitZLibraryLink,
  ),
  _Rule(
    'redline-custom-ux',
    RegExp(
      r'''\b(?:customGestures?\w*|gestureSettings?\w*|customToolbar\w*|toolbarSettings?\w*|customPageTurn\w*|pageTurnAnimation\w*|pageTurnEffect\w*|pageFlipAnimation\w*|screenBrightness\w*|brightness(?:Slider|Control|Settings?|Overlay|Level|Manager)\w*|brightnessAdjust\w*)\b|自定义手势|自定义工具栏|自定义翻页|翻页动画|页面切换动画|亮度调节|屏幕亮度|系统亮度''',
      caseSensitive: false,
    ),
  ),
];

void main() {
  final app = _appRoot();
  final lib = Directory('${app.path}${Platform.pathSeparator}lib');
  final dartFiles =
      lib
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final skipped = <String>[];
  final sources = <_SourceFile>[];
  for (final file in dartFiles) {
    final path = _relative(app, file);
    if (_normalize(file.path).endsWith('/app_database.g.dart')) {
      skipped.add(path);
    } else {
      sources.add(_SourceFile(path, file.readAsStringSync()));
    }
  }
  print(
    '[privacy-boundary] scanned ${sources.length} hand-written Dart files under lib/; '
    'excluded generated: ${skipped.isEmpty ? '<none>' : skipped.join(', ')}',
  );

  test('lib source has no network client imports or APIs', () {
    expect(
      sources,
      isNotEmpty,
      reason: 'Expected hand-written files under app/lib',
    );
    final networkPkg = _packageRules.where((r) => r.id == 'dependency-network');
    final findings = <_Finding>[
      ..._scanContent(_networkApiRules, sources),
      ..._scanImports(sources, networkPkg.toList()),
    ];
    _report('network', findings);
    expect(findings, isEmpty, reason: findings.join('\n'));
  });

  test('lib source has no red-line feature identifiers or SDK imports', () {
    final allowed = <String>[];
    final findings = <_Finding>[
      ..._scanContent(_contentRules, sources, allowed: allowed),
      ..._scanImports(sources, _packageRules),
    ];
    for (final entry in allowed) {
      print('[privacy-boundary][allowlisted] $entry');
    }
    _report('redline-features', findings);
    expect(findings, isEmpty, reason: findings.join('\n'));
  });

  test('direct dependencies contain no network, telemetry/ad, account, AI or payment SDK', () {
    final pubspecFile = File(
      '${app.path}${Platform.pathSeparator}pubspec.yaml',
    );
    final yaml = pubspecFile.readAsStringSync();
    final deps = _directDependencies(yaml);
    final bySection = <String, List<String>>{};
    for (final dep in deps) {
      (bySection[dep.section] ??= []).add(dep.name);
    }
    print(
      '[privacy-boundary][dependencies] scanned ${deps.length} direct entries: $bySection',
    );
    final findings = <_Finding>[];
    for (final dep in deps) {
      for (final rule in _packageRules) {
        if (rule.pattern.hasMatch(dep.name)) {
          findings.add(
            _Finding(
              rule.id,
              'pubspec.yaml',
              dep.line,
              dep.name,
              dep.rawLine.trim(),
            ),
          );
        }
      }
    }
    _report('dependencies', findings);
    expect(
      deps.map((d) => d.name),
      containsAll(['flutter', 'drift', 'pdf_reader', 'flutter_test']),
      reason: 'Dependency parser must find known direct entries',
    );
    expect(findings, isEmpty, reason: findings.join('\n'));
  });

  test('release manifests declare no network permission; development-only grants are reported', () {
    final manifestsDir = Directory(
      '${app.path}${Platform.pathSeparator}android${Platform.pathSeparator}app${Platform.pathSeparator}src',
    );
    final manifests =
        manifestsDir
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (file) => _normalize(file.path).endsWith('/AndroidManifest.xml'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(
      manifests,
      isNotEmpty,
      reason: 'Expected Android source-set manifests',
    );
    final releaseFindings = <_Finding>[];
    final developmentFindings = <_Finding>[];
    final developmentInternet = <String>[];
    for (final file in manifests) {
      final raw = file.readAsStringSync();
      final code = _stripXmlComments(raw);
      final path = _relative(app, file);
      final variant =
          RegExp(r'^android/app/src/([^/]+)/AndroidManifest\.xml$')
              .firstMatch(path)
              ?.group(1) ??
          'unknown';
      final developmentOnly = variant == 'debug' || variant == 'profile';
      final permissions = _permission.allMatches(code).toList();
      print(
        '[privacy-boundary][manifest] $path variant=$variant permissions=${permissions.map((m) => m.group(1)).toList()}',
      );
      for (final match in permissions) {
        final permission = match.group(1)!;
        final finding = _finding(
          'manifest-network-permission',
          _SourceFile(path, raw),
          match.start,
          permission,
        );
        // Stock Flutter debug/profile manifests add INTERNET for dev tooling.
        // They are not release source sets: surface the real grant, but only
        // ACCESS_NETWORK_STATE (or an equivalent dev grant) is a violation here.
        if (developmentOnly && permission == 'android.permission.INTERNET') {
          developmentInternet.add(
            '${finding.path}:${finding.line} $permission',
          );
        } else if (_networkPermissions.contains(permission)) {
          (developmentOnly ? developmentFindings : releaseFindings).add(
            finding,
          );
        }
      }
    }
    for (final entry in developmentInternet) {
      print(
        '[privacy-boundary][development-only-grant] $entry '
        '- Flutter debug/profile tooling; report explicitly, not a release violation',
      );
    }
    _report('manifest-release', releaseFindings);
    _report('manifest-development', developmentFindings);
    expect(releaseFindings, isEmpty, reason: releaseFindings.join('\n'));
    expect(
      developmentFindings,
      isEmpty,
      reason: developmentFindings.join('\n'),
    );
  });

  test('guard self-check catches planted violations but ignores comments and lawful vocabulary', () {
    final clean = _SourceFile('lib/example.dart', r'''
// 推荐 广告 登录 注册 批注 笔记 标签 阅读统计 时长 会员 内购 翻译 词典 朗读 AI TTS 书源
/* package:http/http.dart HttpClient WebSocket.connect Socket.connect NetworkImage tags notes */
final heading = 'Highlight 书签 bookmark author async detail';
final tick = Duration(milliseconds: 180);
final setting = debugShowCheckedModeBanner;
StreamSubscription<String>? subscription;
final sortOption = 'recent';
''');
    final cleanAllowed = <String>[];
    expect(
      _scanContent(_contentRules, [clean], allowed: cleanAllowed),
      isEmpty,
    );
    expect(_scanContent(_networkApiRules, [clean]), isEmpty);
    expect(_scanImports([clean], _packageRules), isEmpty);
    expect(cleanAllowed, isEmpty);

    // The syntax allowlist is path-specific, not a global word exemption.
    final displaced = _SourceFile(
      'lib/pages/example.dart',
      "final tag = 'label';\nfinal folder = 'books';\n",
    );
    final tagRule = _contentRules.singleWhere(
      (rule) => rule.id == 'redline-tags-organization',
    );
    expect(
      _scanContent(
        [tagRule],
        [displaced],
      ).map((finding) => finding.token).toSet(),
      {'tag', 'folder'},
    );

    final planted = _SourceFile('lib/example.dart', r"""
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
final client = HttpClient();
final socket = Socket.connect('127.0.0.1', 80);
final image = NetworkImage('placeholder');
const action = '登录';
const paid = '会员';
const voice = '朗读';
final aiEnabled = true;
final tags = <String>[];
final notes = <String>[];
final count = readingStatistics;
""");
    final redline = _scanContent(_contentRules, [planted]);
    final network = _scanContent(_networkApiRules, [planted]);
    final imports = _scanImports([planted], _packageRules);
    expect(
      redline.map((f) => f.rule).toSet(),
      containsAll(<String>{
        'redline-auth-account',
        'redline-ai-identifiers',
        'redline-tts-translation',
        'redline-notes-annotations',
        'redline-tags-organization',
        'redline-reading-stats',
        'redline-monetization',
      }),
    );
    expect(
      network.map((f) => f.rule).toSet(),
      containsAll(<String>{'network-dart-io-client', 'network-flutter-assets'}),
    );
    expect(
      imports.map((f) => f.rule).toSet(),
      containsAll(<String>{
        'import-dependency-network',
        'import-dependency-auth-cloud',
      }),
    );
    print(
      '[privacy-boundary][self-check] planted findings located: '
      '${redline.length + network.length + imports.length}; clean sample: 0',
    );
  });
}
