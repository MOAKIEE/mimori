import 'dart:convert';

import 'secure_token_store.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用偏好设置（基于 shared_preferences）。
///
/// 所有键都集中在此，避免散落在各处的字符串字面量。
class AppPrefs {
  AppPrefs._(this._sp, this._store);
  final SecureTokenStore _store;

  final SharedPreferences _sp;

  static const _invalid = 'auth.pendingRemoval';
  static Future<AppPrefs> load({
    SecureTokenStore store = const SecureTokenStore(),
  }) async {
    final sp = await SharedPreferences.getInstance();
    final prefs = AppPrefs._(sp, store);
    final legacy = sp.getString(_kToken);
    if (sp.getBool(_invalid) == true) {
      await prefs.saveToken(null);
      return prefs;
    }
    try {
      final secure = await store.read();
      prefs._token = secure ?? legacy;
      if (legacy != null) {
        if (secure == null && legacy.isNotEmpty) {
          await store.write(legacy);
        }
        await sp.remove(_kToken);
      }
    } catch (_) {
      // 首次迁移失败时保留旧凭据，下一次启动重试。
      prefs._token ??= legacy;
      if (legacy == null) {
        await prefs.saveToken(null);
        prefs.needsLogin = true;
      }
    }
    return prefs;
  }

  // --- keys ---
  static const _kToken = 'auth.token';
  static const _kAccountScope = 'auth.accountScope';
  static const _kLocale = 'ui.locale';
  static const _kThemeMode = 'ui.themeMode';
  static const _kAccent = 'ui.accentSeed';
  static const _kUseCoverAccent = 'ui.useCoverAccent';
  static const _kBlurNsfw = 'ui.blurNsfw';
  static const _kShowNsfw = 'content.showNsfw';
  static const _kGridColumns = 'ui.gridColumns';
  static const _kAutoLine = 'net.autoLine';
  static const _kLineIndex = 'net.lineIndex';
  static const _kSearchHistory = 'search.history';
  static const _kPlaybackSpeed = 'player.speed';
  static const _kLowQuality = 'player.lowQuality';
  static const _kAutoPlayNext = 'player.autoPlayNext';
  static const _kStreamCache = 'player.streamCache';
  static const _kSleepMinutes = 'player.sleepMinutes';
  static const _kFirstRun = 'app.firstRun';
  static const _kTagCatalogVersion = 'tag.catalogVersion';
  static const _kAutoCheckUpdate = 'update.autoCheck';
  static const _kIgnoredUpdateVersion = 'update.ignoredVersion';
  static const _kLastUpdateCheckMs = 'update.lastCheckMs';

  // --- 鉴权 ---
  String? _token;
  bool needsLogin = false;
  String? get token => _token?.isEmpty == true ? null : _token;
  Future<void>? _pending;
  Future<void> saveToken(String? value) {
    _token = value;
    final previous = _pending;
    Future<void> persist() async {
      if (previous != null) await previous;
      try {
        await _sp.setBool(_invalid, true);
        await _sp.remove(_kToken);
        if (value == null || value.isEmpty) {
          await _store.delete();
        } else {
          await _store.write(value);
        }
        await _sp.remove(_invalid);
        needsLogin = false;
      } catch (_) {
        needsLogin = true;
      }
    }

    final task = _pending = persist();
    return task.whenComplete(() {
      if (identical(_pending, task)) _pending = null;
    });
  }

