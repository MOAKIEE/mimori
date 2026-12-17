import 'route_health.dart';

import 'package:mimori/core/logging/diagnostic_logger.dart';

import 'dart:async';

import '../utils/subtitle_decoder.dart';

import 'package:dio/dio.dart';

import '../data/tag_catalog.dart';
import '../models/common.dart';
import '../models/playlist.dart';
import '../models/review.dart';
import '../models/track.dart';
import '../models/user.dart';
import '../models/work.dart';
import '../storage/app_prefs.dart';
import 'resumable_download.dart';

/// 按页回退扫描本人收听状态的结果（可保留游标继续向后扫描）。
class ReviewStatusScanResult {
  const ReviewStatusScanResult({
    required this.completed,
    this.status,
    this.nextPage,
  });

  /// `true` 表示已定位到本人记录或已读完全部评论页（确认未标记）。
  final bool completed;
  final ListeningStatus? status;

  /// 未读完且尚有下一页时记录下一次续扫的起始页码。
  final int? nextPage;
}

/// 统一的 API 异常，携带可展示的文案。
class ApiException implements Exception {
  ApiException(
    this.message, {
    this.statusCode,
    this.rawError,
    this.isTimeout = false,
  });

  final String message;
  final int? statusCode;
  final String? rawError;
  final bool isTimeout;

  bool get isAuthError =>
      statusCode == 401 ||
      (rawError ?? '').toLowerCase().contains('authorization token');

  @override
  String toString() => message;
}

/// asmr.one 后端客户端。
///
/// 站点前端会在多个镜像线路间切换（`api.asmr.one` / `api.asmr-100.com` …），
/// 这里同样实现了自动故障转移：某个线路连接失败时按顺序尝试下一个。
class ApiClient {
  ApiClient({HttpClientAdapter? adapter}) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  static final ApiClient instance = ApiClient();

  /// 可用线路。官网同款顺序。
  static const List<String> baseUrls = [
    'https://api.asmr.one',
    'https://api.asmr-100.com',
    'https://api.asmr-200.com',
    'https://api.asmr-300.com',
  ];

  /// 网站主域，用于生成 Referer 与分享链接。
  static const String siteUrl = 'https://asmr.one';

