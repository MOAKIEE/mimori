import 'dart:convert';
import 'dart:typed_data';

import 'package:mimori/core/api/api_client.dart';
import 'package:mimori/core/models/common.dart';
import 'package:mimori/core/models/work.dart';
import 'package:mimori/core/storage/app_prefs.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TestAdapter implements HttpClientAdapter {
  TestAdapter(this.respond);

  final ResponseBody Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonResponse(Object data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  late AppPrefs prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await AppPrefs.load();
  });

  test('rate limits and permissions never switch routes', () async {
    for (final code in [401, 403, 429]) {
      final adapter = TestAdapter((_) => jsonResponse({}, statusCode: code));
      final api = ApiClient(adapter: adapter);
      await expectLater(
        api.ping(),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'status', code),
        ),
      );
      expect(adapter.requests, hasLength(1));
      expect(api.health.errors, isEmpty);
    }
  });
  test('cooldown skips failed routes and opens when all fail', () async {
    final adapter = TestAdapter((_) => jsonResponse({}, statusCode: 503));
    final api = ApiClient(adapter: adapter);
    await expectLater(api.ping(), throwsA(isA<ApiException>()));
    expect(api.health.order(0), [3]);
    await expectLater(api.ping(), throwsA(isA<ApiException>()));
    expect(api.health.order(0), [0, 1, 2, 3]);
    final earlier = api.health.begin();
    api.health.success(0, api.health.begin(), 1);
    api.health.fail(0, earlier, 'timeout');
    expect(api.health.errors.containsKey(0), isFalse);
  });
  test('login posts credentials to the public auth endpoint', () async {
    await prefs.saveToken('expired-token');
    final adapter = TestAdapter((request) {
      if (request.method == 'POST' && request.uri.path == '/api/auth/me') {
        return jsonResponse({'token': 'new-token'});
      }
      return jsonResponse({
        'error': 'No authorization token was found',
      }, statusCode: 401);
    });
    final api = ApiClient(adapter: adapter)..attachPrefs(prefs);

    expect(await api.login('test-user', 'test-password'), 'new-token');
    final request = adapter.requests.single;
    expect(request.uri.toString(), 'https://api.asmr.one/api/auth/me');
    expect(request.data, {'name': 'test-user', 'password': 'test-password'});
    expect(request.headers.containsKey('Authorization'), isFalse);
  });

  test('session lookup sends the token returned by login', () async {
    final adapter = TestAdapter((request) {
      if (request.method == 'POST') {
        return jsonResponse({'token': 'new-token'});
      }
      return jsonResponse({
        'user': {'loggedIn': true, 'name': 'test-user'},
        'auth': true,
        'reg': true,
      });
    });
    final api = ApiClient(adapter: adapter)..attachPrefs(prefs);

    await prefs.saveToken('previous-token');
    final candidate = await api.login('test-user', 'test-password');
    final session = await api.fetchSession(sessionToken: candidate);

    expect(prefs.token, 'previous-token');
    expect(session.user.loggedIn, isTrue);
    expect(session.user.name, 'test-user');
    final request = adapter.requests.last;
    expect(request.method, 'GET');
    expect(request.uri.path, '/api/auth/me');
    expect(request.headers['Authorization'], 'Bearer new-token');
  });

  test('login rejects a successful response without a token', () async {
    final adapter = TestAdapter((_) => jsonResponse({'user': {}}));
    final api = ApiClient(adapter: adapter);

    await expectLater(
      api.login('test-user', 'test-password'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          '登录失败：服务端未返回令牌。',
        ),
      ),
    );
  });

  test('invalid credentials show the server error without retrying', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({'error': '用户名或密码错误'}, statusCode: 401),
    );
    final api = ApiClient(adapter: adapter);

    await expectLater(
      api.login('test-user', 'wrong-password'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.statusCode, 'statusCode', 401)
            .having((error) => error.message, 'message', '用户名或密码错误'),
      ),
    );
    expect(adapter.requests, hasLength(1));
  });

  test(
    'login displays field validation errors from the errors array',
    () async {
      final adapter = TestAdapter(
        (_) => jsonResponse({
          'errors': [
            {'msg': '用户名长度至少为 5', 'param': 'name', 'location': 'body'},
            {'msg': '密码长度至少为 5', 'param': 'password', 'location': 'body'},
          ],
        }, statusCode: 422),
      );
      final api = ApiClient(adapter: adapter);

      await expectLater(
        api.login('', ''),
        throwsA(
          isA<ApiException>()
              .having((error) => error.statusCode, 'statusCode', 422)
              .having(
                (error) => error.message,
                'message',
                '用户名长度至少为 5\n密码长度至少为 5',
              ),
        ),
      );
    },
  );

  test('registration skips empty validation messages', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({
        'errors': [
          null,
          {},
          {'msg': ''},
          {'msg': '  '},
          {'msg': ' 用户名已存在 '},
        ],
      }, statusCode: 422),
    );
    final api = ApiClient(adapter: adapter);

    await expectLater(
      api.register('test-user', 'test-password'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          '用户名已存在',
        ),
      ),
    );
  });

  test('protected endpoints retain the login-required message', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({
        'error': 'No authorization token was found',
        'errors': [
          {'msg': 'other validation error'},
        ],
      }, statusCode: 401),
    );
    final api = ApiClient(adapter: adapter);

    await expectLater(
      api.fetchTags(),
      throwsA(
        isA<ApiException>()
            .having((error) => error.isAuthError, 'isAuthError', isTrue)
            .having(
              (error) => error.message,
              'message',
              '需要登录后才能使用该功能，请先在「我的」中登录账号。',
            ),
      ),
    );
  });

  test('fetchWorks routes single tag, circle, and va queries to ID endpoints', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({'works': [], 'pagination': {'totalCount': 0}}),
    );
    final api = ApiClient(adapter: adapter);

    await api.fetchWorks(const WorkQuery());
    expect(adapter.requests.last.uri.path, '/api/works');

    await api.fetchWorks(
      const WorkQuery(tags: [500], order: WorkOrder.dlCount, subtitle: true),
    );
    expect(adapter.requests.last.uri.path, '/api/tags/500/works');
    expect(adapter.requests.last.queryParameters['order'], 'dl_count');
    expect(adapter.requests.last.queryParameters['subtitle'], 1);
    expect(adapter.requests.last.queryParameters.containsKey('tags'), isFalse);

    await api.fetchWorks(const WorkQuery(circles: [51931]));
    expect(adapter.requests.last.uri.path, '/api/circles/51931/works');
    expect(adapter.requests.last.queryParameters.containsKey('circle'), isFalse);

    await api.fetchWorks(const WorkQuery(vas: ['va-uuid-1']));
    expect(adapter.requests.last.uri.path, '/api/vas/va-uuid-1/works');
    expect(adapter.requests.last.queryParameters.containsKey('vas'), isFalse);
  });

  test('fetchWorks encodes multi-tag and combined filters with search tokens', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({'works': [], 'pagination': {'totalCount': 0}}),
    );
    final api = ApiClient(adapter: adapter);

    await api.fetchWorks(const WorkQuery(tags: [496, 500]));
    final multiPath = adapter.requests.last.uri.path;
    expect(multiPath.startsWith('/api/search/'), isTrue);
    // Slash inside tag name must stay percent-encoded in a single path segment.
    expect(multiPath.substring('/api/search/'.length).contains('/'), isFalse);
    expect(
      Uri.decodeComponent(multiPath.substring('/api/search/'.length)),
      r'$tag:双声道立体声/人头麦$ $tag:舔耳$',
    );

    await api.fetchWorks(
      const WorkQuery(
        tags: [500],
        rate: 4.5,
        duration: 1800,
        nsfw: true,
        subtitle: true,
      ),
    );
    expect(
      Uri.decodeComponent(
        adapter.requests.last.uri.path.substring('/api/search/'.length),
      ),
      r'$tag:舔耳$ $rate:4.5$ $duration:1800$ $age:adult$',
    );
    expect(adapter.requests.last.queryParameters['subtitle'], 1);
    expect(adapter.requests.last.queryParameters.containsKey('tags'), isFalse);
    expect(adapter.requests.last.queryParameters.containsKey('rate'), isFalse);
    expect(
      adapter.requests.last.queryParameters.containsKey('duration'),
      isFalse,
    );
    expect(adapter.requests.last.queryParameters.containsKey('nsfw'), isFalse);

    await api.fetchWorks(
      const WorkQuery(
        circles: [51931],
        circleNames: {51931: '青春×フェティシズム'},
        tags: [73],
        nsfw: false,
      ),
    );
    expect(
      Uri.decodeComponent(
        adapter.requests.last.uri.path.substring('/api/search/'.length),
      ),
      r'$tag:动画$ $circle:青春×フェティシズム$ $-age:adult$',
    );

    api.registerTags(const [Tag(id: 99999, name: '服务端新标签')]);
    await api.fetchWorks(const WorkQuery(tags: [99999], nsfw: false));
    expect(
      Uri.decodeComponent(
        adapter.requests.last.uri.path.substring('/api/search/'.length),
      ),
      r'$tag:服务端新标签$ $-age:adult$',
    );
  });

  test('search and randomWork apply tag and age filters via search syntax', () async {
    final adapter = TestAdapter(
      (_) => jsonResponse({
        'works': [
          {'id': 1, 'title': 'Sample'},
        ],
        'pagination': {'totalCount': 1},
      }),
    );
    final api = ApiClient(adapter: adapter);

    await api.search('雨', tags: const [500], rate: 4.0, nsfw: false);
    expect(
      Uri.decodeComponent(
        adapter.requests.last.uri.path.substring('/api/search/'.length),
      ),
      r'雨 $tag:舔耳$ $rate:4$ $-age:adult$',
    );
    expect(adapter.requests.last.queryParameters.containsKey('tags'), isFalse);
    expect(adapter.requests.last.queryParameters.containsKey('nsfw'), isFalse);

    await api.randomWork(nsfw: false, seed: 7);
    expect(
      Uri.decodeComponent(
        adapter.requests.last.uri.path.substring('/api/search/'.length),
      ),
      r'$-age:adult$',
    );
    expect(adapter.requests.last.queryParameters['order'], 'random');
    expect(adapter.requests.last.queryParameters['page'], 7);
  });
}