  /// 与当前登录凭据绑定的稳定账号范围（不含明文令牌），用于冷启动恢复队列时隔离缓存。
  String? get accountScope {
    final s = _sp.getString(_kAccountScope)?.trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  set accountScope(String? value) {
    final s = value?.trim();
    if (s == null || s.isEmpty) {
      _sp.remove(_kAccountScope);
    } else {
      _sp.setString(_kAccountScope, s);
    }
  }

  // --- 界面语言 ---
  /// `null` 表示跟随系统。
  Locale? get locale {
    final v = _sp.getString(_kLocale);
    if (v == null || v.isEmpty || v == 'system') return null;
    final parts = v.split('-');
    return parts.length == 2 ? Locale(parts[0], parts[1]) : Locale(parts[0]);
  }

  set locale(Locale? value) {
    if (value == null) {
      _sp.setString(_kLocale, 'system');
    } else {
      _sp.setString(
        _kLocale,
        value.countryCode == null
            ? value.languageCode
            : '${value.languageCode}-${value.countryCode}',
      );
    }
  }

  // --- 主题 ---
  ThemeMode get themeMode {
    switch (_sp.getString(_kThemeMode)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  set themeMode(ThemeMode mode) => _sp.setString(_kThemeMode, mode.name);

  int get accentSeed => _sp.getInt(_kAccent) ?? 0xFF7C5CFF;

  set accentSeed(int v) => _sp.setInt(_kAccent, v);

  /// 是否使用当前播放作品封面取色作为强调色。
  bool get useCoverAccent => _sp.getBool(_kUseCoverAccent) ?? false;

  set useCoverAccent(bool v) => _sp.setBool(_kUseCoverAccent, v);

  // --- 内容偏好 ---
  /// 列表 / 详情中对 NSFW 封面打码。
  bool get blurNsfw => _sp.getBool(_kBlurNsfw) ?? true;

  set blurNsfw(bool v) => _sp.setBool(_kBlurNsfw, v);

  /// 首页与浏览默认是否包含 18 禁内容。
  bool get showNsfw => _sp.getBool(_kShowNsfw) ?? true;

  set showNsfw(bool v) => _sp.setBool(_kShowNsfw, v);

  int get gridColumns => _sp.getInt(_kGridColumns) ?? 2;

  set gridColumns(int v) => _sp.setInt(_kGridColumns, v.clamp(1, 4));

  // --- 网络 ---
  bool get autoSelectLine => _sp.getBool(_kAutoLine) ?? true;

  set autoSelectLine(bool v) => _sp.setBool(_kAutoLine, v);

  int get preferredLineIndex => _sp.getInt(_kLineIndex) ?? 0;

  set preferredLineIndex(int v) => _sp.setInt(_kLineIndex, v);

  // --- 搜索历史 ---
  List<String> get searchHistory =>
      _sp.getStringList(_kSearchHistory) ?? const <String>[];

  Future<void> addSearchHistory(String keyword, {int max = 20}) async {
    final k = keyword.trim();
    if (k.isEmpty) return;
    final list = [...searchHistory]..removeWhere((e) => e == k);
    list.insert(0, k);
    await _sp.setStringList(
      _kSearchHistory,
      list.take(max).toList(growable: false),
    );
  }

  Future<void> removeSearchHistory(String keyword) async {
    final list = [...searchHistory]..remove(keyword);
    await _sp.setStringList(_kSearchHistory, list);
  }

  Future<void> clearSearchHistory() => _sp.remove(_kSearchHistory);

  // --- 播放器 ---
  double get playbackSpeed {
    final v = _sp.getDouble(_kPlaybackSpeed) ?? 1.0;
    return v <= 0 ? 1.0 : v;
  }

  set playbackSpeed(double v) => _sp.setDouble(_kPlaybackSpeed, v);

  bool get smartPlaybackEnabled => _sp.getBool('smartPlaybackEnabled') ?? true;
  set smartPlaybackEnabled(bool v) => _sp.setBool('smartPlaybackEnabled', v);
  String get sePreference => _sp.getString('sePreference') ?? 'any';
  set sePreference(String v) => _sp.setString('sePreference', v);
  String get formatPreference =>
      _sp.getString('formatPreference') ?? 'mp3,flac,wav';
  set formatPreference(String v) => _sp.setString('formatPreference', v);
  bool get mediaNotificationPrivacy =>
      _sp.getBool('mediaNotificationPrivacy') ?? false;
  set mediaNotificationPrivacy(bool v) =>
      _sp.setBool('mediaNotificationPrivacy', v);
  bool get secureScreen => _sp.getBool('secureScreen') ?? false;
  set secureScreen(bool v) => _sp.setBool('secureScreen', v);
  bool get bilingualSubtitles => _sp.getBool('bilingualSubtitles') ?? false;
  set bilingualSubtitles(bool v) => _sp.setBool('bilingualSubtitles', v);
  bool get pureBlackDark => _sp.getBool('pureBlackDark') ?? false;
  set pureBlackDark(bool v) => _sp.setBool('pureBlackDark', v);
  bool get preferLowQuality => _sp.getBool(_kLowQuality) ?? false;

  set preferLowQuality(bool v) => _sp.setBool(_kLowQuality, v);

  bool get autoPlayNext => _sp.getBool(_kAutoPlayNext) ?? true;

  set autoPlayNext(bool v) => _sp.setBool(_kAutoPlayNext, v);

  /// 是否启用在线流媒体音频缓存（独立于离线下载）。
  bool get streamCacheEnabled => _sp.getBool(_kStreamCache) ?? false;

  set streamCacheEnabled(bool v) => _sp.setBool(_kStreamCache, v);

  /// 上次使用的定时关闭分钟数，0 表示未启用。
  List<String>? get sleepStart => _sp.getStringList('player.sleepStart');
  set sleepStart(List<String> point) =>
      _sp.setStringList('player.sleepStart', point);
  int get sleepMinutes => _sp.getInt(_kSleepMinutes) ?? 0;

  set sleepMinutes(int v) => _sp.setInt(_kSleepMinutes, v);

  // --- 其它 ---
  bool get isFirstRun => _sp.getBool(_kFirstRun) ?? true;

  set isFirstRun(bool v) => _sp.setBool(_kFirstRun, v);

  int get tagCatalogVersion => _sp.getInt(_kTagCatalogVersion) ?? 0;

  set tagCatalogVersion(int v) => _sp.setInt(_kTagCatalogVersion, v);

  // --- 更新检查 ---
  bool get autoCheckUpdate => _sp.getBool(_kAutoCheckUpdate) ?? true;

  set autoCheckUpdate(bool v) => _sp.setBool(_kAutoCheckUpdate, v);

  String? get ignoredUpdateVersion {
    final v = _sp.getString(_kIgnoredUpdateVersion)?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  set ignoredUpdateVersion(String? value) {
    final v = value?.trim();
    if (v == null || v.isEmpty) {
      _sp.remove(_kIgnoredUpdateVersion);
    } else {
      _sp.setString(_kIgnoredUpdateVersion, v);
    }
  }

  int get lastUpdateCheckMs => _sp.getInt(_kLastUpdateCheckMs) ?? 0;

  set lastUpdateCheckMs(int v) => _sp.setInt(_kLastUpdateCheckMs, v);

  /// 导出全部偏好（用于设置页展示 / 调试）。
  String dump() => jsonEncode({
    'locale': _sp.getString(_kLocale),
    'themeMode': _sp.getString(_kThemeMode),
    'hasToken': token != null,
  });

  Future<void> clearAll() async {
    await _pending;
    final pending = _sp.getBool(_invalid) == true;
    final keepScope = accountScope;
    await _sp.clear();
    if (pending) await _sp.setBool(_invalid, true);
    if (keepScope != null) await _sp.setString(_kAccountScope, keepScope);
  }
}