  late final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 15),
      headers: const {
        'User-Agent': 'Mimori/1.0 (Flutter; Android)',
        'Accept': 'application/json',
      },
      // 交由业务层统一判断状态码，避免非 2xx 直接抛裸异常。
      validateStatus: (code) => code != null && code >= 200 && code < 400,
    ),
  );

  final health = RouteHealthTracker(baseUrls.length);
  int _lastSuccess = 0;
  final Map<int, String> _tagNames = {};
  final Map<int, String> _circleNames = {};
  final Map<String, String> _vaNames = {};

  /// 注册服务端或详情页提供的标签目录，供组合搜索解析 `$tag:...$` 名称。
  void registerTags(Iterable<Tag> tags) {
    for (final tag in tags) {
      final name = tag.searchName;
      if (tag.id > 0 && name.isNotEmpty) {
        _tagNames[tag.id] = name;
      }
    }
  }

  void _recordWorkMetadata(Work work) {
    if (work.tags.isNotEmpty) registerTags(work.tags);
    final circleName = work.circleName.trim();
    if (work.circleId > 0 && circleName.isNotEmpty) {
      _circleNames[work.circleId] = circleName;
    }
    for (final va in work.vas) {
      final name = va.name.trim();
      if (va.id.isNotEmpty && name.isNotEmpty) {
        _vaNames[va.id] = name;
      }
    }
  }

  String? _lookupName<K>(
    K id,
    Map<K, String> overrides,
    Map<K, String> cache,
  ) {
    final override = overrides[id]?.trim();
    if (override != null && override.isNotEmpty) return override;
    final cached = cache[id]?.trim();
    if (cached != null && cached.isNotEmpty) return cached;
    return null;
  }

  String? _resolveTagName(int id, Map<int, String> overrides) {
    final name = _lookupName(id, overrides, _tagNames);
    if (name != null) return name;
    final bundled = BundledTags.byId(id)?.searchName;
    return (bundled != null && bundled.isNotEmpty) ? bundled : null;
  }

  static String? _entityPath(WorkQuery query, {required bool requireSingle}) {
    final total =
        query.tags.length + query.circles.length + query.vas.length;
    if (requireSingle && total != 1) return null;
    if (query.tags.isNotEmpty) return '/api/tags/${query.tags.first}/works';
    if (query.circles.isNotEmpty) {
      return '/api/circles/${query.circles.first}/works';
    }
    if (query.vas.isNotEmpty) {
      return '/api/vas/${Uri.encodeComponent(query.vas.first)}/works';
    }
    return null;
  }

  static String _formatRate(double rate) {
    final rounded = rate.roundToDouble();
    if ((rate - rounded).abs() < 1e-6) return rounded.toInt().toString();
    return rate.toString();
  }

  ({String path, Map<String, dynamic> query}) _buildWorksEndpoint(
    WorkQuery query,
  ) {
    final base = query.toBaseQueryParameters();
    final keyword = query.keyword?.trim() ?? '';
    final hasRate = query.rate != null && query.rate! > 0;
    final hasDuration = query.duration != null && query.duration! > 0;
    final hasNsfw = query.nsfw != null;
    final hasExtra = keyword.isNotEmpty || hasRate || hasDuration || hasNsfw;

    if (!hasExtra) {
      if (query.tags.isEmpty && query.circles.isEmpty && query.vas.isEmpty) {
        return (path: '/api/works', query: base);
      }
      final singlePath = _entityPath(query, requireSingle: true);
      if (singlePath != null) return (path: singlePath, query: base);
    }

    final tokens = <String>[];
    if (keyword.isNotEmpty) tokens.add(keyword);

    var unresolved = false;
    for (final id in query.tags) {
      final name = _resolveTagName(id, query.tagNames);
      if (name != null) {
        tokens.add('\$tag:$name\$');
      } else {
        unresolved = true;
      }
    }
    for (final id in query.circles) {
      final name = _lookupName(id, query.circleNames, _circleNames);
      if (name != null) {
        tokens.add('\$circle:$name\$');
      } else {
        unresolved = true;
      }
    }
    for (final id in query.vas) {
      final name = _lookupName(id, query.vaNames, _vaNames);
      if (name != null) {
        tokens.add('\$va:$name\$');
      } else {
        unresolved = true;
      }
    }

    // 仅在无分级限制且单个实体缺少名称映射时退回 ID 端点，避免丢失主筛选或泄露 18 禁内容。
    if (unresolved && !hasNsfw && keyword.isEmpty) {
      final singlePath = _entityPath(query, requireSingle: true);
      if (singlePath != null) return (path: singlePath, query: base);
    }

    if (hasRate) tokens.add('\$rate:${_formatRate(query.rate!)}\$');
    if (hasDuration) tokens.add('\$duration:${query.duration}\$');
    if (query.nsfw == true) {
      tokens.add('\$age:adult\$');
    } else if (query.nsfw == false) {
      tokens.add('\$-age:adult\$');
    }

    if (tokens.isEmpty) {
      return (
        path: _entityPath(query, requireSingle: false) ?? '/api/works',
        query: base,
      );
    }

    return (
      path: '/api/search/${Uri.encodeComponent(tokens.join(' '))}',
      query: base,
    );
  }
  Future<void> probeRoutes() async {
    final probe = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    try {
      await Future.wait(
        List.generate(baseUrls.length, (i) async {
          final watch = Stopwatch()..start();
          final ticket = health.begin();
          try {
            await probe
                .get('${baseUrls[i]}/api/health')
                .timeout(const Duration(seconds: 5));
            health.success(i, ticket, watch.elapsedMilliseconds);
          } on DioException catch (e) {
            if (_isRetryable(e)) health.fail(i, ticket, e.type.name);
          } on TimeoutException {
            health.fail(i, ticket, 'timeout');
          }
        }),
      );
    } finally {
      probe.close(force: true);
    }
  }

  int _baseIndex = 0;

  /// 用户在设置里指定的线路；`null` 表示自动选择。
  int? preferredIndex;

  AppPrefs? _prefs;

  /// 由 [AuthState] 在启动时注入，用于读取登录态 token。
  void attachPrefs(AppPrefs prefs) {
    _prefs = prefs;
    if (prefs.autoSelectLine) {
      preferredIndex = null;
    } else {
      preferredIndex = prefs.preferredLineIndex;
    }
  }

  String? get token => _prefs?.token;

  bool get hasToken => (token ?? '').isNotEmpty;

  /// 当前生效的线路地址。
  String get baseUrl =>
      baseUrls[(preferredIndex ?? _baseIndex) % baseUrls.length];

  String get baseUrlHost => Uri.parse(baseUrl).host;

  // ---------------------------------------------------------------------------
  // 底层请求：自动换线路重试
  // ---------------------------------------------------------------------------

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    bool auth = false,
    int maxAttempts = 3,
    String? sessionToken,
  }) async {
    Object? lastError;
    final fixed = preferredIndex;
    final routes = fixed == null
        ? health.order(_baseIndex).take(maxAttempts).toList()
        : [fixed % baseUrls.length];
    final request = health.begin();
    for (var attempt = 0; attempt < routes.length; attempt++) {
      final ticket = health.begin();
      final watch = Stopwatch()..start();
      final index = routes[attempt];
      final url = '${baseUrls[index]}$path';
      final t = sessionToken ?? token;
      try {
        final res = await _dio.request<dynamic>(
          url,
          data: body,
          queryParameters: query,
          options: Options(
            method: method,
            headers: {
              if (auth && t != null && t.isNotEmpty)
                'Authorization': 'Bearer $t',
              'Referer': '$siteUrl/',
            },
            responseType: ResponseType.json,
          ),
        );
        final data = _unwrap(res);
        if (health.success(index, ticket, watch.elapsedMilliseconds) &&
            request > _lastSuccess &&
            fixed == null &&
            preferredIndex == null) {
          _lastSuccess = request;
          _baseIndex = index;
        }
        return data;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) throw _mapDioError(e);
        if (_isRetryable(e)) health.fail(index, ticket, e.type.name);
        DiagnosticLogger.instance.log(
          DiagnosticEvent.networkFailure,
          elapsedMs: watch.elapsedMilliseconds,
          route: index,
          status: e.response?.statusCode,
          error: true,
        );
        lastError = e;
        if ((method == 'GET' || method == 'HEAD') &&
            _isRetryable(e) &&
            attempt < routes.length - 1) {
          DiagnosticLogger.instance.log(DiagnosticEvent.networkSwitch);
          continue; // 换下一条线路
        }
        throw _mapDioError(e);
      }
    }
    throw ApiException('网络请求失败，请检查网络连接后再试。', rawError: lastError?.toString());
  }

  bool _isRetryable(DioException e) {
    if (e.response?.statusCode case final code?) {
      return code >= 500 && code < 600;
    }
    switch (e.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.unknown:
        return true;
      default:
        return false;
    }
  }

  dynamic _unwrap(Response<dynamic> res) {
    final code = res.statusCode ?? 0;
    final data = res.data;
    if (code >= 200 && code < 300) return data;

    final rawError = _responseError(data);
    throw ApiException(
      _humanize(rawError) ?? '请求失败（HTTP $code）',
      statusCode: code,
      rawError: rawError,
    );
  }

  ApiException _mapDioError(DioException e) {
    final rawError = _responseError(e.response?.data);
    final code = e.response?.statusCode;
    if (code == 429) {
      final retry = e.response?.headers.value('retry-after');
      return ApiException(
        retry == null ? '请求过于频繁，请稍后再试。' : '请求过于频繁，请稍后再试（Retry-After: $retry）。',
        statusCode: 429,
      );
    }
    final timeout =
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout;
    final msg =
        _humanize(rawError) ??
        switch (e.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout => '连接超时，请稍后重试。',
          DioExceptionType.connectionError => '无法连接到服务器，请检查网络或切换线路。',
          DioExceptionType.cancel => '请求已取消。',
          _ => '网络异常：${e.message ?? '未知错误'}',
        };
    return ApiException(
      msg,
      statusCode: code,
      rawError: rawError,
      isTimeout: timeout,
    );
  }

  String? _responseError(dynamic data) {
    final map = asMap(data);
    final error = asStringOrNull(map['error']);
    if (error != null) return error;

    final messages = asMapList(map['errors'])
        .map((entry) => asStringOrNull(entry['msg'])?.trim())
        .whereType<String>()
        .where((message) => message.isNotEmpty);
    return messages.isEmpty ? null : messages.join('\n');
  }

  String? _humanize(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final lower = raw.toLowerCase();
    if (lower.contains('authorization token') || lower.contains('jwt')) {
      return '需要登录后才能使用该功能，请先在「我的」中登录账号。';
    }
    if (lower.contains('unauthorized')) return '登录状态已过期，请重新登录。';
    if (lower.contains('not found')) return '内容不存在或已被删除。';
    if (lower.contains('too many')) return '请求过于频繁，请稍后再试。';
    return raw;
  }

  Future<dynamic> _get(
    String path, {
    Map<String, dynamic>? query,
    bool auth = false,
  }) => _request('GET', path, query: query, auth: auth);

  Future<dynamic> _post(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
  }) => _request('POST', path, body: body, query: query, auth: auth);

  Future<dynamic> _put(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool auth = true,
  }) => _request('PUT', path, body: body, query: query, auth: auth);

  // ---------------------------------------------------------------------------
  // 作品
  // ---------------------------------------------------------------------------

  /// 作品列表 / 条件筛选。
  Future<WorksPage> fetchWorks(WorkQuery query) async {
    final endpoint = _buildWorksEndpoint(query);
    final data = await _get(endpoint.path, query: endpoint.query);
    final page = WorksPage.fromJson(
      asMap(data),
      requestedPageSize: query.pageSize,
    );
    for (final work in page.works) {
      _recordWorkMetadata(work);
    }
    return page;
  }

  /// 随机的「随便听听」，走 random 排序 + 首页偏移。
  Future<Work?> randomWork({bool? nsfw, int? seed}) async {
    final page = seed ?? DateTime.now().millisecondsSinceEpoch % 200 + 1;
    final res = await fetchWorks(
      WorkQuery(
        page: page,
        pageSize: 1,
        order: WorkOrder.random,
        sort: SortDirection.desc,
        nsfw: nsfw,
      ),
    );
    return res.works.isEmpty ? null : res.works.first;
  }

  Future<Work> fetchWork(int id) async {
    final data = await _get('/api/work/$id', auth: true);
    final map = asMap(data);
    if (map.isEmpty) throw ApiException('作品详情为空，可能已被删除。');
    final work = Work.fromJson(map);
    _recordWorkMetadata(work);
    return work;
  }

  /// 同名详情接口的备用路径，部分线路只挂了其中一个。
  Future<Work> fetchWorkInfo(int id) async {
    final data = await _get('/api/workInfo/$id', auth: true);
    final map = asMap(data);
    if (map.isEmpty) throw ApiException('作品详情为空，可能已被删除。');
    final work = Work.fromJson(map);
    _recordWorkMetadata(work);
    return work;
  }

  Future<List<TrackNode>> fetchTracks(int workId) async {
    final data = await _get('/api/tracks/$workId');
    if (data is List) {
      return asMapList(data).map(TrackNode.fromJson).toList();
    }
    // 少数线路把曲目包在 `{tracks: [...]}` 里。
    return asMapList(asMap(data)['tracks']).map(TrackNode.fromJson).toList();
  }

  /// 相似作品推荐（保留服务端顺序，页大小以响应为准）。
  Future<WorksPage> fetchSimilarWorks(
    int workId, {
    int page = 1,
    bool subtitle = false,
  }) async {
    final data = await _post(
      '/api/recommender/item-neighbors',
      body: {
        'keyword': '',
        'itemId': '$workId',
        'page': page,
        'subtitle': subtitle ? 1 : 0,
        'localSubtitledWorks': const <Object>[],
        'withPlaylistStatus': const <Object>[],
      },
      auth: true,
    );
    return WorksPage.fromJson(asMap(data));
  }

  /// 关键词搜索。
  Future<WorksPage> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
    WorkOrder order = WorkOrder.createDate,
    SortDirection sort = SortDirection.desc,
    List<int> tags = const [],
    double? rate,
    int? duration,
    bool? subtitle,
    bool? nsfw,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty &&
        tags.isEmpty &&
        (rate == null || rate <= 0) &&
        (duration == null || duration <= 0)) {
      return WorksPage.empty;
    }
    return fetchWorks(
      WorkQuery(
        keyword: trimmed.isEmpty ? null : trimmed,
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        tags: tags,
        rate: rate,
        duration: duration,
        subtitle: subtitle,
        nsfw: nsfw,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 账号
  // ---------------------------------------------------------------------------

  Future<SessionInfo> fetchSession({String? sessionToken}) async {
    final data = await _request(
      'GET',
      '/api/auth/me',
      auth: true,
      sessionToken: sessionToken,
    );
    return SessionInfo.fromJson(asMap(data));
  }

  /// POST 登录并返回 JWT；GET 同一路径用于读取会话。
  Future<String> login(String name, String password) async {
    final data = await _post(
      '/api/auth/me',
      body: {'name': name, 'password': password},
      auth: false,
    );
    final map = asMap(data);
    final t =
        asStringOrNull(map['token']) ??
        asStringOrNull(asMap(map['user'])['token']);
    if (t == null || t.isEmpty) throw ApiException('登录失败：服务端未返回令牌。');
    return t;
  }

  Future<void> register(
    String name,
    String password, {
    String? recommenderUuid,
  }) async {
    await _post(
      '/api/auth/reg',
      body: {
        'name': name,
        'password': password,
        'recommenderUuid': ?recommenderUuid,
      },
      auth: false,
    );
  }

  // ---------------------------------------------------------------------------
  // 标签 / 评论 / 投票
  // ---------------------------------------------------------------------------

  /// 全量标签目录（需要登录）。
  Future<List<Tag>> fetchTags({int page = 1, int pageSize = 500}) async {
    final data = await _get(
      '/api/tags',
      query: {'page': page, 'pageSize': pageSize},
      auth: true,
    );
    final List<Tag> tags;
    if (data is List) {
      tags = asMapList(data).map(Tag.fromJson).toList();
    } else {
      final map = asMap(data);
      final raw = map['tags'] ?? map['data'] ?? const [];
      tags = asMapList(raw).map(Tag.fromJson).toList();
    }
    registerTags(tags);
    return tags;
  }

  Future<ReviewPage> fetchReviews(
    int workId, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final data = await _get(
      '/api/review',
      query: {'workId': workId, 'page': page, 'pageSize': pageSize},
      auth: true,
    );
    return ReviewPage.fromJson(asMap(data));
  }

  /// 提交 / 更新本人评分与评论。
  Future<void> submitReview({
    required int workId,
    required double rating,
    String? reviewText,
    String? progress,
  }) async {
    await _post(
      '/api/review',
      body: {
        'work_id': workId,
        'rating': rating,
        'review_text': reviewText ?? '',
        'progress': progress ?? '',
      },
    );
  }

  /// 单独更新作品收听状态（只传 `work_id` 与 `progress`，保留原有评分与评论正文）。
  Future<void> updateWorkProgress({
    required int workId,
    required ListeningStatus status,
  }) async {
    await _put(
      '/api/review',
      body: {'work_id': workId, 'progress': status.value},
      auth: true,
    );
  }

  /// 在详情响应缺少 `progress` 字段时，按批次分页查找本人评论并保留续扫游标。
  /// 不会把“当前批次未命中”误判为未标记，也不在固定页数处直接失败阻断。
  Future<ReviewStatusScanResult> scanMyListeningStatusFromReviews(
    int workId, {
    String? userId,
    String? userName,
    int startPage = 1,
    int pageSize = 20,
    int maxPages = 10,
  }) async {
    final uid = userId?.trim() ?? '';
    final uname = userName?.trim().toLowerCase() ?? '';
    if (uid.isEmpty && uname.isEmpty) {
      throw ApiException('无法确认当前账号身份，请刷新后重试。');
    }
    var page = startPage < 1 ? 1 : startPage;
    final batchLimit = maxPages < 1 ? 1 : maxPages;
    final endPage = page + batchLimit - 1;
    while (page <= endPage) {
      final result = await fetchReviews(workId, page: page, pageSize: pageSize);
      for (final review in result.reviews) {
        final matchId = uid.isNotEmpty && review.userId?.trim() == uid;
        final matchName =
            uname.isNotEmpty &&
            (review.userName?.trim().toLowerCase() ?? '') == uname;
        if (matchId || matchName) {
          return ReviewStatusScanResult(
            completed: true,
            status: review.listeningStatus,
          );
        }
      }
      if (result.reviews.isEmpty || !result.hasMore) {
        return const ReviewStatusScanResult(completed: true, status: null);
      }
      page++;
    }
    return ReviewStatusScanResult(completed: false, nextPage: page);
  }

  /// 全量（或按指定批次上限）查找本人评论以定位收听状态。
  /// 当 [maxPages] 为 `null` 时会自动跨过第 10 页持续向后读取直至定位或读完全部页。
  Future<ListeningStatus?> fetchMyListeningStatusFromReviews(
    int workId, {
    String? userId,
    String? userName,
    int pageSize = 20,
    int? maxPages,
  }) async {
    var nextPage = 1;
    var remaining = maxPages;
    while (true) {
      final batch = remaining == null ? 10 : (remaining < 10 ? remaining : 10);
      final scan = await scanMyListeningStatusFromReviews(
        workId,
        userId: userId,
        userName: userName,
        startPage: nextPage,
        pageSize: pageSize,
        maxPages: batch,
      );
      if (scan.completed) return scan.status;
      if (remaining != null) {
        remaining -= batch;
        if (remaining <= 0) {
          throw ApiException('未能定位当前账号的收听状态，请重试。');
        }
      }
      nextPage = scan.nextPage ?? (nextPage + batch);
    }
  }

  /// 给作品的标签投票（`vote` 为 1 赞 / -1 踩 / 0 取消）。
  Future<void> voteWorkTag(int workId, int tagId, int vote) async {
    await _post(
      '/api/vote/vote-work-tag',
      body: {'work_id': workId, 'tag_id': tagId, 'vote': vote},
    );
  }

  // ---------------------------------------------------------------------------
  // 播放列表
  // ---------------------------------------------------------------------------

  Future<List<Playlist>> fetchMyPlaylists({
    int page = 1,
    int pageSize = 100,
  }) async {
    // 该接口在官网前端是登录后加载的，路径在不同版本间出现过变化，
    // 因此按候选顺序尝试，全部失败时返回空列表由界面提示。
    final candidates = [
      '/api/playlist/my-playlists',
      '/api/me/playlists',
      '/api/playlists',
    ];
    ApiException? last;
    for (final path in candidates) {
      try {
        final data = await _get(
          path,
          query: {'page': page, 'pageSize': pageSize},
          auth: true,
        );
        final raw = data is List
            ? data
            : (asMap(data)['playlists'] ?? asMap(data)['data'] ?? const []);
        return asMapList(raw).map(Playlist.fromJson).toList();
      } on ApiException catch (e) {
        last = e;
        // 401 说明确实是有效路径但没登录，无需继续尝试其它候选。
        if (e.isAuthError) rethrow;
        continue;
      }
    }
    if (last != null && last.statusCode == 404) return const [];
    throw last ?? ApiException('无法获取播放列表。');
  }

  Future<PlaylistDetail> fetchPlaylistDetail(int id) async {
    final data = await _get(
      '/api/playlist/get-playlist-metadata',
      query: {'id': id},
      auth: true,
    );
    return PlaylistDetail.fromJson(asMap(data));
  }

  Future<Playlist?> fetchDefaultPlaylist() async {
    try {
      final data = await _get(
        '/api/playlist/get-default-mark-target-playlist',
        auth: true,
      );
      final map = asMap(data);
      if (map.isEmpty) return null;
      final raw = map['playlist'] ?? map;
      final playlist = Playlist.fromJson(asMap(raw));
      return playlist.id == 0 ? null : playlist;
    } on ApiException {
      return null;
    }
  }

  Future<Playlist> createPlaylist({
    required String name,
    String? description,
    String privacy = 'private',
  }) async {
    final data = await _post(
      '/api/playlist/create-playlist',
      body: {
        'name': name,
        'description': description ?? '',
        'privacy': privacy,
      },
    );
    final map = asMap(data);
    final raw = map['playlist'] ?? map;
    return Playlist.fromJson(asMap(raw));
  }

  /// 向播放列表加入作品，`works` 传作品的 DLsite 编号（如 `RJ01653004`）。
  Future<void> addWorksToPlaylist(int playlistId, List<String> works) async {
    await _post(
      '/api/playlist/add-works-to-playlist',
      body: {'id': playlistId, 'works': works},
    );
  }

  Future<void> removeWorksFromPlaylist(
    int playlistId,
    List<String> works,
  ) async {
    await _post(
      '/api/playlist/remove-works-from-playlist',
      body: {'id': playlistId, 'works': works},
    );
  }

  /// 查询作品是否已在某些播放列表里（用于「已收藏」状态）。
  Future<PlaylistMembership> fetchPlaylistMembership(int workId) async {
    try {
      final data = await _get(
        '/api/playlist/get-work-exist-status-in-my-playlists',
        query: {'workId': workId},
        auth: true,
      );
      return PlaylistMembership.fromJson(asMap(data));
    } on ApiException {
      return PlaylistMembership.none;
    }
  }

  Future<Paged<dynamic>> ping() async {
    await _get('/api/health');
    return Paged.empty();
  }

  // ---------------------------------------------------------------------------
  // 资源地址
  // ---------------------------------------------------------------------------

  /// 封面图。`type` 仅支持 `main` / `sam` / `240x240`。
  String coverUrl(int workId, {String type = 'main'}) =>
      '${baseUrls[_baseIndex]}/api/cover/$workId.jpg?type=$type';

  /// 带鉴权的流媒体地址（付费作品需要登录）。
  String mediaStreamUrl(String hash, {bool lowQuality = false}) {
    final t = token ?? '';
    final seg = lowQuality ? 'stream-low' : 'stream';
    return '${baseUrls[_baseIndex]}/api/media/$seg/$hash?token=$t';
  }

  /// 带鉴权的下载地址。
  String mediaDownloadUrl(String hash) {
    final t = token ?? '';
    return '${baseUrls[_baseIndex]}/api/media/download/$hash?token=$t';
  }

  /// 解析音频节点的可播放地址：
  /// 优先使用接口直接给出的 CDN 地址，缺失（付费作品）时回退到带 token 的接口地址。
  String? resolveStreamUrl(TrackNode node, {bool preferLowQuality = false}) =>
      resolveStreamTarget(node, preferLowQuality: preferLowQuality)?.url;

  /// 同时返回解析后的地址与实际命中的音质（用于流媒体缓存键隔离）。
  ({String url, bool lowQuality})? resolveStreamTarget(
    TrackNode node, {
    bool preferLowQuality = false,
  }) {
    if (preferLowQuality && (node.streamLowQualityUrl ?? '').isNotEmpty) {
      return (url: node.streamLowQualityUrl!, lowQuality: true);
    }
    if ((node.mediaStreamUrl ?? '').isNotEmpty) {
      return (url: node.mediaStreamUrl!, lowQuality: false);
    }
    if (preferLowQuality && (node.hash ?? '').isNotEmpty) {
      return (
        url: mediaStreamUrl(node.hash!, lowQuality: true),
        lowQuality: true,
      );
    }
    if ((node.hash ?? '').isNotEmpty && hasToken) {
      return (url: mediaStreamUrl(node.hash!), lowQuality: false);
    }
    return null;
  }

  String? resolveDownloadUrl(TrackNode node) {
    if ((node.mediaDownloadUrl ?? '').isNotEmpty) return node.mediaDownloadUrl;
    if ((node.hash ?? '').isNotEmpty && hasToken) {
      return mediaDownloadUrl(node.hash!);
    }
    return null;
  }

  /// 网站上的作品页面地址。
  Future<String> fetchSubtitle(TrackNode node) async =>
      SubtitleDecoder.preferred(await subtitleOptions(node));
  Future<Map<String, String>> subtitleOptions(TrackNode node) async {
    final url = resolveDownloadUrl(node);
    if (url == null) throw ApiException('无法获取字幕地址');
    final response = await _dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Referer': '$siteUrl/'},
      ),
    );
    final bytes = <int>[];
    await for (final chunk in response.data!.stream) {
      bytes.addAll(chunk);
      if (bytes.length > 2 * 1024 * 1024) throw ApiException('字幕超过 2 MB');
    }
    return SubtitleDecoder.candidates(bytes);
  }

  /// 网站上的作品页面地址。
  String webUrl(Work work) => '$siteUrl/works/${work.id}';

  /// 直接下载二进制文件到本地（音频离线缓存使用）。
  ///
  /// 与普通接口不同，这里把响应体写入 [savePath]，并通过 [onProgress]
  /// 回报进度；失败时抛出 [ApiException]。
  Future<void> downloadRaw({
    required String url,
    required String savePath,
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    try {
      await ResumableDownload(_dio).download(
        url: url,
        savePath: savePath,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }
}
