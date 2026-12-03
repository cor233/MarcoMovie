import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/catpaw_host.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/csp_bridge.dart';
import 'package:marco_movie/core/csp_rule_engines.dart';
import 'package:marco_movie/core/jar_dex_inspector.dart';
import 'package:marco_movie/core/models.dart';

/// Builds a minimal, spec-compliant Android DEX 035 binary in memory for testing
/// read-only `JarDexInspector` extraction (supports `static_values`, `const-string`,
/// and `const-string/jumbo` without ever executing bytecode).
Uint8List _buildSyntheticDex(
  List<({
    String descriptor,
    String superDescriptor,
    List<String> staticStrings,
    List<String> constStrings,
    List<String> jumboStrings,
  })> classes,
) {
  final strings = <String>[];
  int intern(String s) {
    final idx = strings.indexOf(s);
    if (idx >= 0) return idx;
    strings.add(s);
    return strings.length - 1;
  }

  final types = <int>[];
  int internType(String desc) {
    final sIdx = intern(desc);
    final tIdx = types.indexOf(sIdx);
    if (tIdx >= 0) return tIdx;
    types.add(sIdx);
    return types.length - 1;
  }

  final classSpecs = <({
    int classTypeIdx,
    int superTypeIdx,
    List<int> staticStrIdxs,
    List<int> constStrIdxs,
    List<int> jumboStrIdxs,
  })>[];

  for (final c in classes) {
    classSpecs.add((
      classTypeIdx: internType(c.descriptor),
      superTypeIdx: internType(c.superDescriptor),
      staticStrIdxs: [for (final s in c.staticStrings) intern(s)],
      constStrIdxs: [for (final s in c.constStrings) intern(s)],
      jumboStrIdxs: [for (final s in c.jumboStrings) intern(s)],
    ));
  }

  void writeUleb128(BytesBuilder out, int value) {
    var v = value;
    do {
      var byte = v & 0x7F;
      v >>>= 7;
      if (v != 0) byte |= 0x80;
      out.addByte(byte);
    } while (v != 0);
  }

  void writeUint16(BytesBuilder out, int value) {
    out.addByte(value & 0xFF);
    out.addByte((value >> 8) & 0xFF);
  }

  void writeUint32(BytesBuilder out, int value) {
    out.addByte(value & 0xFF);
    out.addByte((value >> 8) & 0xFF);
    out.addByte((value >> 16) & 0xFF);
    out.addByte((value >> 24) & 0xFF);
  }

  const headerSize = 0x70;
  const stringIdsOff = headerSize;
  final typeIdsOff = stringIdsOff + strings.length * 4;
  final classDefsOff = typeIdsOff + types.length * 4;
  final dataBaseOff = classDefsOff + classSpecs.length * 32;

  final dataSection = BytesBuilder();
  void align4() {
    while ((dataBaseOff + dataSection.length) % 4 != 0) {
      dataSection.addByte(0);
    }
  }

  // 1. String data items
  final stringDataOffsets = <int>[];
  for (final s in strings) {
    stringDataOffsets.add(dataBaseOff + dataSection.length);
    final utf8Bytes = utf8.encode(s);
    writeUleb128(dataSection, s.length);
    dataSection.add(utf8Bytes);
    dataSection.addByte(0);
  }

  // 2. Per-class static_values, code_item, and class_data_item
  final classDataOffsets = <int>[];
  final staticValuesOffsets = <int>[];
  for (final spec in classSpecs) {
    if (spec.staticStrIdxs.isNotEmpty) {
      staticValuesOffsets.add(dataBaseOff + dataSection.length);
      writeUleb128(dataSection, spec.staticStrIdxs.length);
      for (final sIdx in spec.staticStrIdxs) {
        // VALUE_STRING = 0x17, value_arg = 3 (4 bytes) -> header = 0x77
        dataSection.addByte(0x77);
        writeUint32(dataSection, sIdx);
      }
    } else {
      staticValuesOffsets.add(0);
    }

    if (spec.constStrIdxs.isNotEmpty || spec.jumboStrIdxs.isNotEmpty) {
      align4();
      final codeOff = dataBaseOff + dataSection.length;
      final insnsUnits = <int>[
        for (final sIdx in spec.constStrIdxs) ...[0x001A, sIdx & 0xFFFF],
        for (final sIdx in spec.jumboStrIdxs) ...[
          0x001B,
          sIdx & 0xFFFF,
          (sIdx >> 16) & 0xFFFF,
        ],
        0x000E, // return-void
      ];
      // code_item header: registers_size, ins_size, outs_size, tries_size, debug_info_off, insns_size
      writeUint16(dataSection, 2);
      writeUint16(dataSection, 1);
      writeUint16(dataSection, 0);
      writeUint16(dataSection, 0);
      writeUint32(dataSection, 0);
      writeUint32(dataSection, insnsUnits.length);
      for (final u in insnsUnits) {
        writeUint16(dataSection, u);
      }

      final classDataOff = dataBaseOff + dataSection.length;
      classDataOffsets.add(classDataOff);
      writeUleb128(dataSection, 0); // static_fields_size
      writeUleb128(dataSection, 0); // instance_fields_size
      writeUleb128(dataSection, 1); // direct_methods_size
      writeUleb128(dataSection, 0); // virtual_methods_size
      writeUleb128(dataSection, 0); // method_idx_diff
      writeUleb128(dataSection, 1); // access_flags
      writeUleb128(dataSection, codeOff);
    } else {
      classDataOffsets.add(0);
    }
  }

  final fileSize = dataBaseOff + dataSection.length;
  final out = BytesBuilder();

  // Header (0x70 bytes)
  out.add(utf8.encode('dex\n035\x00')); // 0x00..0x07
  out.add(Uint8List(4 + 20)); // checksum + signature placeholders (0x08..0x1F)
  writeUint32(out, fileSize); // 0x20 file_size
  writeUint32(out, headerSize); // 0x24 header_size
  writeUint32(out, 0x12345678); // 0x28 endian_tag
  writeUint32(out, 0); // 0x2C link_size
  writeUint32(out, 0); // 0x30 link_off
  writeUint32(out, 0); // 0x34 map_off
  writeUint32(out, strings.length); // 0x38 string_ids_size
  writeUint32(out, strings.isEmpty ? 0 : stringIdsOff); // 0x3C string_ids_off
  writeUint32(out, types.length); // 0x40 type_ids_size
  writeUint32(out, types.isEmpty ? 0 : typeIdsOff); // 0x44 type_ids_off
  writeUint32(out, 0); // 0x48 proto_ids_size
  writeUint32(out, 0); // 0x4C proto_ids_off
  writeUint32(out, 0); // 0x50 field_ids_size
  writeUint32(out, 0); // 0x54 field_ids_off
  writeUint32(out, 0); // 0x58 method_ids_size
  writeUint32(out, 0); // 0x5C method_ids_off
  writeUint32(out, classSpecs.length); // 0x60 class_defs_size
  writeUint32(out, classSpecs.isEmpty ? 0 : classDefsOff); // 0x64 class_defs_off
  writeUint32(out, dataSection.length); // 0x68 data_size
  writeUint32(out, dataBaseOff); // 0x6C data_off

  for (final off in stringDataOffsets) {
    writeUint32(out, off);
  }
  for (final sIdx in types) {
    writeUint32(out, sIdx);
  }
  for (var i = 0; i < classSpecs.length; i++) {
    final spec = classSpecs[i];
    writeUint32(out, spec.classTypeIdx); // class_idx
    writeUint32(out, 1); // access_flags
    writeUint32(out, spec.superTypeIdx); // superclass_idx
    writeUint32(out, 0); // interfaces_off
    writeUint32(out, 0xFFFFFFFF); // source_file_idx
    writeUint32(out, 0); // annotations_off
    writeUint32(out, classDataOffsets[i]); // class_data_off
    writeUint32(out, staticValuesOffsets[i]); // static_values_off
  }
  out.add(dataSection.toBytes());
  return out.takeBytes();
}

