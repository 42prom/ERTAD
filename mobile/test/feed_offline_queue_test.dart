import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:ertad_mobile/core/state/offline_action_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FeedStubAdapter implements HttpClientAdapter {
  final List<String> paths = <String>[];
  final List<Map<String, dynamic>> bodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    if (options.data is Map) {
      bodies.add(Map<String, dynamic>.from(options.data as Map));
    }

    if (options.path.endsWith('/react')) {
      return ResponseBody.fromString(
        jsonEncode({'error': {'code': 'FORBIDDEN', 'message': 'Blocked'}}),
        403,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/bookmark')) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Offline',
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'id': 'ok-1', 'acksCount': 1}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('OfflineActionQueue replays Civic Feed mutations, drops 403, retains offline errors', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final queue = OfflineActionQueue(namespace: 'feed_org-1');

    await queue.enqueue(
      const OfflineQueuedAction(
        idempotencyKey: 'k-post',
        kind: 'feed_post',
        organizationId: 'org-1',
        payload: {
          'unitId': 'unit-1',
          'body': 'Offline civic post',
          'audienceScope': 'unit_only',
          'postKind': 'member',
          'tags': ['civic'],
        },
        createdAtIso: '2026-12-15T08:00:00Z',
      ),
    );
    await queue.enqueue(
      const OfflineQueuedAction(
        idempotencyKey: 'k-post',
        kind: 'feed_post',
        organizationId: 'org-1',
        payload: {'unitId': 'unit-1', 'body': 'Duplicate'},
        createdAtIso: '2026-12-15T08:00:01Z',
      ),
    );
    await queue.enqueue(
      const OfflineQueuedAction(
        idempotencyKey: 'k-ack',
        kind: 'feed_ack',
        organizationId: 'org-1',
        payload: {'postId': 'post-1'},
        createdAtIso: '2026-12-15T08:01:00Z',
      ),
    );
    await queue.enqueue(
      const OfflineQueuedAction(
        idempotencyKey: 'k-react',
        kind: 'feed_react',
        organizationId: 'org-1',
        payload: {'postId': 'post-2', 'emoji': 'heart'},
        createdAtIso: '2026-12-15T08:02:00Z',
      ),
    );
    await queue.enqueue(
      const OfflineQueuedAction(
        idempotencyKey: 'k-bookmark',
        kind: 'feed_bookmark',
        organizationId: 'org-1',
        payload: {'postId': 'post-3'},
        createdAtIso: '2026-12-15T08:03:00Z',
      ),
    );

    expect(await queue.count(), 4);

    final adapter = _FeedStubAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'))
      ..httpClientAdapter = adapter;
    final api = MobileApiClient(dio: dio, allowDevStepUp: false);

    final res = await queue.flushDetailed(api);
    expect(res.flushed, 2); // feed_post + feed_ack succeeded
    expect(res.dropped, 1); // feed_react 403 dropped
    expect(res.remaining, 1); // feed_bookmark transient offline retained

    expect(adapter.paths, contains('/mobile/feed/posts'));
    expect(adapter.paths, contains('/mobile/feed/posts/post-1/ack'));
    expect(adapter.bodies.first['key'], 'k-post');

    final left = await queue.list();
    expect(left.single.idempotencyKey, 'k-bookmark');
  });
}
