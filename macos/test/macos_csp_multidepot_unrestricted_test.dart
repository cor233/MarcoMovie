import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/csp_bridge.dart';
import 'package:marco_movie/core/guard_source.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/secure_credential_store.dart';
import 'package:marco_movie/core/storage_service.dart';
import 'package:marco_movie/core/subscription_refresh_service.dart';
import 'package:marco_movie/core/wogg_netdisk_adapter.dart';
import 'package:marco_movie/core/wogg_source.dart';

String _bytesToHex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _encodeTvBoxHexAes(String plainJson, {String key = 'testkey888'}) {
  final keyBytes = Uint8List(16);
  final rawKey = utf8.encode(key);
  for (var i = 0; i < 16; i++) {
    keyBytes[i] = i < rawKey.length ? rawKey[i] : 0x30;
  }
  const ivAscii = '9876543210123';
  final ivBytes = Uint8List(16);
  final rawIv = utf8.encode(ivAscii);
  for (var i = 0; i < 16; i++) {
    ivBytes[i] = i < rawIv.length ? rawIv[i] : 0x30;
  }
  final cipher = CmsParser.aes128CbcEncrypt(
    Uint8List.fromList(utf8.encode(plainJson)),
    keyBytes,
    ivBytes,
  );
  return '${_bytesToHex(utf8.encode('\$#$key#\$'))}'
      '${_bytesToHex(cipher)}'
      '${_bytesToHex(utf8.encode(ivAscii))}';
}

String _encryptAppGetData(Object payload, String key, String iv) {
  final keyBytes = Uint8List(16);
  final ivBytes = Uint8List(16);
  final k = utf8.encode(key);
  final v = utf8.encode(iv);
  for (var i = 0; i < 16; i++) {
    keyBytes[i] = i < k.length ? k[i] : 0x30;
    ivBytes[i] = i < v.length ? v[i] : 0x30;
  }
  final cipher = CmsParser.aes128CbcEncrypt(
    Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    keyBytes,
    ivBytes,
  );
  return base64Encode(cipher);
}