Uint8List _buildSyntheticJar({
  required Uint8List dexBytes,
  Map<String, String> textAssets = const {},
}) {
  final archive = Archive()
    ..addFile(ArchiveFile('classes.dex', dexBytes.length, dexBytes));
  textAssets.forEach((path, content) {
    final encoded = utf8.encode(content);
    archive.addFile(ArchiveFile(path, encoded.length, encoded));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _shareUrl(String host, String path, {Map<String, String>? query}) =>
    Uri(scheme: 'https', host: host, path: path, queryParameters: query)
        .toString();

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    JarDexInspector.clearCache();
  });

  group('1. Bundled Virtual JS Modules & Bare ESM Imports (QuickJS E2E)', () {
    test(
      'executes ESM spider using assets://js/lib/* shims, remote-404 soft shims, and bare ESM imports',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';
        final requests = <String>[];

        server.listen((req) async {
          requests.add(req.uri.path);
          req.response.headers.contentType = ContentType.text;
          if (req.uri.path == '/js/all_shims.mjs') {
            req.response.write('''
import { load } from 'assets://js/lib/cheerio.js';
import CryptoJS from 'assets://js/lib/crypto-js.min.js';
import md5 from 'assets://js/lib/md5.js';
import jinja2 from 'assets://js/lib/jinja2.js';
import { gbkTool } from 'assets://js/lib/gbk.js';
import JSEncrypt from 'assets://js/lib/jsencrypt.js';
import URI from 'assets://js/lib/uri.min.js';
import dayjs from 'assets://js/lib/dayjs.min.js';
import _ from 'assets://js/lib/lodash.min.js';

export default {
  home() {
    const \$ = load('<div class="m"><span>QuickJS片单</span></div>');
    const title = \$('.m span').text().trim();
    const h = md5('marco');
    const c = CryptoJS.MD5('marco').toString();
    const rendered = jinja2.render('{{ label }}-{{ day }}', {
      label: title,
      day: dayjs('2026-05-01T00:00:00Z').format('YYYY-MM-DD'),
    });
    const enc = gbkTool().encode('测');
    const rsaReady = typeof new JSEncrypt().setPublicKey === 'function';
    const fullUrl = new URI('/play/1.m3u8').addQuery('k', 'v').absoluteTo('$origin/api/').toString();
    const uniqLen = _.uniq([1, 1, 2, 3]).length;
    return {
      class: [{ type_id: '1', type_name: '精选' }],
      list: [{
        vod_id: 'shim-1',
        vod_name: rendered,
        vod_remarks: (h === c && enc.length > 0 && rsaReady && uniqLen === 3) ? fullUrl : 'FAIL',
      }],
    };
  },
  detail(id) {
    return {
      list: [{
        vod_id: id,
        vod_name: 'QuickJS片单',
        vod_play_from: '默认',
        vod_play_url: '正片\\\$' + id,
      }],
    };
  },
  play(flag, id) {
    return { parse: 0, url: '$origin/media/' + id + '.m3u8' };
  },
};
''');
          } else if (req.uri.path == '/js/bare_esm.mjs') {
            req.response.write('''
import { load } from 'cheerio';
import CryptoJS from 'crypto-js';
import md5 from 'md5';
import jinja2 from 'jinja2';

export default {
  home() {
    const \$ = load('<b>BareOK</b>');
    const ok = md5('abc') === CryptoJS.MD5('abc').toString();
    return {
      list: [{
        vod_id: 'bare-1',
        vod_name: jinja2.render('{{ t }}:{{ ok }}', { t: \$('b').text(), ok }),
      }],
    };
  },
};
''');
          } else {
            // Deliberately 404 for /js/uri.min.js, /js/dayjs.min.js, /js/lodash.min.js
            // so CmsClient falls back to bundled lightweight shims.
            req.response.statusCode = 404;
            req.response.write('Not Found');
          }
          await req.response.close();
        });

        final client = CmsClient();
        final shimSite = CmsSite(
          key: 'js_shims',
          name: 'JS 虚拟模块',
          type: 3,
          api: '$origin/js/all_shims.mjs',
        );
        expect(shimSite.isJavaScriptSource, isTrue);
        expect(shimSite.supported, isTrue);

        final (cats, home) = await client.fetchHome(shimSite);
        expect(cats.single.name, '精选');
        expect(home.videos.single.title, 'QuickJS片单-2026-05-01');
        expect(home.videos.single.remarks, '$origin/play/1.m3u8?k=v');
        // Confirmed remote probes for soft-fallback libs happened and recovered from 404
        expect(requests, containsAll(['/js/uri.min.js', '/js/dayjs.min.js', '/js/lodash.min.js']));

        final detail = await client.fetchDetail(shimSite, home.videos.single);
        final played = await client.resolveEpisodeForPlayback(
          shimSite,
          detail.lines.single.episodes.single,
        );
        expect(played.url, '$origin/media/shim-1.m3u8');

        // Bare ESM imports (`cheerio`, `crypto-js`, `md5`, `jinja2`)
        final bareSite = CmsSite(
          key: 'bare_esm',
          name: 'Bare ESM',
          type: 3,
          api: '$origin/js/bare_esm.mjs',
        );
        final (_, bareHome) = await client.fetchHome(bareSite);
        expect(bareHome.videos.single.title, 'BareOK:true');

        // Negative contracts: CommonJS require('fs') and catvod:* remain blocked
        final badNode = CmsSite(
          key: 'bad_node',
          name: 'Bad Node',
          type: 3,
          api: 'csp_LocalScript.js',
          ext: jsonEncode({
            'script': "const fs = require('fs'); module.exports = { home() { return { list: [] }; } };",
            'origin': 'pkg://local/bad_node.js',
          }),
        );
        await expectLater(
          client.fetchHome(badNode),
          throwsA(predicate((e) => e.toString().contains('不支持的 Node 模块'))),
        );

        final badCatvod = CmsSite(
          key: 'bad_catvod',
          name: 'Bad CatVod',
          type: 3,
          api: 'csp_LocalScript.js',
          ext: jsonEncode({
            'script': "import x from 'catvod:unsupported'; export default { home() { return { list: [] }; } };",
            'origin': 'pkg://local/bad_catvod.js',
          }),
        );
        await expectLater(
          client.fetchHome(badCatvod),
          throwsA(predicate((e) => e.toString().contains('CatVod 宿主模块'))),
        );
      },
    );
  });

  group('2. Relative Script APIs, Broadened JS/DRPY Detection & DRPY Ext Variants', () {
    test('resolves relative api/ext script paths against origin and recognizes DRPY/JS variants', () {
      final cfg = CmsParser.parseConfig(
        jsonEncode({
          'sites': [
            {
              'key': 'drpy_rel_1',
              'name': '相对DRPY2',
              'type': 3,
              'api': './drpy_libs/drpy2.min.js',
              'ext': './js/demo.js',
            },
            {
              'key': 'drpy_rel_2',
              'name': '目录DRPY2',
              'type': 3,
              'api': 'lib/drpy2.min.js',
              'ext': 'js/demo.js?type=url&params=abc',
            },
            {
              'key': 'mjs_omitted_type',
              'name': '省略Type的MJS',
              'api': '../js/bar.mjs',
            },
            {
              'key': 'py_omitted_type',
              'name': '省略Type的PY',
              'api': './py/baz.py',
            },
            {
              'key': 'dollar_ext',
              'name': '带参数分隔符规则',
              'type': 3,
              'api': 'csp_DrpyHiker',
              'ext': './rules/movie.js\$extra=42',
            },
            {
              'key': 'open_js',
              'name': 'OpenJS站点',
              'type': 3,
              'api': 'csp_OpenJS',
              'ext': 'https://scripts.example.test/vod.js\$token=1',
            },
            {
              'key': 'type1_js',
              'name': 'Type1JS',
              'type': 1,
              'api': 'https://scripts.example.test/movie.js',
            },
          ],
        }),
        origin: 'https://hub.example.test/box/tv.json',
      );

      final s1 = cfg.sites.firstWhere((s) => s.key == 'drpy_rel_1');
      expect(s1.api, 'https://hub.example.test/box/drpy_libs/drpy2.min.js');
      expect(s1.ext, 'https://hub.example.test/box/js/demo.js');
      expect(s1.isJavaScriptSource, isTrue);
      expect(s1.supported, isTrue);

      final s2 = cfg.sites.firstWhere((s) => s.key == 'drpy_rel_2');
      expect(s2.api, 'https://hub.example.test/box/lib/drpy2.min.js');
      expect(s2.ext, 'https://hub.example.test/box/js/demo.js?type=url&params=abc');
      expect(s2.supported, isTrue);

      final s3 = cfg.sites.firstWhere((s) => s.key == 'mjs_omitted_type');
      expect(s3.type, 3);
      expect(s3.api, 'https://hub.example.test/js/bar.mjs');
      expect(s3.isJavaScriptSource, isTrue);
      expect(s3.supported, isTrue);

      final s4 = cfg.sites.firstWhere((s) => s.key == 'py_omitted_type');
      expect(s4.type, 3);
      expect(s4.api, 'https://hub.example.test/box/py/baz.py');
      expect(s4.isPythonSource, isTrue);
      expect(s4.supported, isTrue);

      final s5 = cfg.sites.firstWhere((s) => s.key == 'dollar_ext');
      expect(s5.isDrpySource, isTrue);
      expect(s5.ext, 'https://hub.example.test/box/rules/movie.js\$extra=42');
      expect(s5.supported, isTrue);

      final s6 = cfg.sites.firstWhere((s) => s.key == 'open_js');
      expect(s6.isJavaScriptSource, isTrue);
      expect(s6.supported, isTrue);

      final s7 = cfg.sites.firstWhere((s) => s.key == 'type1_js');
      expect(s7.isJavaScriptSource, isTrue);
      expect(s7.supported, isTrue);

      // Additional DRPY naming variants
      for (final api in const ['csp_Drpy', 'csp_Drpy2', 'csp_Drpy3', 'csp_DrpyS', 'csp_DrpyHiker', 'csp_DrpyJs', 'csp_Drpy2Guard']) {
        final site = CmsSite(key: api, name: api, type: 3, api: api, ext: 'https://rules.example.test/r.js');
        expect(site.isDrpySource, isTrue, reason: api);
        expect(site.supported, isTrue, reason: api);
      }
    });

    test(
      r'DRPY executes JSON rule wrapper, $-delimited ext, custom drpy loader, and QuickJS fallback E2E',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final directory = await Directory.systemTemp.createTemp('marco-drpy-deep-');
        final node = (await Process.run('node', ['-p', 'process.execPath']))
            .stdout
            .toString()
            .trim();
        final host = CatPawHost(
          directory: () async => directory,
          executable: node,
          bootstrap: '${Directory.current.path}/assets/catpaw/host.cjs',
        );
        addTearDown(() async {
          await host.close();
          await directory.delete(recursive: true);
        });

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        final ruleText = 'var rule = ${jsonEncode({
          'title': 'DRPY深度测试',
          'host': origin,
          'homeUrl': '/drpy/home',
          'url': '/drpy/cate/fyclass?pg=fypage',
          'class_name': '电影',
          'class_url': '1',
          'searchable': 2,
          'double': false,
          '推荐': '.card;h4&&Text;img&&src;.note&&Text;a&&href',
          '一级': '.card;h4&&Text;img&&src;.note&&Text;a&&href',
          'searchUrl': '/drpy/search?wd=**',
          '搜索': '*',
          '二级': 'js:VOD=JSON.parse(request(input));',
          'play_parse': true,
          'lazy': 'js:input=JSON.parse(request(input));',
        })};';

        server.listen((req) async {
          final p = req.uri.path;
          req.response.headers.contentType = ContentType.text;
          if (p == '/rules/film.js') {
            req.response.write(ruleText);
          } else if (p == '/libs/drpy_custom.min.js') {
            req.response.write('// synthetic drpy loader stub');
          } else if (p == '/libs/opaque_loader.js') {
            // Fails QuickJS (no spider export) -> falls back to DRPY because ext is a DRPY rule URL.
            req.response.write('function helperOnly() { return 1; }');
          } else if (p == '/drpy/detail/9') {
            req.response.write(jsonEncode({
              'vod_id': '$origin/drpy/detail/9',
              'vod_name': '深海谜案',
              'vod_play_from': '蓝光',
              'vod_play_url': '第1集\$$origin/drpy/play/9',
            }));
          } else if (p == '/drpy/play/9') {
            req.response.write(jsonEncode({
              'parse': 0,
              'url': '$origin/stream/deep9.m3u8',
            }));
          } else {
            req.response.write(
              '<div class="card"><a href="/drpy/detail/9"><h4>深海谜案</h4><img src="/p.jpg"><span class="note">HD</span></a></div>',
            );
          }
          await req.response.close();
        });

        final client = CmsClient(scriptHost: host);
        final sites = [
          CmsSite(
            key: 'drpy_json_wrap',
            name: 'JSON包装DRPY',
            type: 3,
            api: 'csp_Drpy',
            ext: jsonEncode({'rule': '$origin/rules/film.js'}),
          ),
          CmsSite(
            key: 'drpy_dollar',
            name: '参数后缀DRPY',
            type: 3,
            api: 'csp_Drpy3',
            ext: '$origin/rules/film.js\$customToken=xyz',
          ),
          CmsSite(
            key: 'drpy_loader_custom',
            name: '自定义DRPY加载器',
            type: 3,
            api: '$origin/libs/drpy_custom.min.js',
            ext: '$origin/rules/film.js',
          ),
          CmsSite(
            key: 'drpy_fallback_loader',
            name: 'QuickJS回退DRPY',
            type: 3,
            api: '$origin/libs/opaque_loader.js',
            ext: '$origin/rules/film.js',
          ),
        ];

        for (final site in sites) {
          expect(site.supported, isTrue, reason: site.key);
          final (cats, home) = await client.fetchHome(site);
          expect(cats.single.name, '电影', reason: site.key);
          expect(home.videos.single.title, '深海谜案', reason: site.key);
          final detail = await client.fetchDetail(site, home.videos.single);
          final played = await client.resolveEpisodeForPlayback(
            site,
            detail.lines.single.episodes.single,
          );
          expect(played.url, '$origin/stream/deep9.m3u8', reason: site.key);
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });

  group('3. Pure-Dart Read-Only JarDexInspector & Loopback JAR Spider E2E', () {
    test('enforces strict blocked/sentinel invariants in canInspectJarSite', () {
      const validJar = 'https://hub.example.test/spider.jar;md5;0123456789abcdef0123456789abcdef';
      for (final blocked in const [
        'csp_SixV',
        'csp_P2P',
        'csp_Music',
        'csp_MusicGuard',
        'csp_AiDjGuard',
        'csp_SportAiCustomSo',
        'csp_ManjuAiDemo',
        'csp_Pansou',
        'csp_UnknownGuard',
        'csp_UnportedV9',
        'csp_CustomAndroidOnlyDex',
        'csp_TestPending',
        'csp_Dm84Guard/extra',
        'csp_XBPQ',
      ]) {
        final s = CmsSite(key: blocked, name: blocked, type: 3, api: blocked, jar: validJar);
        expect(JarDexInspector.canInspectJarSite(s), isFalse, reason: blocked);
      }

      // Non-HTTP jar reference or wrong type rejected
      expect(
        JarDexInspector.canInspectJarSite(
          const CmsSite(key: 'rel', name: 'rel', type: 3, api: 'csp_CustomCinema', jar: './local.jar'),
        ),
        isFalse,
      );
      expect(
        JarDexInspector.canInspectJarSite(
          const CmsSite(key: 't1', name: 't1', type: 1, api: 'csp_CustomCinema', jar: validJar),
        ),
        isFalse,
      );

      // Eligible custom JAR spider passes
      const custom = CmsSite(
        key: 'cinema',
        name: '自研影院',
        type: 3,
        api: 'csp_CustomCinema',
        spider: validJar,
      );
      expect(JarDexInspector.canInspectJarSite(custom), isTrue);
      expect(custom.supported, isTrue);
      expect(custom.capabilityStatus, CmsSite.statusOk);
    });

    test(
      'inspects DEX const-string, const-string/jumbo, static_values, ZIP assets and runs E2E over 127.0.0.1',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        final dexBytes = _buildSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/CustomCinema;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: ['$origin/cinema/'],
            jumboStrings: const [],
          ),
          (
            descriptor: 'Lcom/github/catvod/spider/StaticPan4K;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: ['$origin/pan4k/'],
            constStrings: const [],
            jumboStrings: const [],
          ),
          (
            descriptor: 'Lcom/github/catvod/spider/AppBox;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: const [],
            jumboStrings: ['$origin/appbox/api.php/app/'],
          ),
          (
            descriptor: 'Lcom/github/catvod/spider/OpaqueJniSpider;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const ['native_lib_only'],
            constStrings: const ['no_endpoint_here'],
            jumboStrings: const [],
          ),
        ]);

        final jarBytes = _buildSyntheticJar(
          dexBytes: dexBytes,
          textAssets: {
            'assets/AssetXbpq.json': jsonEncode({
              '主页url': '$origin/xbpq/home',
              '分类': '电影\$1#剧集\$2',
              '分类url': '$origin/xbpq/cate/{cateId}-{catePg}.html',
              '搜索url': '$origin/xbpq/search?wd={wd}',
              '数组': '<li class="v">&&</li>',
              '标题': 'title="&&"',
              '链接': 'href="&&"',
              '图片': 'data-src="&&"',
              '线路数组': '<div class="line-tab">&&</div>',
              '线路标题': '>&&<',
              '播放数组': '<div class="ep-box">&&</div>',
              '播放列表': '<a&&</a>',
              '播放标题': '>&&',
              '播放链接': 'href="&&"',
            }),
          },
        );
        final jarMd5 = md5.convert(jarBytes).toString();
        var jarDownloads = 0;

        server.listen((req) async {
          final p = req.uri.path;
          if (p == '/jars/master.jar') {
            jarDownloads++;
            req.response.headers.contentType = ContentType.binary;
            req.response.add(jarBytes);
          } else if (p == '/cinema/' || p.startsWith('/cinema/vodsearch/')) {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <nav><a href="/cinema/vodtype/1.html">热映电影</a></nav>
                <a href="/cinema/voddetail/42.html" title="星际穿越">
                  <img data-src="/img/42.jpg" />
                </a>
              </body></html>
            ''');
          } else if (p == '/cinema/voddetail/42.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <div class="module-play-list">
                  <a href="/cinema/vodplay/42-1-1.html">HD正片</a>
                </div>
                <div class="module-downlist">
                  <div class="module-row-info">
                    <a data-clipboard-text="${_shareUrl('115.com', '/s/sw42')} 提取码: ab12">4K原盘</a>
                  </div>
                </div>
              </body></html>
            ''');
          } else if (p == '/cinema/vodplay/42-1-1.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script>var player_aaaa={"encrypt":0,"url":"$origin/media/cinema42.m3u8"};</script>',
            );
          } else if (p == '/pan4k/') {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <div class="module-item">
                  <div class="module-item-pic">
                    <a href="/pan4k/voddetail/88.html" title="奥本海默4K"></a>
                    <img data-src="/img/88.jpg">
                  </div>
                  <div class="module-item-text">4K</div>
                </div>
              </body></html>
            ''');
          } else if (p == '/pan4k/voddetail/88.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <h1>奥本海默4K</h1>
                <div class="module-downlist">
                  <div class="module-row-info">
                    <a data-clipboard-text="${_shareUrl('115.com', '/s/sw88')} 提取码: cd34">4K蓝光</a>
                  </div>
                </div>
              </body></html>
            ''');
          } else if (p == '/appbox/api.php/app/nav') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'list': [
                {'type_id': 1, 'type_name': 'App电影'},
              ],
            }));
          } else if (p == '/appbox/api.php/app/video' ||
              p == '/appbox/api.php/app/search') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'list': [
                {'vod_id': 'ab-7', 'vod_name': 'App测试片'},
              ],
            }));
          } else if (p == '/appbox/api.php/app/video_detail') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'data': {
                'vod_id': 'ab-7',
                'vod_name': 'App测试片',
                'vod_play_from': '极速线',
                'vod_play_url': '正片\$$origin/media/appbox7.m3u8',
              },
            }));
          } else if (p == '/xbpq/home' || p == '/xbpq/search') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<ul><li class="v"><a href="/xbpq/detail/5.html" title="规则测试片"><img data-src="/img/5.jpg"></a></li></ul>',
            );
          } else if (p == '/xbpq/detail/5.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<div class="line-tab">超清</div><div class="ep-box"><a href="/xbpq/play/5-1.html">第1集</a></div>',
            );
          } else if (p == '/xbpq/play/5-1.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script>var player_aaaa={"encrypt":0,"url":"$origin/media/xbpq5.m3u8"};</script>',
            );
          } else {
            req.response.statusCode = 404;
            req.response.write('Not Found');
          }
          await req.response.close();
        });

        final spiderRef = '$origin/jars/master.jar;md5;$jarMd5';
        final client = CmsClient();

        // A. DEX const-string -> HTML VOD + 115 share line + player_aaaa playback
        final cinemaSite = CmsSite(
          key: 'jar_cinema',
          name: '影院JAR',
          type: 3,
          api: 'csp_CustomCinema',
          spider: spiderRef,
        );
        final (cCats, cHome) = await client.fetchHome(cinemaSite);
        expect(cCats.single.name, '热映电影');
        expect(cHome.videos.single.title, '星际穿越');
        final cDetail = await client.fetchDetail(cinemaSite, cHome.videos.single);
        expect(cDetail.lines.length, 2);
        expect(cDetail.lines[1].name, '4K 网盘 · 115网盘');
        final cPlay = await client.resolveEpisodeForPlayback(
          cinemaSite,
          cDetail.lines.first.episodes.single,
        );
        expect(cPlay.url, '$origin/media/cinema42.m3u8');

        // B. DEX static_values -> WoggNetdiskAdapter 4K share line
        final panSite = CmsSite(
          key: 'jar_pan',
          name: '静态网盘4K',
          type: 3,
          api: 'csp_StaticPan4K',
          spider: spiderRef,
        );
        final (_, pHome) = await client.fetchHome(panSite);
        expect(pHome.videos.single.title, '奥本海默4K');
        final pDetail = await client.fetchDetail(panSite, pHome.videos.single);
        expect(pDetail.lines.single.name, '4K 网盘 · 115网盘');
        expect(pDetail.lines.single.episodes.single.url, contains('pwd=cd34'));

        // C. DEX const-string/jumbo -> AppV2 JSON API
        final appSite = CmsSite(
          key: 'jar_app',
          name: 'AppBox',
          type: 3,
          api: 'csp_AppBox',
          spider: spiderRef,
        );
        final (aCats, aHome) = await client.fetchHome(appSite);
        expect(aCats.single.name, 'App电影');
        expect(aHome.videos.single.title, 'App测试片');
        final aDetail = await client.fetchDetail(appSite, aHome.videos.single);
        expect(aDetail.lines.single.episodes.single.url, '$origin/media/appbox7.m3u8');

        // D. ZIP assets/AssetXbpq.json -> XBPQ full cycle
        final assetXbpqSite = CmsSite(
          key: 'jar_xbpq',
          name: '内嵌XBPQ',
          type: 3,
          api: 'csp_AssetXbpq',
          spider: spiderRef,
        );
        final (xCats, xHome) = await client.fetchHome(assetXbpqSite);
        expect(xCats.map((c) => c.name).toList(), ['电影', '剧集']);
        expect(xHome.videos.single.title, '规则测试片');
        final xDetail = await client.fetchDetail(assetXbpqSite, xHome.videos.single);
        final xPlay = await client.resolveEpisodeForPlayback(
          assetXbpqSite,
          xDetail.lines.single.episodes.single,
        );
        expect(xPlay.url, '$origin/media/xbpq5.m3u8');

        // E. Opaque JNI-only spider fails gracefully with actionable guidance
        final opaqueSite = CmsSite(
          key: 'jar_opaque',
          name: '纯JNI插件',
          type: 3,
          api: 'csp_OpaqueJniSpider',
          spider: spiderRef,
        );
        await expectLater(
          client.fetchHome(opaqueSite),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('蜘蛛扩展与网关'),
            ),
          ),
        );

        // Shared JAR is inspected cleanly with MD5 mismatch rejected before use
        expect(jarDownloads, greaterThanOrEqualTo(1));
        final badMd5Site = cinemaSite.copyWith(
          spider: '$origin/jars/master.jar;md5;${'0' * 32}',
        );
        JarDexInspector.clearCache();
        await expectLater(client.fetchHome(badMd5Site), throwsFormatException);
      },
    );

    test(
      'handles fake-PNG-prefixed JARs, Base64 DEX URLs, embedded DRPY JS assets, and malformed/oversized inputs safely',
      () {
        final b64Url = base64Encode(utf8.encode('https://b64-dex.example.test/api/'));
        final dexBytes = _buildSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/EncodedOrigin;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: [b64Url],
            jumboStrings: const [],
          ),
        ]);
        final rawJar = _buildSyntheticJar(
          dexBytes: dexBytes,
          textAssets: {
            'assets/AssetDrpy.js':
                'var rule = { title: "内嵌DRPY", host: "https://drpy-asset.example.test" };',
          },
        );
        // Prepend a synthetic PNG header before `PK\x03\x04` (common in TVBox `jar.png`).
        final pngPrefixedJar = Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          ...List<int>.filled(24, 0x20),
          ...rawJar,
        ]);

        final b64Res = JarDexInspector.inspectJarBytes(
          pngPrefixedJar,
          spiderApi: 'csp_EncodedOrigin',
          jarUrl: 'https://hub.example.test/jar.png',
        );
        expect(b64Res.kind, JarSpiderKind.httpOrigin);
        expect(b64Res.extractedUrls, ['https://b64-dex.example.test/api/']);

        final drpyAssetRes = JarDexInspector.inspectJarBytes(
          pngPrefixedJar,
          spiderApi: 'csp_AssetDrpyGuard',
          jarUrl: 'https://hub.example.test/jar.png',
        );
        expect(drpyAssetRes.kind, JarSpiderKind.drpyRule);
        expect(drpyAssetRes.embeddedRule, contains('内嵌DRPY'));

        // Malformed / non-ZIP bytes safely return empty without throwing
        final malformed = JarDexInspector.inspectJarBytes(
          Uint8List.fromList(utf8.encode('not-a-zip-or-dex')),
          spiderApi: 'csp_CustomCinema',
        );
        expect(malformed.hasActionablePayload, isFalse);

        // Oversized (> 16 MB) or empty payloads throw FormatException
        expect(
          () => JarDexInspector.inspectJarBytes(
            Uint8List(0),
            spiderApi: 'csp_CustomCinema',
          ),
          throwsFormatException,
        );
        expect(
          () => JarDexInspector.inspectJarBytes(
            Uint8List(JarDexInspector.maxJarBytes + 1),
            spiderApi: 'csp_CustomCinema',
          ),
          throwsFormatException,
        );
      },
    );
  });

  group('4. Adaptive HTTP CSP Engine & Community Guard Aliases', () {
    test('maps all 30 community Guard aliases and broadened App/MacCMS APIs cleanly', () {
      const jar = 'https://hub.example.test/community.jar';
      const communityAliases = [
        'csp_Czzy',
        'csp_CzzyGuard',
        'csp_Czspp',
        'csp_Cz01',
        'csp_ChangZhang',
        'csp_Guazi',
        'csp_Wencai',
        'csp_Nuomi',
        'csp_Nmys',
        'csp_Haimian',
        'csp_Bite',
        'csp_Libo',
        'csp_Rebo',
        'csp_Fengyun',
        'csp_Jianpian',
        'csp_Juxiafan',
        'csp_Duboku',
        'csp_Ikanbot',
        'csp_HanXiaoQuan',
        'csp_Bobo',
        'csp_Modu',
        'csp_Qimiao',
        'csp_Haokan',
        'csp_WexWogg',
        'csp_WexMuou',
        'csp_WexLabi',
        'csp_WexDuoduo',
        'csp_WexZhizhen',
        'csp_WexShandian',
        'csp_WexHuban',
        'csp_WexXiaopan',
      ];
      for (final api in communityAliases) {
        final site = CmsSite(key: api, name: api, type: 3, api: api, jar: jar);
        expect(CspBridge.guardAdapterFor(site), isNotNull, reason: api);
        expect(site.supported, isTrue, reason: api);
      }

      for (final appApi in const [
        'csp_AppLY',
        'csp_AppVod',
        'csp_MacCms',
        'csp_CmsV2',
        'csp_VodHub',
        'csp_Apple',
      ]) {
        final site = CmsSite(
          key: appApi,
          name: appApi,
          type: 3,
          api: appApi,
          ext: 'https://app.example.test/api.php/provide/vod',
        );
        expect(CspRuleEngines.isAppApiSite(site), isTrue, reason: appApi);
        expect(site.supported, isTrue, reason: appApi);
      }
    });

    test(
      'adaptive HTTP CSP engine dynamically dispatches remote JSON XBPQ rules, T4 JSON, and HTML VOD E2E',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        server.listen((req) async {
          final p = req.uri.path;
          if (p == '/rules/adaptive_xbpq.json') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              '主页url': '$origin/ax/home',
              '分类': '国产剧\$1',
              '分类url': '$origin/ax/cate/{cateId}-{catePg}.html',
              '搜索url': '$origin/ax/search?wd={wd}',
              '数组': '<article>&&</article>',
              '标题': 'title="&&"',
              '链接': 'href="&&"',
              '线路数组': '<h5 class="ln">&&</h5>',
              '线路标题': '>&&<',
              '播放数组': '<div class="pl">&&</div>',
              '播放列表': '<a&&</a>',
              '播放标题': '>&&',
              '播放链接': 'href="&&"',
            }));
          } else if (p == '/ax/home' || p == '/ax/search') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<article><a href="/ax/detail/11.html" title="自适应规则剧"></a></article>',
            );
          } else if (p == '/ax/detail/11.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<h5 class="ln">极速专线</h5><div class="pl"><a href="/ax/play/11-1.html">第01集</a></div>',
            );
          } else if (p == '/ax/play/11-1.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script>var player_aaaa={"encrypt":0,"url":"$origin/stream/ax11.m3u8"};</script>',
            );
          } else if (p == '/t4adaptive/vod') {
            req.response.headers.contentType = ContentType.json;
            final q = req.uri.queryParameters;
            if (q.containsKey('play')) {
              req.response.write(jsonEncode({'parse': 0, 'url': '$origin/stream/t4ad.m3u8'}));
            } else if (q['ac'] == 'detail' && q['ids'] == 't99') {
              req.response.write(jsonEncode({
                'list': [
                  {
                    'vod_id': 't99',
                    'vod_name': '自适应T4影片',
                    'vod_play_from': 'T4线',
                    'vod_play_url': '正片\$opaque_t99',
                  },
                ],
              }));
            } else {
              req.response.write(jsonEncode({
                'class': [
                  {'type_id': '1', 'type_name': '全部'},
                ],
                'list': [
                  {'vod_id': 't99', 'vod_name': '自适应T4影片'},
                ],
              }));
            }
          } else if (p == '/htmlvod/') {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <a href="/htmlvod/vodtype/2.html">科幻片</a>
                <a href="/htmlvod/vod/detail/303.html" title="银翼杀手2049">
                  <img data-original="/img/303.jpg" />
                </a>
              </body></html>
            ''');
          } else if (p == '/htmlvod/vod/detail/303.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write('''
              <html><body>
                <div class="hl-plays-list"><a href="/htmlvod/vodplay/303-1.html">国语4K</a></div>
              </body></html>
            ''');
          } else if (p == '/htmlvod/vodplay/303-1.html') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script>var player_data={"encrypt":0,"url":"$origin/stream/br2049.m3u8"};</script>',
            );
          } else {
            req.response.statusCode = 404;
            req.response.write('Not Found');
          }
          await req.response.close();
        });

        final client = CmsClient();

        // 1. Remote JSON XBPQ rule via arbitrary csp_* site (no JAR)
        final remoteJsonSite = CmsSite(
          key: 'ad_xbpq',
          name: '任意自适应规则',
          type: 3,
          api: 'csp_CommunityCustomRule',
          ext: '$origin/rules/adaptive_xbpq.json',
        );
        expect(CspRuleEngines.isAdaptiveHttpCspSite(remoteJsonSite), isTrue);
        expect(remoteJsonSite.supported, isTrue);
        final (axCats, axHome) = await client.fetchHome(remoteJsonSite);
        expect(axCats.single.name, '国产剧');
        expect(axHome.videos.single.title, '自适应规则剧');
        final axDetail = await client.fetchDetail(remoteJsonSite, axHome.videos.single);
        final axPlay = await client.resolveEpisodeForPlayback(
          remoteJsonSite,
          axDetail.lines.single.episodes.single,
        );
        expect(axPlay.url, '$origin/stream/ax11.m3u8');

        // 2. Adaptive T4 JSON API via arbitrary csp_* site
        final t4Site = CmsSite(
          key: 'ad_t4',
          name: '任意自适应T4',
          type: 3,
          api: 'csp_CommunityT4Node',
          ext: '$origin/t4adaptive/vod',
        );
        expect(t4Site.supported, isTrue);
        final (_, t4Home) = await client.fetchHome(t4Site);
        expect(t4Home.videos.single.title, '自适应T4影片');
        final t4Detail = await client.fetchDetail(t4Site, t4Home.videos.single);
        final t4Play = await client.resolveEpisodeForPlayback(
          t4Site,
          t4Detail.lines.single.episodes.single,
        );
        expect(t4Play.url, '$origin/stream/t4ad.m3u8');

        // 3. Adaptive HTML VOD via JSON siteUrl
        final htmlSite = CmsSite(
          key: 'ad_html',
          name: '任意自适应HTML',
          type: 3,
          api: 'csp_CommunityHtmlVod',
          ext: jsonEncode({'siteUrl': '$origin/htmlvod/'}),
        );
        expect(htmlSite.supported, isTrue);
        final (hCats, hHome) = await client.fetchHome(htmlSite);
        expect(hCats.single.name, '科幻片');
        expect(hHome.videos.single.title, '银翼杀手2049');
        final hDetail = await client.fetchDetail(htmlSite, hHome.videos.single);
        final hPlay = await client.resolveEpisodeForPlayback(
          htmlSite,
          hDetail.lines.single.episodes.single,
        );
        expect(hPlay.url, '$origin/stream/br2049.m3u8');
      },
    );
  });
}
