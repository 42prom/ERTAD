import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ertad_mobile/core/network/mobile_api_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> store = <String, String>{};

  _InMemorySecureStorage() : super();

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.remove(key);
  }
}

class _RecordedRequest {
  final String method;
  final String path;
  final Map<String, dynamic> headers;
  final dynamic body;

  _RecordedRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
  });
}

class _StubAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = <_RecordedRequest>[];
  final Future<ResponseBody> Function(
    RequestOptions options,
    _RecordedRequest recorded,
  )
  onFetch;

  _StubAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    dynamic decodedBody;
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final raw = utf8.decode(chunks.expand((c) => c).toList());
      if (raw.isNotEmpty) {
        try {
          decodedBody = jsonDecode(raw);
        } catch (_) {
          decodedBody = raw;
        }
      }
    } else if (options.data != null) {
      decodedBody = options.data;
    }

    final recorded = _RecordedRequest(
      method: options.method,
      path: options.path,
      headers: Map<String, dynamic>.from(options.headers),
      body: decodedBody,
    );
    requests.add(recorded);
    return onFetch(options, recorded);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> data) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );

void main() {
  test(
    'coalesces concurrent 401 responses into one refresh exchange and replays requests',
    () async {
      final storage = _InMemorySecureStorage();
      var refreshCalls = 0;
      var unauthorizedCalled = false;

      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'));
      final adapter = _StubAdapter((options, req) async {
        if (options.path.endsWith('/mobile/m4/google/login')) {
          return _jsonResponse(200, <String, dynamic>{
            'sessionToken': 'access-old-token-12345678901234567890123456',
            'csrfToken': 'csrf-old',
            'refreshToken': 'refresh-1-token-123456789012345678901234567',
            'isNew': false,
            'emailHint': 'u***@example.ge',
            'memberId': '11111111-1111-4111-8111-111111111111',
          });
        }
        if (options.path.endsWith('/mobile/auth/refresh')) {
          refreshCalls += 1;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          return _jsonResponse(200, <String, dynamic>{
            'sessionToken': 'access-new-token-12345678901234567890123456',
            'csrfToken': 'csrf-new',
            'refreshToken': 'refresh-2-token-123456789012345678901234567',
          });
        }
        if (options.path.endsWith('/mobile/workspace/bootstrap')) {
          final auth = req.headers['Authorization']?.toString() ?? '';
          if (auth.contains('access-new-token')) {
            return _jsonResponse(200, <String, dynamic>{
              'units': <Map<String, dynamic>>[],
              'groups': <Map<String, dynamic>>[],
            });
          }
          return _jsonResponse(401, <String, dynamic>{
            'error': <String, dynamic>{
              'code': 'AUTHENTICATION_REQUIRED',
              'message': 'Expired',
            },
          });
        }
        return _jsonResponse(404, <String, dynamic>{});
      });
      dio.httpClientAdapter = adapter;

      final client = MobileApiClient(
        dio: dio,
        secureStorage: storage,
        onUnauthorized: () => unauthorizedCalled = true,
      );

      await client.loginWithGoogle('dev-google-sub:phase2-test');
      expect(storage.store['ertad_mobile_refresh_token'], isNotNull);

      final results = await Future.wait(<Future<Map<String, dynamic>>>[
        client.fetchWorkspaceBootstrap(),
        client.fetchWorkspaceBootstrap(),
      ]);

      expect(results.length, 2);
      expect(refreshCalls, 1);
      expect(unauthorizedCalled, isFalse);
      expect(
        storage.store['ertad_mobile_session_token'],
        'access-new-token-12345678901234567890123456',
      );
      expect(
        storage.store['ertad_mobile_refresh_token'],
        'refresh-2-token-123456789012345678901234567',
      );
    },
  );

  test(
    'clears session and invokes onUnauthorized when refresh token exchange fails',
    () async {
      final storage = _InMemorySecureStorage()
        ..store['ertad_mobile_session_token'] = 'expired-access'
        ..store['ertad_mobile_csrf_token'] = 'expired-csrf'
        ..store['ertad_mobile_refresh_token'] = 'revoked-refresh';

      var unauthorizedCount = 0;
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'));
      dio.httpClientAdapter = _StubAdapter((options, _) async {
        if (options.path.endsWith('/mobile/auth/refresh')) {
          return _jsonResponse(401, <String, dynamic>{
            'error': <String, dynamic>{
              'code': 'INVALID_REFRESH_TOKEN',
              'message': 'Expired',
            },
          });
        }
        return _jsonResponse(401, <String, dynamic>{
          'error': <String, dynamic>{
            'code': 'AUTHENTICATION_REQUIRED',
            'message': 'Expired',
          },
        });
      });

      final client = MobileApiClient(
        dio: dio,
        secureStorage: storage,
        onUnauthorized: () => unauthorizedCount += 1,
      );

      await expectLater(
        client.fetchWorkspaceBootstrap(),
        throwsA(isA<MobileApiException>()),
      );

      expect(unauthorizedCount, 1);
      expect(storage.store, isEmpty);
    },
  );

  test(
    'biometric complete and reauth omit hardcoded scores and forged templates',
    () async {
      final storage = _InMemorySecureStorage()
        ..store['ertad_mobile_session_token'] = 'valid-token'
        ..store['ertad_mobile_csrf_token'] = 'valid-csrf';

      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:13000/api/v1'));
      final adapter = _StubAdapter((options, _) async {
        return _jsonResponse(200, <String, dynamic>{'ok': true});
      });
      dio.httpClientAdapter = adapter;

      final client = MobileApiClient(dio: dio, secureStorage: storage);

      await client.completeBiometricVerification(
        deviceId: 'device-12345678',
        sodCscaVerified: true,
        citizenshipCountry: 'GE',
        personSubjectKey: 'subj-123456',
        docPortraitBase64: 'cG9ydHJhaXQ=',
        selfieBase64: 'c2VsZmll',
      );
      await client.reauthBiometric(
        deviceId: 'device-12345678',
        platform: 'android',
        selfieBase64: 'c2VsZmll',
      );

      final completeReq = adapter.requests[0].body as Map<String, dynamic>;
      expect(completeReq.containsKey('livenessScore'), isFalse);
      expect(completeReq.containsKey('faceMatchScore'), isFalse);
      expect(completeReq.containsKey('biometricTemplate'), isFalse);

      final reauthReq = adapter.requests[1].body as Map<String, dynamic>;
      expect(reauthReq.containsKey('livenessScore'), isFalse);
      expect(reauthReq.containsKey('faceMatchScore'), isFalse);
    },
  );
}
