// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/emby_library.dart';
import 'package:marco_movie/core/macos_headless_core.dart';
import 'package:marco_movie/core/netdisk_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_storage_helper.dart';

class _StubNetdiskService extends NetdiskService {
  NetdiskPollResult nextPollResult;
  int resetCalls = 0;
  String? lastResetDrive;

  _StubNetdiskService({required this.nextPollResult});

  @override
  void resetDriveSession(String driveKey) {
    resetCalls++;
    lastResetDrive = driveKey;
    super.resetDriveSession(driveKey);
  }

  @override
  Future<NetdiskQrSession> startQrSession(String driveKey) async {
    return NetdiskQrSession(
      driveKey: driveKey,
      qrContentUrl: 'https://example.invalid/qr/$driveKey',
      qrImageUrl: '',
      token: 'stub_token_123456',
    );
  }

  @override
  Future<NetdiskPollResult> pollQrSession(NetdiskQrSession session) async {
    return nextPollResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('Issue #233: Emby 4.10.1.0 login HTTP 400 compatibility', () {
    test('sends explicit Content-Length and X-Emby-* headers on AuthenticateByName', () async {
      SharedPreferences.setMockInitialValues({});
      var sawContentLength = -1;
      String? sawTransferEncoding;
      String? sawClient;
      String? sawDeviceName;
      String? sawDeviceId;
      String? sawVersion;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final path = req.uri.path;
        final out = req.response;
        if (path == '/emby/Users/AuthenticateByName') {
          sawContentLength = req.headers.contentLength;
          sawTransferEncoding = req.headers.value(HttpHeaders.transferEncodingHeader);
          sawClient = req.headers.value('X-Emby-Client');
          sawDeviceName = req.headers.value('X-Emby-Device-Name');
          sawDeviceId = req.headers.value('X-Emby-Device-Id');
          sawVersion = req.headers.value('X-Emby-Client-Version');
          // Strict Emby 4.10 / reverse proxy check: reject chunked POST with HTTP 400.
          if (sawContentLength <= 0 || sawTransferEncoding != null) {
            out.statusCode = 400;
            out.write('Chunked body not accepted');
            await out.close();
            return;
          }
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
          if (body['Username'] != 'alice' || body['Pw'] != 'pass123') {
            out.statusCode = 401;
            await out.close();
            return;
          }
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'User': {'Id': 'u_410'},
            'AccessToken': 'tok_410',
          }));
        } else if (path == '/emby/Users/u_410/Views') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({'Items': []}));
        } else if (path == '/emby/System/Info/Public') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({'ServerName': 'Emby410'}));
        } else {
          out.statusCode = 404;
        }
        await out.close();
      });

      final address = EmbyLibrary.composeServerAddress(
        useHttps: false,
        hostOrUrl: '127.0.0.1',
        port: '${server.port}',
      );
      final entry = await EmbyLibrary.login(
        address,
        'alice',
        'pass123',
        group: '媒体库',
        isPrivate: false,
      );

      expect(entry.name, 'Emby410');
      expect(sawContentLength, greaterThan(0));
      expect(sawTransferEncoding, isNull);
      expect(sawClient, 'MarcoMovie');
      expect(sawDeviceName, isNotEmpty);
      expect(sawDeviceId, isNotEmpty);
      expect(sawVersion, isNotEmpty);
    });

    test('retries without standard Authorization header when proxy returns HTTP 400', () async {
      SharedPreferences.setMockInitialValues({});
      var authAttempts = 0;
      var retriedWithoutAuthorization = false;
      var sawQueryClient = false;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final path = req.uri.path;
        final out = req.response;
        if (path == '/emby/Users/AuthenticateByName') {
          authAttempts++;
          await req.drain<void>();
          if (req.headers.value('Authorization') != null) {
            out.statusCode = 400;
            out.write('Bad Authorization header scheme');
            await out.close();
            return;
          }
          retriedWithoutAuthorization = true;
          sawQueryClient = req.uri.queryParameters['X-Emby-Client'] == 'MarcoMovie';
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'User': {'Id': 'u_proxy'},
            'AccessToken': 'tok_proxy',
          }));
        } else if (path == '/emby/Users/u_proxy/Views') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({'Items': []}));
        } else if (path == '/emby/System/Info/Public') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({'ServerName': 'Proxy410'}));
        } else {
          out.statusCode = 404;
        }
        await out.close();
      });

      final entry = await EmbyLibrary.login(
        'http://127.0.0.1:${server.port}',
        'bob',
        'pw',
        group: '媒体库',
        isPrivate: false,
      );

      expect(entry.name, 'Emby · Proxy410');
      expect(authAttempts, 2);
      expect(retriedWithoutAuthorization, isTrue);
      expect(sawQueryClient, isTrue);
    });

    test('surfaces sanitized HTTP 400 response body detail instead of bare status code', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        await req.drain<void>();
        req.response.statusCode = 400;
        req.response.write('<html><body>Invalid device metadata</body></html>');
        await req.response.close();
      });

      await expectLater(
        EmbyLibrary.login(
          'http://127.0.0.1:${server.port}/emby',
          'bob',
          'pw',
          group: '媒体库',
          isPrivate: false,
        ),
        throwsA(
          isA<HttpException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Emby HTTP 400'), contains('Invalid device metadata')),
          ),
        ),
      );
    });
  });

  group('Issue #225: Subscription import HTTP 404 parity with Android', () {
    test('falls back to Android mobile/TVBox UA when server returns HTTP 404 to okhttp and Safari', () async {
      final seenUas = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        seenUas.add(ua);
        final out = req.response;
        if (ua == CmsClient.mobileUserAgent) {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'sites': [
              {
                'key': 'ok_site',
                'name': 'OK影视',
                'type': 1,
                'api': 'http://127.0.0.1:${server.port}/api.php/provide/vod/',
              },
            ],
          }));
        } else {
          out.statusCode = 404;
        }
        await out.close();
      });

      final client = CmsClient();
      final raw = await client.fetchRawConfig('http://127.0.0.1:${server.port}/sub.json');
      expect(raw, contains('ok_site'));
      expect(seenUas, contains(CmsClient.tvBoxUserAgent));
      expect(seenUas, contains(CmsClient.mobileUserAgent));
    });

    test('retries without Accept: application/json header when server returns HTTP 404', () async {
      var sawAcceptless = false;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final accept = req.headers.value(HttpHeaders.acceptHeader);
        final out = req.response;
        if (accept != null && accept.contains('application/json')) {
          out.statusCode = 404;
        } else {
          sawAcceptless = true;
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'sites': [
              {'key': 's1', 'name': 'Acceptless', 'type': 1, 'api': 'http://example.invalid/vod'},
            ],
          }));
        }
        await out.close();
      });

      final client = CmsClient();
      final raw = await client.fetchRawConfig('http://127.0.0.1:${server.port}/config.json');
      expect(raw, contains('Acceptless'));
      expect(sawAcceptless, isTrue);
    });

    test('extractAndNormalizeUrl strips zero-width chars, trailing CJK notes, and decodes percent-encoded IDN', () {
      expect(
        CmsParser.extractAndNormalizeUrl('https://example.invalid/tv.json\u200B（备用线）'),
        'https://example.invalid/tv.json',
      );
      expect(
        CmsParser.extractAndNormalizeUrl('主线：https://example.invalid/api.json，测试'),
        'https://example.invalid/api.json',
      );
      expect(
        CmsParser.normalizeUrl('http://%E5%BD%B1%E8%A7%86.invalid/tv'),
        CmsParser.normalizeUrl('http://影视.invalid/tv'),
      );
      final singlePipe = CmsParser.splitBatchSubscriptionUrls(
        'https://example.invalid/api.json?ver=1|2.json',
      );
      expect(singlePipe.length, 1);
      expect(singlePipe.first.url, 'https://example.invalid/api.json?ver=1');
      final upperComma = CmsParser.splitBatchSubscriptionUrls(
        'HTTPS://example.invalid/a,b.json',
      );
      expect(upperComma.length, 1);
      expect(upperComma.first.url, 'https://example.invalid/a,b.json');
    });
  });

  group('Issues #270, #198 & #213: Headless core subscription edit, batch delete, and netdisk QR safety', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('marco_recent_issues_test_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('updateSubscription updates both name and online URL, keeping old data on fetch failure (#270)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final out = req.response;
        if (req.uri.path == '/v1.json') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'sites': [
              {'key': 'v1_site', 'name': 'V1站点', 'type': 1, 'api': 'http://127.0.0.1:${server.port}/vod1'},
            ],
          }));
        } else if (req.uri.path == '/v2.json') {
          out.headers.contentType = ContentType.json;
          out.write(jsonEncode({
            'sites': [
              {'key': 'v2_site_a', 'name': 'V2站点A', 'type': 1, 'api': 'http://127.0.0.1:${server.port}/vod2a'},
              {'key': 'v2_site_b', 'name': 'V2站点B', 'type': 1, 'api': 'http://127.0.0.1:${server.port}/vod2b'},
            ],
          }));
        } else {
          out.statusCode = 404;
        }
        await out.close();
      });

      final storage = await initTestStorage();
      final prefs = await SharedPreferences.getInstance();
      final bridge = await MacosHeadlessCoreBridge.start(
        storage: storage,
        client: CmsClient(),
        prefs: prefs,
        bindChannel: false,
        downloadsDirResolver: () async => tempDir,
        curatedModuleLoader: (spec, {required forceRefresh}) async => spec.seedItems,
      );
      addTearDown(bridge.dispose);

      Future<Map<String, dynamic>> rpc(String method, Map<String, dynamic> args) async {
        final raw = await bridge.dispatchJson(method, jsonEncode(args));
        return jsonDecode(raw) as Map<String, dynamic>;
      }

      final imported = await rpc('importConfig', {
        'url': 'http://127.0.0.1:${server.port}/v1.json',
        'name': '旧名称',
        'group': '默认分组',
      });
      expect(imported['ok'], isTrue);
      final subs1 = (imported['data']['subscriptions'] as List).cast<Map>();
      expect(subs1.length, 1);
      final subId = subs1.first['id'] as String;
      expect(subs1.first['name'], '旧名称');
      expect(subs1.first['siteCount'], 1);

      // Update BOTH name and online URL to /v2.json
      final updated = await rpc('updateSubscription', {
        'id': subId,
        'name': '新名称',
        'url': 'http://127.0.0.1:${server.port}/v2.json',
        'group': '精选分组',
      });
      expect(updated['ok'], isTrue);
      final subs2 = (updated['data']['subscriptions'] as List).cast<Map>();
      expect(subs2.length, 1);
      expect(subs2.first['id'], subId);
      expect(subs2.first['name'], '新名称');
      expect(subs2.first['group'], '精选分组');
      expect(subs2.first['url'], 'http://127.0.0.1:${server.port}/v2.json');
      expect(subs2.first['siteCount'], 2);

      // Failing URL update must leave existing subscription untouched
      final failed = await rpc('updateSubscription', {
        'id': subId,
        'name': '不应生效',
        'url': 'http://127.0.0.1:${server.port}/missing-404.json',
      });
      expect(failed['ok'], isFalse);
      final afterFail = storage.getSubscriptions();
      expect(afterFail.single.name, '新名称');
      expect(afterFail.single.url, 'http://127.0.0.1:${server.port}/v2.json');

      // Import a second subscription and batch-delete both (#198)
      final imported2 = await rpc('importConfig', {
        'url': 'http://127.0.0.1:${server.port}/v1.json',
        'name': '第二订阅',
      });
      expect(imported2['ok'], isTrue);
      final allIds = storage.getSubscriptions().map((s) => s.id).toList();
      expect(allIds.length, 2);

      final deleted = await rpc('deleteSubscriptions', {'ids': allIds});
      expect(deleted['ok'], isTrue);
      expect(storage.getSubscriptions(), isEmpty);
    });

    test('netdiskPollQr rejects empty or invalid confirmed credentials and resets session on clear (#213)', () async {
      final stubNetdisk = _StubNetdiskService(
        nextPollResult: const NetdiskPollResult(
          state: NetdiskPollState.confirmed,
          message: 'fake confirmed',
          credential: '',
        ),
      );
      final storage = await initTestStorage();
      final prefs = await SharedPreferences.getInstance();
      final bridge = await MacosHeadlessCoreBridge.start(
        storage: storage,
        client: CmsClient(),
        netdiskService: stubNetdisk,
        prefs: prefs,
        bindChannel: false,
        downloadsDirResolver: () async => tempDir,
        curatedModuleLoader: (spec, {required forceRefresh}) async => spec.seedItems,
      );
      addTearDown(bridge.dispose);

      Future<Map<String, dynamic>> rpc(String method, Map<String, dynamic> args) async {
        final raw = await bridge.dispatchJson(method, jsonEncode(args));
        return jsonDecode(raw) as Map<String, dynamic>;
      }

      final startRes = await rpc('netdiskStartQr', {'drive': 'quark'});
      expect(startRes['ok'], isTrue);
      expect(stubNetdisk.resetCalls, 1);
      expect(stubNetdisk.lastResetDrive, 'quark');

      // Empty credential returned with confirmed state MUST downgrade to error, never confirmed
      final pollEmpty = await rpc('netdiskPollQr', {
        'drive': 'quark',
        'sessionJson': startRes['data']['sessionJson'],
      });
      expect(pollEmpty['ok'], isTrue);
      expect(pollEmpty['data']['status'], 'error');
      expect(storage.isNetdiskLoggedIn('quark'), isFalse);

      // Unusable garbage credential MUST also downgrade to error, never confirmed
      stubNetdisk.nextPollResult = const NetdiskPollResult(
        state: NetdiskPollState.confirmed,
        message: 'garbage',
        credential: 'fallback_fake_cookie',
      );
      final pollGarbage = await rpc('netdiskPollQr', {
        'drive': 'quark',
        'sessionJson': startRes['data']['sessionJson'],
      });
      expect(pollGarbage['ok'], isTrue);
      expect(pollGarbage['data']['status'], 'error');
      expect(storage.isNetdiskLoggedIn('quark'), isFalse);

      // Clearing credential resets the underlying drive session cache
      final clearRes = await rpc('netdiskClearCredential', {'drive': 'quark'});
      expect(clearRes['ok'], isTrue);
      expect(stubNetdisk.resetCalls, 2);
    });
  });
}