String _shareUrl(String host, String path, {Map<String, String>? query}) =>
    Uri(scheme: 'https', host: host, path: path, queryParameters: query)
        .toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. Zero unnecessary .jar gate for mainstream CSP rule/App/utility/script sites', () {
    test('all mainstream rule-engine, App-family, utility, and script CSP sites are supported without jar/spider', () {
      final supportedCases = <CmsSite>[
        // XYQHiker / XYQ / XBPQ / XP / XPath (case-insensitive + Guard/Spider/V2/numeric suffixes)
        const CmsSite(
          key: 'xyqhiker_1',
          name: '香雅情Hiker',
          type: 3,
          api: 'csp_XYQHiker',
          ext: 'https://rules.example.test/xyq/movie.json',
        ),
        const CmsSite(
          key: 'xyqhiker_guard',
          name: '香雅情Guard',
          type: 3,
          api: 'csp_XYQHikerGuard',
          ext: '{"首页推荐链接":"https://site.example.test","分类链接":"https://site.example.test/{cateId}-{catePg}"}',
        ),
        const CmsSite(
          key: 'xbpq_v2',
          name: 'XBPQ V2',
          type: 3,
          api: 'csp_XBPQV2Spider',
          ext: '{"主页url":"https://xbpq.example.test"}',
        ),
        const CmsSite(
          key: 'xp_short',
          name: 'XP简写',
          type: 3,
          api: 'csp_XPGuard',
          ext: '{"homeUrl":"https://xp.example.test"}',
        ),
        const CmsSite(
          key: 'xpath_mac',
          name: 'XPathMacFilter',
          type: 3,
          api: 'csp_XPathMacFilterGuard',
          ext: 'https://rules.example.test/xp/mac.json',
        ),
        // App API family without jar
        for (final api in const [
          'csp_AppYsV2',
          'csp_AppYs',
          'csp_AppV2',
          'csp_AppTT',
          'csp_AppTTGuard',
          'csp_AppGet',
          'csp_AppGet2',
          'csp_AppGetGuard',
          'csp_AppRJ',
          'csp_AppRJSpider',
          'csp_AppQi',
          'csp_AppQiV2',
          'csp_AppFox',
          'csp_AppShark',
          'csp_AppMao',
          'csp_AppSK',
          'csp_AppZM',
          'csp_AppMuou',
          'csp_AppDa',
          'csp_AppSy',
          'csp_App3Q',
          'csp_App3G',
          'csp_Hxq',
          'csp_HxqGuard',
          'csp_Market',
          'csp_T4',
          'csp_T4Guard',
        ])
          CmsSite(
            key: api.toLowerCase(),
            name: api,
            type: 3,
            api: api,
            ext: '{"url":"https://app.example.test/api.php/app/","dataKey":"0123456789abcdef"}',
          ),
        // Built-in utility & configured self-hosted sites without jar
        const CmsSite(key: 'bili', name: '哔哩', type: 3, api: 'csp_Bili'),
        const CmsSite(key: 'bili_g', name: '哔哩G', type: 3, api: 'csp_BiliGuard'),
        const CmsSite(key: 'douban', name: '豆瓣', type: 3, api: 'csp_Douban'),
        const CmsSite(key: 'local_media', name: '本地媒体', type: 3, api: 'csp_Local'),
        const CmsSite(key: 'push_1', name: '推送', type: 3, api: 'csp_Push'),
        const CmsSite(key: 'push_2', name: '推送代理', type: 3, api: 'csp_PushAgent'),
        const CmsSite(
          key: 'alist_cfg',
          name: 'AList网盘',
          type: 3,
          api: 'csp_AList',
          ext: '{"drives":[{"name":"影视库","server":"https://alist.example.test"}]}',
        ),
        const CmsSite(
          key: 'webdav_cfg',
          name: 'WebDAV片库',
          type: 3,
          api: 'csp_WebDAV',
          ext: 'https://webdav.example.test/movies/',
        ),
        // Jar-less Guard VOD with explicit siteUrl
        const CmsSite(
          key: 'libvio_nojar',
          name: '立播无Jar',
          type: 3,
          api: 'csp_LibvioGuard',
          ext: '{"siteUrl":"https://libvio.example.test/"}',
        ),
        // Arbitrary csp_* carrying inline XBPQ/XYQ JSON rule
        const CmsSite(
          key: 'custom_inline_rule',
          name: '自定义内联规则',
          type: 3,
          api: 'csp_CustomCommunityRule',
          ext: '{"主页url":"https://custom.example.test","数组":"<li&&</li>"}',
        ),
        // DRPY / JS / Python script spiders without jar
        const CmsSite(
          key: 'drpys',
          name: 'DRPYS',
          type: 3,
          api: 'csp_DrpyS',
          ext: 'https://scripts.example.test/js/movie.js',
        ),
        const CmsSite(
          key: 'py_spider',
          name: 'Python蜘蛛',
          type: 3,
          api: 'csp_PyGuard',
          ext: 'https://scripts.example.test/py/vod.py',
        ),
        const CmsSite(
          key: 't4_http',
          name: 'HTTP T4',
          type: 4,
          api: 'https://t4.example.test/spider/vod',
        ),
      ];

      for (final site in supportedCases) {
        expect(site.jar, isEmpty);
        expect(site.spider, isEmpty);
        expect(
          site.supported,
          isTrue,
          reason:
              '${site.key} (${site.api}) should be supported without jar; got status=${site.capabilityStatus} (${site.unsupportedReason})',
        );
        expect(site.capabilityStatus, CmsSite.statusOk, reason: site.key);
      }

      // Guard bypass helper accurately identifies jar-less Guard sites served locally
      const appTtNoJar = CmsSite(
        key: 'apptt_local',
        name: 'AppTT',
        type: 3,
        api: 'csp_AppTTGuard',
        ext: '{"url":"https://apptt.example.test/api.php/app/"}',
      );
      expect(GuardSource.supports(appTtNoJar), isFalse);
      expect(GuardSource.canBypassJarWithLocalEngine(appTtNoJar), isTrue);
      expect(appTtNoJar.supported, isTrue);

      // Unconfigured AList/WebDAV templates stay clearly explained
      const emptyAlist = CmsSite(key: 'empty_alist', name: 'AList模板', type: 3, api: 'csp_Alist');
      expect(emptyAlist.supported, isFalse);
      expect(emptyAlist.unsupportedReason, contains('自建服务模板'));
    });
  });

  group('2. Netdisk / Cloud-Share / PanSearch CSP adapters & 10 cloud share providers', () {
    test('recognizes all mainstream netdisk aliases & ext shapes without jar', () {
      final b64Json = base64Encode(
        utf8.encode('{"site":"https://b64-json.example.test/","token":"tok"}'),
      );
      final b64PlainUrl = base64Encode(
        utf8.encode('https://b64-url.example.test/'),
      );

      final netdiskApis = <String>[
        'csp_Wogg4K',
        'csp_Muou',
        'csp_MuouGuard',
        'csp_Labi',
        'csp_Duoduo',
        'csp_Zhizhen',
        'csp_Ouge',
        'csp_Shandian',
        'csp_Huban',
        'csp_Xiaomi',
        'csp_Erxiao',
        'csp_Tudou',
        'csp_Paper',
        'csp_YiSo',
        'csp_Zhaozy',
        'csp_UpYun',
        'csp_GitCafe',
        'csp_Dovx',
        'csp_PanSou',
        'csp_PanSearch',
        'csp_PanSoso',
        'csp_PanTa',
        'csp_TGSou',
        'csp_TgSearch',
        'csp_YunPan',
        'csp_CloudPan',
        'csp_QuarkPan',
        'csp_UCPan',
        'csp_BaiduPan',
        'csp_AliPan',
        'csp_115Pan',
        'csp_XunleiPan',
        'csp_ThunderPan',
        'csp_TianyiPan',
        'csp_189Pan',
        'csp_Guangya',
        'csp_139Pan',
        'csp_PikPak',
        'csp_AiNewMuouGuard',
        'csp_AiNewWoggGuard',
        'csp_AiNewLabiGuard',
        'csp_SoAiAiPanSoGuard',
        'csp_BrandNew4KPan',
      ];

      final extVariants = <String>[
        'https://pan-direct.example.test/',
        '{"site":"https://pan-obj.example.test/","proxy":"https://proxy.example.test","cookie":"sid=1","token":"t"}',
        '{"domains":["https://m1.example.test/","https://m2.example.test/"]}',
        r'https://cfg.example.test/token.json$$$https://pan-tok.example.test/$$$noproxy',
        b64Json,
        b64PlainUrl,
      ];

      for (var i = 0; i < netdiskApis.length; i++) {
        final api = netdiskApis[i];
        final ext = extVariants[i % extVariants.length];
        final site = CmsSite(
          key: 'nd_$i',
          name: '$api 4K网盘',
          type: 3,
          api: api,
          ext: ext,
        );
        expect(
          WoggNetdiskAdapter.supports(site),
          isTrue,
          reason: '$api with ext variant ${i % extVariants.length} must be supported',
        );
        expect(site.supported, isTrue, reason: api);
      }

      // WoggSource supports JSON multi-mirror and Base64 JSON without jar
      final woggB64 = CmsSite(
        key: 'wogg_b64',
        name: '玩偶4K',
        type: 3,
        api: 'csp_WoGGGuard',
        ext: base64Encode(
          utf8.encode(
            '{"site_urls":["https://wogg-1.example.test","https://wogg-2.example.test"]}',
          ),
        ),
      );
      expect(WoggSource.supports(woggB64), isTrue);
      expect(woggB64.supported, isTrue);
    });

    test('WoggNetdiskAdapter.parseDetail extracts all 10 cloud drive share URLs cleanly', () {
      final shareLinks = <String>[
        '${_shareUrl('pan.quark.cn', '/s/qk001')} 提取码：a1b2',
        _shareUrl('drive.uc.cn', '/s/uc002'),
        _shareUrl('www.alipan.com', '/s/ali003'),
        '${_shareUrl('pan.baidu.com', '/s/1bd004')} 提取码: c3d4',
        '${_shareUrl('115.com', '/s/sw115005')} 访问码：e5f6',
        '${_shareUrl('pan.xunlei.com', '/s/xl006')} 提取码: g7h8',
        '${_shareUrl('cloud.189.cn', '/t/ty007')} 访问码: j9k0',
        _shareUrl('pan.guangya.com', '/s/gy008'),
        _shareUrl('caiyun.139.com', '/m/i', query: {'id': 'm139009'}),
        _shareUrl('mypikpak.com', '/s/pp010'),
      ];
      final detailHtml = '''
      <html><body>
        <h1>流浪地球3 4K原盘</h1>
        <div class="module-downlist">
          ${shareLinks.map((u) => '<div class="module-row-info"><a data-clipboard-text="$u">4K合集</a></div>').join('\n')}
        </div>
      </body></html>
      ''';

      final detail = WoggNetdiskAdapter.parseDetail(
        detailHtml,
        Uri.parse('https://pan-hub.example.test/'),
        const CmsVideo(id: '9001', title: '流浪地球3'),
      );

      expect(
        detail.lines.map((l) => l.name).toList(),
        [
          '4K 网盘 · 夸克',
          '4K 网盘 · UC',
          '4K 网盘 · 阿里云盘',
          '4K 网盘 · 百度',
          '4K 网盘 · 115网盘',
          '4K 网盘 · 迅雷云盘',
          '4K 网盘 · 天翼云盘',
          '4K 网盘 · 光鸭云盘',
          '4K 网盘 · 移动云盘',
          '4K 网盘 · PikPak',
        ],
      );
      expect(detail.lines[0].episodes.single.url, contains('pwd=a1b2'));
      expect(detail.lines[4].episodes.single.url, contains('pwd=e5f6'));
      expect(detail.lines[5].episodes.single.url, contains('pwd=g7h8'));
      expect(detail.lines[6].episodes.single.url, contains('pwd=j9k0'));
    });
  });

  group('3. Real 127.0.0.1 Loopback End-to-End Browse -> Search -> Detail -> Play', () {
    test('XYQHiker, AES AppGet, jar-less T4, AList, and PanSou POST run end-to-end over loopback HTTP', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      const appGetKey = '0123456789abcdef';
      const appGetIv = 'fedcba9876543210';

      server.listen((req) async {
        final path = req.uri.path;
        req.response.headers.contentType = ContentType.json;

        // 1. XYQHiker routes
        if (path == '/xyq/rule.json') {
          req.response.write(jsonEncode({
            '首页推荐链接': '$origin/xyq/home',
            '分类名称': '电影&剧集',
            '分类名称替换词': 'movie&drama',
            '分类链接': '$origin/xyq/cate/{cateId}-{catePg}.html',
            '搜索链接': '$origin/xyq/search?wd={wd}',
            '首页片单列表数组规则': '.vod-card',
            '首页片单标题': 'a&&title',
            '首页片单链接': 'a&&href',
            '首页片单图片': 'img&&data-src',
            '首页片单副标题': '.tag&&Text',
            '分类列表数组规则': '.vod-card',
            '分类片单标题': 'a&&title',
            '分类片单链接': 'a&&href',
            '分类片单图片': 'img&&data-src',
            '搜索列表数组规则': '.vod-card',
            '线路列表数组规则': '.tab-item',
            '线路标题': 'Text',
            '播放列表数组规则': '.ep-list',
            '选集列表数组规则': 'a',
            '选集标题': 'a&&Text',
            '选集链接': 'a&&href',
            '简介详情': '.synopsis&&Text',
          }));
        } else if (path == '/xyq/home' ||
            path.startsWith('/xyq/cate/') ||
            path == '/xyq/search') {
          req.response.headers.contentType = ContentType.html;
          req.response.write('''
            <html><body>
              <div class="vod-card">
                <a href="/xyq/detail/77.html" title="三体动画">
                  <img data-src="/img/77.jpg" />
                  <span class="tag">更新至12集</span>
                </a>
              </div>
            </body></html>
          ''');
        } else if (path == '/xyq/detail/77.html') {
          req.response.headers.contentType = ContentType.html;
          req.response.write('''
            <html><body>
              <div class="tab-item">蓝光专线</div>
              <div class="synopsis">硬核科幻改编</div>
              <div class="ep-list">
                <a href="/xyq/play/77-1.html">第01集</a>
              </div>
            </body></html>
          ''');
        } else if (path == '/xyq/play/77-1.html') {
          req.response.headers.contentType = ContentType.html;
          req.response.write(
            '<script>var player_aaaa={"encrypt":0,"url":"$origin/stream/xyq.m3u8"};</script>',
          );
        }
        // 2. AppGet AES-128-CBC routes
        else if (path == '/appget/api.php/getappapi.index/initV119') {
          req.response.write(jsonEncode({
            'code': 1,
            'data': _encryptAppGetData({
              'type_list': [
                {'type_id': 1, 'type_name': '电影'},
              ],
              'recommend_list': [
                {
                  'vod_id': 'ag-1',
                  'vod_name': '封神第二部',
                  'vod_pic': '$origin/img/fs.jpg',
                },
              ],
            }, appGetKey, appGetIv),
          }));
        } else if (path == '/appget/api.php/getappapi.index/searchList') {
          req.response.write(jsonEncode({
            'code': 1,
            'data': _encryptAppGetData({
              'list': [
                {
                  'vod_id': 'ag-1',
                  'vod_name': '封神第二部',
                  'vod_pic': '$origin/img/fs.jpg',
                },
              ],
            }, appGetKey, appGetIv),
          }));
        } else if (path == '/appget/api.php/getappapi.index/vodDetail') {
          req.response.write(jsonEncode({
            'code': 1,
            'data': _encryptAppGetData({
              'vod': {
                'vod_id': 'ag-1',
                'vod_name': '封神第二部',
                'vod_play_from': '极速蓝光',
                'vod_play_url': '正片\$$origin/stream/appget.m3u8',
              },
            }, appGetKey, appGetIv),
          }));
        }
        // 3. Jar-less csp_T4 route
        else if (path == '/t4/vod') {
          final q = req.uri.queryParameters;
          if (q.containsKey('play')) {
            req.response.write(jsonEncode({
              'parse': 0,
              'url': '$origin/stream/t4.m3u8',
            }));
          } else if (q['ac'] == 'detail' && q['ids'] == 't4-8') {
            req.response.write(jsonEncode({
              'list': [
                {
                  'vod_id': 't4-8',
                  'vod_name': '沙丘2',
                  'vod_play_from': 'T4直连',
                  'vod_play_url': '正片\$t4_opaque_token_8',
                },
              ],
            }));
          } else {
            req.response.write(jsonEncode({
              'class': [
                {'type_id': '1', 'type_name': '热门电影'},
              ],
              'list': [
                {'vod_id': 't4-8', 'vod_name': '沙丘2'},
              ],
            }));
          }
        }
        // 4. Configured AList route
        else if (path == '/alist/api/fs/list') {
          req.response.write(jsonEncode({
            'code': 200,
            'data': {
              'content': [
                {
                  'name': 'Interstellar.4K.mkv',
                  'is_dir': false,
                  'raw_url': '$origin/stream/interstellar.mkv',
                },
              ],
            },
          }));
        }
        // 5. PanSou POST search route (WoggNetdiskAdapter)
        else if (path == '/pansou/api/search' && req.method == 'POST') {
          final bodyText = await utf8.decoder.bind(req).join();
          final bodyMap = jsonDecode(bodyText) as Map<String, dynamic>;
          expect(bodyMap['kw'], '奥本海默');
          req.response.write(jsonEncode({
            'code': 0,
            'data': {
              'merged_by_type': {
                '115': [
                  {
                    'url': _shareUrl('115.com', '/s/sw999'),
                    'note': '奥本海默 4K原盘',
                    'password': 'ab12',
                  },
                ],
              },
            },
          }));
        } else {
          req.response.statusCode = 404;
          req.response.write('Not Found');
        }
        await req.response.close();
      });

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);
      final client = CmsClient();

      // A. XYQHiker full cycle
      final xyqSite = CmsSite(
        key: 'xyqhiker',
        name: 'XYQHiker站点',
        type: 3,
        api: 'csp_XYQHiker',
        ext: '$origin/xyq/rule.json',
      );
      expect(xyqSite.supported, isTrue);
      final (xyqCats, xyqHome) = await client.fetchHome(xyqSite);
      expect(xyqCats.map((c) => (c.id, c.name)).toList(), [
        ('movie', '电影'),
        ('drama', '剧集'),
      ]);
      expect(xyqHome.videos.single.title, '三体动画');
      final xyqSearch = await client.fetchSearch(xyqSite, '三体');
      expect(xyqSearch.videos.single.title, '三体动画');
      final xyqDetail = await client.fetchDetail(xyqSite, xyqHome.videos.single);
      expect(xyqDetail.description, '硬核科幻改编');
      expect(xyqDetail.lines.single.name, '蓝光专线');
      final xyqPlayed = await client.resolveEpisodeForPlayback(
        xyqSite,
        xyqDetail.lines.single.episodes.single,
      );
      expect(xyqPlayed.url, '$origin/stream/xyq.m3u8');

      // B. AppGet AES-128-CBC full cycle
      final appGetSite = CmsSite(
        key: 'appget_aes',
        name: 'AppGet加密源',
        type: 3,
        api: 'csp_AppGetGuard',
        ext: jsonEncode({
          'url': '$origin/appget',
          'dataKey': appGetKey,
          'dataIv': appGetIv,
        }),
      );
      expect(appGetSite.supported, isTrue);
      final (agCats, agHome) = await client.fetchHome(appGetSite);
      expect(agCats.single.name, '电影');
      expect(agHome.videos.single.title, '封神第二部');
      final agSearch = await client.fetchSearch(appGetSite, '封神');
      expect(agSearch.videos.single.id, 'ag-1');
      final agDetail = await client.fetchDetail(appGetSite, agHome.videos.single);
      expect(agDetail.lines.single.episodes.single.url, '$origin/stream/appget.m3u8');

      // C. Jar-less csp_T4 full cycle
      final t4Site = CmsSite(
        key: 't4_nojar',
        name: '无Jar T4',
        type: 3,
        api: 'csp_T4Guard',
        ext: '$origin/t4/vod',
      );
      expect(t4Site.supported, isTrue);
      final (t4Cats, t4Home) = await client.fetchHome(t4Site);
      expect(t4Cats.single.name, '热门电影');
      final t4Detail = await client.fetchDetail(t4Site, t4Home.videos.single);
      expect(t4Detail.lines.single.episodes.single.needsSourceResolution, isTrue);
      final t4Played = await client.resolveEpisodeForPlayback(
        t4Site,
        t4Detail.lines.single.episodes.single,
      );
      expect(t4Played.url, '$origin/stream/t4.m3u8');

      // D. Configured AList full cycle
      final alistSite = CmsSite(
        key: 'alist_1',
        name: '我的AList',
        type: 3,
        api: 'csp_Alist',
        ext: jsonEncode({
          'drives': [
            {'name': '电影盘', 'server': '$origin/alist'},
          ],
        }),
      );
      expect(alistSite.supported, isTrue);
      final (alCats, alHome) = await client.fetchHome(alistSite);
      expect(alCats.single.name, '电影盘');
      expect(alHome.videos.single.title, 'Interstellar.4K.mkv');
      expect(
        alHome.videos.single.lines.single.episodes.single.url,
        '$origin/stream/interstellar.mkv',
      );

      // E. PanSou POST search via WoggNetdiskAdapter + 115 share line preserved in detail
      final pansouSite = CmsSite(
        key: 'pansou_post',
        name: '盘搜4K',
        type: 3,
        api: 'csp_PanSou',
        ext: jsonEncode({'url': '$origin/pansou', 'mode': 'pansou'}),
      );
      expect(pansouSite.supported, isTrue);
      final psSearch = await client.fetchSearch(pansouSite, '奥本海默');
      expect(psSearch.videos, hasLength(1));
      final psDetail = await client.fetchDetail(pansouSite, psSearch.videos.single);
      expect(psDetail.lines.single.name, '4K 网盘 · 115网盘');
      expect(psDetail.lines.single.episodes.single.url, startsWith('mmshare://'));
    });
  });

  group('4. Multi-depot inheritance (spider/wallpaper/parses/doh/rules/ads) & heterogeneous parsing', () {
    test('outer storeHouse/urls defaults inherit into child sub-warehouses across import, switch, and staged refresh', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final storage = await StorageService.init(
        fileStore: InMemoryStorageFileStore(),
        secureStore: InMemorySecureCredentialStore(),
      );

      final client = CmsClient(
        client: MockClient((req) async {
          switch (req.url.path) {
            case '/dc/root.json':
              return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'spider': './shared/master.jar;md5;0123456789abcdef0123456789abcdef',
                  'wallpaper': './wall/bg.jpg',
                  'parses': [
                    {'name': '主解析', 'type': 1, 'url': 'https://jx.example.test/?url='},
                  ],
                  'doh': [
                    {'name': 'DoH-Test', 'url': 'https://dns.example.test/dns-query'},
                  ],
                  'rules': [
                    {'name': 'ad-rule', 'hosts': ['cdn.example.test'], 'regex': ['#EXT-X-DISCONTINUITY']},
                  ],
                  'ads': ['ads.example.test'],
                  'storeHouse': [
                    {'sourceName': '主仓', 'sourceUrl': '../sub/depot_a.json'},
                    {'sourceName': '副仓', 'sourceUrl': '../sub/depot_b.json'},
                  ],
                })),
                200,
              );
            case '/sub/depot_a.json':
              // Deliberately omits spider, wallpaper, parses, doh, rules, ads!
              return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'sites': [
                    {
                      'key': 'guard_inherited',
                      'name': '继承Spider的Guard站点',
                      'type': 3,
                      'api': 'csp_Dm84Guard',
                    },
                    {
                      'key': 'xyq_rel',
                      'name': '相对路径XYQHiker',
                      'type': 3,
                      'api': 'csp_XYQHiker',
                      'ext': 'rules/xyq.json',
                    },
                    {
                      'key': 'py_rel',
                      'name': '相对路径Python',
                      'type': 3,
                      'api': 'csp_Hipy',
                      'ext': 'py/movie.py',
                    },
                  ],
                })),
                200,
              );
            case '/sub/depot_b.json':
              // Overrides spider with its own jar, inherits wallpaper/parses/doh/rules/ads!
              return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'spider': './custom_b.jar;md5;abcdef0123456789abcdef0123456789',
                  'sites': [
                    {
                      'key': 'vod_b',
                      'name': '副仓CMS',
                      'type': 1,
                      'api': 'https://vod-b.example.test/api.php/provide/vod',
                    },
                  ],
                })),
                200,
              );
            default:
              return http.Response('Not Found', 404);
          }
        }),
      );

      final resolved = await client.resolveConfigInput(
        urlInput: 'https://hub.example.test/dc/root.json',
      );
      expect(resolved.origin, 'https://hub.example.test/sub/depot_a.json');
      expect(
        resolved.config.spider,
        'https://hub.example.test/dc/shared/master.jar;md5;0123456789abcdef0123456789abcdef',
      );
      expect(resolved.config.wallpaper, 'https://hub.example.test/dc/wall/bg.jpg');
      expect(resolved.config.parses.single.url, 'https://jx.example.test/?url=');
      expect(resolved.config.doh.single['name'], 'DoH-Test');
      expect(resolved.config.rules.single.name, 'ad-rule');
      expect(resolved.config.ads, ['ads.example.test']);

      // Inherited spider makes Guard site supported, and relative ext paths resolve against child origin!
      final guardSite = resolved.config.sites.firstWhere((s) => s.key == 'guard_inherited');
      expect(guardSite.supported, isTrue);
      expect(
        guardSite.pluginReference,
        'https://hub.example.test/dc/shared/master.jar;md5;0123456789abcdef0123456789abcdef',
      );
      final xyqRel = resolved.config.sites.firstWhere((s) => s.key == 'xyq_rel');
      expect(xyqRel.ext, 'https://hub.example.test/sub/rules/xyq.json');
      expect(xyqRel.supported, isTrue);
      final pyRel = resolved.config.sites.firstWhere((s) => s.key == 'py_rel');
      expect(pyRel.ext, 'https://hub.example.test/sub/py/movie.py');
      expect(pyRel.isPythonSource, isTrue);
      expect(pyRel.supported, isTrue);

      // Save subscription, switch to depot_b -> keeps its own spider & inherits parses/wallpaper/doh/rules/ads
      final entry = SubscriptionEntry(
        id: 'multi_1',
        name: '测试多仓',
        url: resolved.origin,
        warehouseUrl: 'https://hub.example.test/dc/root.json',
        activeDepotName: resolved.activeDepotName,
        depots: resolved.depots,
        rawContent: resolved.rawConfig,
        format: '多仓',
        siteCount: resolved.config.supportedSites.length,
        updatedAt: 1000,
      );
      final switched = await client.switchSubscriptionDepot(entry, resolved.depots[1]);
      final switchedCfg = CmsParser.parseConfig(switched.rawContent, origin: switched.url);
      expect(
        switchedCfg.spider,
        'https://hub.example.test/sub/custom_b.jar;md5;abcdef0123456789abcdef0123456789',
      );
      expect(switchedCfg.wallpaper, 'https://hub.example.test/dc/wall/bg.jpg');
      expect(switchedCfg.parses.single.url, 'https://jx.example.test/?url=');
      expect(switchedCfg.ads, ['ads.example.test']);

      // Staged refresh on depot_a retains outer warehouse inheritance cleanly!
      await storage.upsertSubscriptions([entry]);
      final refresher = StagedSubscriptionRefreshService(
        storage: storage,
        client: client,
      );
      final summary = await refresher.refreshAll();
      expect(summary.updatedCount, 1);
      final refreshedCfg = storage.loadSavedConfig()!;
      expect(
        refreshedCfg.spider,
        'https://hub.example.test/dc/shared/master.jar;md5;0123456789abcdef0123456789abcdef',
      );
      expect(refreshedCfg.parses.single.url, 'https://jx.example.test/?url=');
      expect(refreshedCfg.sites.every((s) => s.supported), isTrue);
    });

    test('parses BOM + // and /* */ comments + trailing commas + Base64 + Hex AES + JPEG stego + GZip', () {
      const commentedJson = '''
\uFEFF{
  // Line comment before sites
  /* Multi-line
     comment */
  "sites": [
    {
      "key": "vod_clean",
      "name": "注释兼容测试",
      "type": 1,
      "api": "https://clean.example.test/api.php/provide/vod/", // inline comment after URL
    },
  ],
}
''';
      final direct = CmsParser.parseConfig(commentedJson);
      expect(direct.sites.single.api, 'https://clean.example.test/api.php/provide/vod/');

      // Base64 encoded
      final b64Doc = base64Encode(utf8.encode(commentedJson));
      expect(CmsParser.parseConfig(b64Doc).sites.single.key, 'vod_clean');

      // TVBox 2423 Hex AES
      final hexDoc = _encodeTvBoxHexAes(commentedJson);
      expect(CmsParser.parseConfig(hexDoc).sites.single.key, 'vod_clean');

      // JPEG + ** steganography
      final stegoBytes = <int>[
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9,
        0x2A, 0x2A,
        ...ascii.encode(b64Doc),
      ];
      final stegoText = CmsParser.decodeConfigDocument(stegoBytes);
      expect(CmsParser.parseConfig(stegoText).sites.single.key, 'vod_clean');

      // GZip compressed
      final gzBytes = const GZipEncoder().encode(utf8.encode(commentedJson));
      final gzText = CmsParser.decodeConfigDocument(gzBytes);
      expect(CmsParser.parseConfig(gzText).sites.single.key, 'vod_clean');
    });
  });

  group('5. Android-only P2P .so diagnostics & smooth cross-source fallback', () {
    test('P2P spiders report specific diagnostic reason and fall back cleanly via cross-source search', () async {
      const sixv = CmsSite(key: 'sixv', name: '新6V磁力', type: 3, api: 'csp_SixV');
      const magnet = CmsSite(key: 'mag', name: '磁力源', type: 3, api: 'csp_MagnetGuard');
      const p2p = CmsSite(key: 'p2p', name: 'P2P源', type: 3, api: 'csp_P2PDownload');
      const thunderBt = CmsSite(key: 'tbt', name: '迅雷BT', type: 3, api: 'csp_ThunderBt');
      const xunleiBt = CmsSite(key: 'xbt', name: '迅雷磁力', type: 3, api: 'csp_XunleiBt');

      for (final s in [sixv, magnet, p2p, thunderBt, xunleiBt]) {
        expect(CspBridge.isP2pOnlySite(s), isTrue, reason: s.api);
        expect(s.supported, isFalse, reason: s.api);
        expect(s.actionableUnsupportedHint, contains('需 Android 原生 P2P 组件，macOS 可用跨源搜索兜底'));
      }
      expect(magnet.unsupportedReason, '需 Android 原生 P2P 组件，macOS 可用跨源搜索兜底');
      expect(p2p.unsupportedReason, '需 Android 原生 P2P 组件，macOS 可用跨源搜索兜底');

      const fallbackCms = CmsSite(
        key: 'fallback_vod',
        name: '极速备用CMS',
        type: 1,
        api: 'https://fallback.example.test/api.php/provide/vod/',
      );
      final client = CmsClient(
        client: MockClient((req) async {
          if (req.url.host == 'fallback.example.test') {
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'code': 1,
                'list': [
                  {
                    'vod_id': 'fb-1',
                    'vod_name': '盗梦空间',
                    'vod_play_from': '极速m3u8',
                    'vod_play_url': '正片\$https://cdn.example.test/inception.m3u8',
                  },
                ],
              })),
              200,
            );
          }
          return http.Response('Not Found', 404);
        }),
      );

      // playableDetail on unsupported P2P site smoothly falls back to healthy candidate
      final (winner, detail) = await client.playableDetail(
        sixv,
        const CmsVideo(id: 'sixv-1', title: '盗梦空间'),
        [sixv, fallbackCms],
      );
      expect(winner.key, 'fallback_vod');
      expect(detail.lines.single.episodes.single.url, 'https://cdn.example.test/inception.m3u8');

      // searchAcrossSites skips P2P without errors and returns healthy hits
      final results = await client
          .searchAcrossSites([sixv, magnet, fallbackCms], '盗梦空间')
          .toList();
      expect(results, hasLength(1));
      expect(results.single.$1.key, 'fallback_vod');
      expect(results.single.$2.single.title, '盗梦空间');
    });
  });
}
