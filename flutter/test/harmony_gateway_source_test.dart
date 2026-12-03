import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/ohos_runtime.dart';
import 'package:marco_movie/core/spider_gateway.dart';
import 'package:marco_movie/core/spider_plugin_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  const gateway = SpiderGatewayConfig(
    enabled: true,
    baseUrl: 'http://android.fixture.invalid:9981',
    token: '1234 5678 abcd ef00',
  );

  tearDown(() async {
    await CmsClient.closeScriptSessions();
    SpiderPluginRegistry.instance.resetForTesting();
    OhosRuntime.resetForTesting();
  });

  test('binary URLs require an Android entry class or a portable rule',
      () async {
    SpiderPluginRegistry.instance.setGatewayConfig(gateway);
    final client =
        CmsClient(client: MockClient((req) async => fail('Fetched binary')));
    for (final suffix in ['JAR', 'DEX', 'so']) {
      final site = CmsSite(
        key: 'binary',
        name: 'Douban',
        type: 3,
        api: 'https://fixture.invalid/spider.$suffix?v=2#bin',
      );
      expect(site.isRemoteScriptSource, isFalse);
      expect(site.canBrowse, isFalse);
      await expectLater(
          client.fetchSearch(site, 'movie'), throwsFormatException);
    }
  });

  test('Android gateway receives the selected entry, jar and typed ext',
      () async {
    final sites = CmsParser.parseConfig(
            jsonEncode({
              'spider': './spider.jar',
              'sites': [
                for (final ext in [
                  './settings.json',
                  {'rule': './api'},
                  ['a', 'b'],
                  ' {"url":"./plain-string"} ',
                ])
                  {'key': 'test', 'type': 3, 'api': 'csp_Old', 'ext': ext},
              ]
            }),
            origin: 'https://fixture.invalid/sub/config.json')
        .sites;

    final sentExt = <Object?>[];
    final httpClient = MockClient((req) async {
      expect(req.headers['Authorization'], 'Bearer 12345678abcdef00');
      final body = jsonDecode(req.body) as Map;
      final site = body['site'] as Map;
      expect(site['api'], 'csp_Selected');
      expect(site['jar'], 'https://fixture.invalid/sub/spider.jar');
      expect(site['spider'], site['jar']);
      sentExt.add(site['ext']);
      return http.Response('{"ok":true,"data":{"list":[]}}', 200);
    });
    SpiderPluginRegistry.instance.setGatewayConfig(gateway);
    final client = CmsClient(client: httpClient);
    for (final site in sites) {
      final selected = const SiteOverride(api: 'csp_Selected').applyTo(site);
      await client.fetchSearch(selected, 'film');
    }
    expect(sentExt, [
      'https://fixture.invalid/sub/settings.json',
      {'rule': 'https://fixture.invalid/sub/api'},
      ['a', 'b'],
      ' {"url":"./plain-string"} ',
    ]);
  });

  test(
      'gateway probe rejects other web services and incompatible protocol versions',
      () async {
    for (final data in [
      {},
      {'ok': true},
      {'ok': true, 'protocol': 'v2'},
      {'protocol': SpiderGatewayClient.protocolId},
    ]) {
      final health = await SpiderGatewayClient.checkHealth(
        gateway,
        client: MockClient((_) async => http.Response(jsonEncode(data), 200)),
      );
      expect(health.ok, isFalse);
    }
  });

  test(
      'Harmony routes an installed Android CatPaw site through search, detail and play',
      () async {
    OhosRuntime.debugIsOhosOverride = true;
    const site = CmsSite(
      key: 'paw_movies',
      name: '电影',
      type: 4,
      api: 'catpaw://f00/api/spider/movies',
    );
    expect(site.supported, isFalse);
    expect(site.unsupportedReason, contains('Android'));
    SpiderPluginRegistry.instance.setGatewayConfig(gateway);
    expect(site.usesSpiderGateway, isTrue);
    expect(
        site.copyWith(api: 'catpaw://f00/api/drpy').usesSpiderGateway, isFalse);

    final actions = <String>[];
    final client = CmsClient(client: MockClient((req) async {
      final body = jsonDecode(req.body) as Map;
      expect(body['site']['api'], site.api);
      final action = body['action'] as String;
      actions.add(action);
      final data = switch (action) {
        'search' => {
            'list': [
              {'vod_id': 'show', 'vod_name': 'Sample'}
            ]
          },
        'detail' => {
            'list': [
              {
                'vod_id': 'show',
                'vod_name': 'Sample',
                'vod_play_from': 'line',
                'vod_play_url': r'One$id-1#Two$id-2'
              }
            ]
          },
        'play' => {
            'url': [
              'http://127.0.0.1:1234/local',
              'https://media.example/two.mp4'
            ]
          },
        _ => throw StateError(action),
      };
      if (action == 'play')
        expect(body['params'], {'flag': 'line', 'id': 'id-2'});
      return http.Response(jsonEncode({'ok': true, 'data': data}), 200);
    }));
    final listing = await client.fetchSearch(site, 'Sample');
    final detail = await client.fetchDetail(site, listing.videos.single);
    final second = detail.lines.single.episodes.last;
    expect(second.name, 'Two');
    final playable = await client.resolveEpisodeForPlayback(site, second);
    expect(playable.url, 'https://media.example/two.mp4');
    expect(actions, ['search', 'detail', 'play']);

    final missing = CmsClient(
        client: MockClient((_) async => http.Response.bytes(
            utf8.encode(jsonEncode(
                {'ok': false, 'error': 'Android 蜘蛛网关暂不支持该站点类型：${site.api}'})),
            502)));
    await expectLater(
        missing.fetchSearch(site, 'Sample'),
        throwsA(isA<FormatException>().having(
            (error) => error.message, 'message', contains('导入并启用同一份服务包'))));
  });

  test('a live adapter pack retains its local proxy session during playback',
      () async {
    const script = '''export default class {
      liveContent(arg) {
        this.id = arg;
        return [{name:'News', channels:[{name:arg,url:proxyUrl({channel:arg})}]}];
      }
      proxy(params) {return [200,'text/plain',this.id+':'+params.channel];}
    }''';
    SpiderPluginRegistry.instance.setPacks([
      SpiderAdapterPack.parseJsonString(jsonEncode({
        'schema': SpiderAdapterPack.schemaId,
        'id': 'live',
        'name': 'Local sample',
        'rules': [
          {
            'matchApis': ['csp_Fixture'],
            'kind': 'js',
            'inlineScript': script
          },
        ],
      })),
    ]);
    SpiderPluginRegistry.instance.setGatewayConfig(gateway);
    const source = LiveSource(
        name: 'News',
        url: 'local-news',
        plugin: CmsSite(
          key: 'live-site',
          name: 'News',
          type: 3,
          api: 'csp_Fixture',
        ));
    expect(source.supported, isTrue);
    final client = CmsClient();
    final channel =
        (await client.fetchLiveGroups(source)).single.channels.single;
    final release = client.pinPlaybackSource(source.playbackSite);
    addTearDown(release);
    await CmsClient.retainScriptSessions([source.playbackSite]);
    final playable = client.resolveLiveEpisodeForPlayback(
      source.playbackSite,
      channel.episodes.single,
    );
    final socket = HttpClient();
    addTearDown(() => socket.close(force: true));
    final response =
        await (await socket.getUrl(Uri.parse(playable.url))).close();
    expect(response.statusCode, 200);
    expect(
        await response.transform(utf8.decoder).join(), 'local-news:local-news');
  });
}
