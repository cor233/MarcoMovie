import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marco_movie/core/catpaw_crypto.dart';
import 'package:marco_movie/core/catpaw_host.dart';
import 'package:marco_movie/core/cms_client.dart';
import 'package:marco_movie/core/jar_dex_inspector.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/core/wogg_netdisk_adapter.dart';

/// Builds a spec-compliant Android DEX 035 binary supporting:
/// - `static_values`, `const-string`, `const-string/jumbo`
/// - `fill-array-data` (`0x26` -> `0x0300`) `byte[]` and `short[]` payloads
/// - Companion class type references via `type_ids` & `field_ids` (`merge/*`)
Uint8List _buildRichSyntheticDex(
  List<({
    String descriptor,
    String superDescriptor,
    List<String> staticStrings,
    List<String> constStrings,
    List<String> referencedTypeDescriptors,
    List<Uint8List> fillByteArrays,
    List<List<int>> fillShortArrays,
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

  // Track static fields so `field_ids` links class -> companion type descriptor
  final fieldSpecs = <({int classTypeIdx, int fieldTypeIdx, int nameStrIdx})>[];
  final classSpecs = <({
    int classTypeIdx,
    int superTypeIdx,
    List<int> staticStrIdxs,
    List<int> constStrIdxs,
    List<int> fieldIdxs,
    List<Uint8List> fillByteArrays,
    List<List<int>> fillShortArrays,
  })>[];

  for (final c in classes) {
    final classTypeIdx = internType(c.descriptor);
    final superTypeIdx = internType(c.superDescriptor);
    final fIdxs = <int>[];
    for (var i = 0; i < c.referencedTypeDescriptors.length; i++) {
      final refTypeIdx = internType(c.referencedTypeDescriptors[i]);
      final fNameIdx = intern('helper_$i');
      fieldSpecs.add((
        classTypeIdx: classTypeIdx,
        fieldTypeIdx: refTypeIdx,
        nameStrIdx: fNameIdx,
      ));
      fIdxs.add(fieldSpecs.length - 1);
    }
    classSpecs.add((
      classTypeIdx: classTypeIdx,
      superTypeIdx: superTypeIdx,
      staticStrIdxs: [for (final s in c.staticStrings) intern(s)],
      constStrIdxs: [for (final s in c.constStrings) intern(s)],
      fieldIdxs: fIdxs,
      fillByteArrays: c.fillByteArrays,
      fillShortArrays: c.fillShortArrays,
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
  final fieldIdsOff = typeIdsOff + types.length * 4;
  final classDefsOff = fieldIdsOff + fieldSpecs.length * 8;
  final dataBaseOff = classDefsOff + classSpecs.length * 32;

  final dataSection = BytesBuilder();
  void align4() {
    while ((dataBaseOff + dataSection.length) % 4 != 0) {
      dataSection.addByte(0);
    }
  }

  final stringDataOffsets = <int>[];
  for (final s in strings) {
    stringDataOffsets.add(dataBaseOff + dataSection.length);
    final utf8Bytes = utf8.encode(s);
    writeUleb128(dataSection, s.length);
    dataSection.add(utf8Bytes);
    dataSection.addByte(0);
  }

  final classDataOffsets = <int>[];
  final staticValuesOffsets = <int>[];

  for (final spec in classSpecs) {
    if (spec.staticStrIdxs.isNotEmpty) {
      staticValuesOffsets.add(dataBaseOff + dataSection.length);
      writeUleb128(dataSection, spec.staticStrIdxs.length);
      for (final sIdx in spec.staticStrIdxs) {
        dataSection.addByte(0x77); // VALUE_STRING, 4 bytes
        writeUint32(dataSection, sIdx);
      }
    } else {
      staticValuesOffsets.add(0);
    }

    final hasCode = spec.constStrIdxs.isNotEmpty ||
        spec.fillByteArrays.isNotEmpty ||
        spec.fillShortArrays.isNotEmpty;
    if (hasCode || spec.fieldIdxs.isNotEmpty) {
      var codeOff = 0;
      if (hasCode) {
        align4();
        codeOff = dataBaseOff + dataSection.length;
        final insns = <int>[];
        for (final sIdx in spec.constStrIdxs) {
          insns.add(0x001A); // const-string v0, sIdx
          insns.add(sIdx & 0xFFFF);
        }
        // Emit fill-array-data placeholders, then return-void, then payloads
        final fillFixups = <({int insnPos, Uint8List payloadBytes, int elemWidth, int elemCount})>[];
        for (final bytes in spec.fillByteArrays) {
          final pos = insns.length;
          insns.add(0x0026); // fill-array-data v0, +offset
          insns.add(0);
          insns.add(0);
          fillFixups.add((
            insnPos: pos,
            payloadBytes: bytes,
            elemWidth: 1,
            elemCount: bytes.length,
          ));
        }
        for (final shorts in spec.fillShortArrays) {
          final pos = insns.length;
          insns.add(0x0026); // fill-array-data v0, +offset
          insns.add(0);
          insns.add(0);
          final bb = BytesBuilder();
          for (final sh in shorts) {
            writeUint16(bb, sh);
          }
          fillFixups.add((
            insnPos: pos,
            payloadBytes: bb.takeBytes(),
            elemWidth: 2,
            elemCount: shorts.length,
          ));
        }
        insns.add(0x000E); // return-void
        for (final fx in fillFixups) {
          if (insns.length.isOdd) insns.add(0x0000); // nop align to 32-bit
          final payloadUnitPos = insns.length;
          final rel = payloadUnitPos - fx.insnPos;
          insns[fx.insnPos + 1] = rel & 0xFFFF;
          insns[fx.insnPos + 2] = (rel >> 16) & 0xFFFF;
          insns.add(0x0300); // fill-array-data-payload ident
          insns.add(fx.elemWidth);
          insns.add(fx.elemCount & 0xFFFF);
          insns.add((fx.elemCount >> 16) & 0xFFFF);
          final paddedLen = (fx.payloadBytes.length + 1) & ~1;
          for (var i = 0; i < paddedLen; i += 2) {
            final lo = fx.payloadBytes[i];
            final hi = i + 1 < fx.payloadBytes.length ? fx.payloadBytes[i + 1] : 0;
            insns.add(lo | (hi << 8));
          }
        }
        writeUint16(dataSection, 4); // registers_size
        writeUint16(dataSection, 1); // ins_size
        writeUint16(dataSection, 0); // outs_size
        writeUint16(dataSection, 0); // tries_size
        writeUint32(dataSection, 0); // debug_info_off
        writeUint32(dataSection, insns.length);
        for (final u in insns) {
          writeUint16(dataSection, u);
        }
      }

      final classDataOff = dataBaseOff + dataSection.length;
      classDataOffsets.add(classDataOff);
      writeUleb128(dataSection, spec.fieldIdxs.length); // static_fields_size
      writeUleb128(dataSection, 0); // instance_fields_size
      writeUleb128(dataSection, hasCode ? 1 : 0); // direct_methods_size
      writeUleb128(dataSection, 0); // virtual_methods_size
      var prevF = 0;
      for (final fIdx in spec.fieldIdxs) {
        writeUleb128(dataSection, fIdx - prevF);
        writeUleb128(dataSection, 0x0009); // public static
        prevF = fIdx;
      }
      if (hasCode) {
        writeUleb128(dataSection, 0); // method_idx_diff
        writeUleb128(dataSection, 1); // access_flags
        writeUleb128(dataSection, codeOff);
      }
    } else {
      classDataOffsets.add(0);
    }
  }

  final fileSize = dataBaseOff + dataSection.length;
  final out = BytesBuilder();
  out.add(utf8.encode('dex\n035\x00'));
  out.add(Uint8List(4 + 20));
  writeUint32(out, fileSize);
  writeUint32(out, headerSize);
  writeUint32(out, 0x12345678);
  writeUint32(out, 0); // link_size
  writeUint32(out, 0); // link_off
  writeUint32(out, 0); // map_off
  writeUint32(out, strings.length);
  writeUint32(out, strings.isEmpty ? 0 : stringIdsOff);
  writeUint32(out, types.length);
  writeUint32(out, types.isEmpty ? 0 : typeIdsOff);
  writeUint32(out, 0); // proto_ids_size
  writeUint32(out, 0); // proto_ids_off
  writeUint32(out, fieldSpecs.length);
  writeUint32(out, fieldSpecs.isEmpty ? 0 : fieldIdsOff);
  writeUint32(out, 0); // method_ids_size
  writeUint32(out, 0); // method_ids_off
  writeUint32(out, classSpecs.length);
  writeUint32(out, classSpecs.isEmpty ? 0 : classDefsOff);
  writeUint32(out, dataSection.length);
  writeUint32(out, dataBaseOff);

  for (final off in stringDataOffsets) {
    writeUint32(out, off);
  }
  for (final sIdx in types) {
    writeUint32(out, sIdx);
  }
  for (final f in fieldSpecs) {
    writeUint16(out, f.classTypeIdx);
    writeUint16(out, f.fieldTypeIdx);
    writeUint32(out, f.nameStrIdx);
  }
  for (var i = 0; i < classSpecs.length; i++) {
    final spec = classSpecs[i];
    writeUint32(out, spec.classTypeIdx);
    writeUint32(out, 1);
    writeUint32(out, spec.superTypeIdx);
    writeUint32(out, 0);
    writeUint32(out, 0xFFFFFFFF);
    writeUint32(out, 0);
    writeUint32(out, classDataOffsets[i]);
    writeUint32(out, staticValuesOffsets[i]);
  }
  out.add(dataSection.toBytes());
  return out.takeBytes();
}

/// Applies the symmetric FTY/Wex `.guard` byte transform (`1,2,5,6 -> b ^ 7`).
Uint8List _wrapGuardXor(Uint8List raw) => JarDexInspector.unwrapGuardXor(raw);

Uint8List _zipFiles(Map<String, Uint8List> files) {
  final archive = Archive();
  files.forEach((name, data) {
    archive.addFile(ArchiveFile(name, data.length, data));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _RejectingGuardHost extends CatPawHost {
  final String failureCode;
  int bootstrapCalls = 0;

  _RejectingGuardHost({this.failureCode = 'guard_artifact_unsupported'})
      : super(useEmbeddedRuntime: true);

  @override
  Future<Map<String, dynamic>> bootstrapGuard(
    List<int> bytes, {
    String adapter = 'dm84-v1',
    String? extension,
    Completer<void>? cancellation,
  }) async {
    bootstrapCalls++;
    throw GuardBootstrapException(failureCode, '上游插件已更新，需回退解析');
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    JarDexInspector.clearCache();
  });

  group('1. .guard XOR Unwrapping, Multi-DEX, fill-array-data & merge/ Companion BFS', () {
    test(
      'unwraps assets/ftyshinidie.guard, follows merge/ companion across classes2.dex, decodes XOR byte[] + UTF-16LE short[] + AES-256 keys',
      () {
        const xorKey = 0x5A;
        final xorUrlBytes = Uint8List.fromList(
          utf8.encode('https://qiji-guard.example.test').map((b) => b ^ xorKey).toList(),
        );
        final shortPoolUrl = 'https://pool-guard.example.test/domains.txt'.codeUnits;

        final stubOuterDex = _buildRichSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/StubOnly;',
            superDescriptor: 'Ljava/lang/Object;',
            staticStrings: const ['stub'],
            constStrings: const [],
            referencedTypeDescriptors: const [],
            fillByteArrays: const [],
            fillShortArrays: const [],
          ),
        ]);

        final innerDex1 = _buildRichSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/AppV6;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: const ['/api.php/qijiappapi.index/initV119'],
            referencedTypeDescriptors: const [
              'Lcom/github/catvod/spider/merge/A/x;',
            ],
            fillByteArrays: const [],
            fillShortArrays: const [],
          ),
        ]);

        final innerDex2 = _buildRichSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/merge/A/x;',
            superDescriptor: 'Ljava/lang/Object;',
            staticStrings: const [],
            constStrings: const [
              'AES/CBC/PKCS5Padding',
              '0123456789abcdef0123456789abcdef',
              'fedcba9876543210',
            ],
            referencedTypeDescriptors: const [],
            fillByteArrays: [xorUrlBytes],
            fillShortArrays: [shortPoolUrl],
          ),
        ]);

        final innerGuardZip = _zipFiles({
          'classes.dex': innerDex1,
          'classes2.dex': innerDex2,
        });
        final outerJar = _zipFiles({
          'classes.dex': stubOuterDex,
          'assets/ftyshinidie.guard': _wrapGuardXor(innerGuardZip),
        });

        final res = JarDexInspector.inspectJarBytes(
          outerJar,
          spiderApi: 'csp_AppV6',
          jarUrl: 'https://hub.example.test/fty.jar',
        );

        expect(res.hasActionablePayload, isTrue);
        expect(res.kind, JarSpiderKind.httpOrigin);
        expect(res.isAppApiHint, isTrue);
        expect(res.appFlavorHint, 'qiji');
        expect(res.dexCount, greaterThanOrEqualTo(2));
        expect(
          [...res.extractedUrls, ...res.domainPoolUrls],
          containsAll([
            'https://qiji-guard.example.test',
            'https://pool-guard.example.test/domains.txt',
          ]),
        );
        expect(res.aesKeys, contains('0123456789abcdef0123456789abcdef'));
        expect(res.aesIvs, contains('fedcba9876543210'));
      },
    );
  });

  group('2. AppGet / QiJi (qijiappapi) & App3Q Full Native Lifecycle', () {
    test(
      'runs QiJi signed POST + AES-256-CBC + pipe ext + remote .txt domain pool + vodParse end-to-end',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        const aesKeyStr = '0123456789abcdef0123456789abcdef'; // 32 bytes (AES-256)
        const aesIvStr = 'fedcba9876543210'; // 16 bytes
        final keyBytes = Uint8List.fromList(utf8.encode(aesKeyStr));
        final ivBytes = Uint8List.fromList(utf8.encode(aesIvStr));

        String encPayload(Object data) {
          final enc = CatPawCrypto.aesCbcEncryptBytes(
            keyBytes,
            ivBytes,
            Uint8List.fromList(utf8.encode(jsonEncode(data))),
          )!;
          return jsonEncode({'code': 1, 'data': base64Encode(enc)});
        }

        final verifiedSigns = <String>[];
        var sawPostInit = false;
        var sawPostVodParse = false;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        server.listen((req) async {
          final path = req.uri.path;
          final body = await utf8.decoder.bind(req).join();
          final verifyTime = req.headers.value('app-api-verify-time') ?? '';
          final verifySign = req.headers.value('app-api-verify-sign') ?? '';
          if (verifyTime.isNotEmpty && verifySign.isNotEmpty) {
            final decryptedSign = CatPawCrypto.tryAesCbcDecryptBytes(
              keyBytes,
              ivBytes,
              base64Decode(verifySign),
            );
            if (decryptedSign != null && utf8.decode(decryptedSign) == verifyTime) {
              verifiedSigns.add(path);
            }
          }

          req.response.headers.contentType = ContentType.json;
          if (path == '/domains.txt') {
            req.response.headers.contentType = ContentType.text;
            req.response.write('https://127.0.0.1:1\n$origin\n');
          } else if (path == '/api.php/qijiappapi.index/initV119') {
            sawPostInit = req.method == 'POST';
            req.response.write(encPayload({
              'type_list': [
                {'type_id': 1, 'type_name': '电影'},
                {'type_id': 2, 'type_name': '剧集'},
              ],
              'recommend_list': [
                {
                  'vod_id': 101,
                  'vod_name': '奇迹星河4K',
                  'vod_pic': '$origin/img/101.jpg',
                  'vod_remarks': '4K HDR',
                },
              ],
            }));
          } else if (path == '/api.php/qijiappapi.index/typeFilterVodList') {
            req.response.write(encPayload({
              'recommend_list': [
                {
                  'vod_id': 102,
                  'vod_name': '分类大片',
                  'vod_pic': '$origin/img/102.jpg',
                },
              ],
            }));
          } else if (path == '/api.php/qijiappapi.index/searchList') {
            req.response.write(encPayload({
              'search_list': [
                {
                  'vod_id': 101,
                  'vod_name': '奇迹星河4K',
                  'vod_pic': '$origin/img/101.jpg',
                },
              ],
            }));
          } else if (path == '/api.php/qijiappapi.index/vodDetail') {
            req.response.write(encPayload({
              'vod': {
                'vod_id': 101,
                'vod_name': '奇迹星河4K',
                'vod_pic': '$origin/img/101.jpg',
              },
              'vod_play_list': [
                {
                  'player_info': {
                    'from': 'qiji_4k',
                    'show': '奇迹极速',
                    'parse': 'jx_qiji_v1',
                  },
                  'urls': [
                    {
                      'name': '第1集',
                      'url': 'enc_episode_token_101',
                      'parse_api_url': 'jx_qiji_v1',
                      'token': 'tok_101',
                    },
                  ],
                },
              ],
            }));
          } else if (path == '/api.php/qijiappapi.index/vodParse') {
            sawPostVodParse = req.method == 'POST' && body.contains('parse_api=');
            req.response.write(encPayload({
              'json': jsonEncode({
                'code': 200,
                'url': '$origin/stream/qiji_101.m3u8',
              }),
            }));
          } else {
            req.response.statusCode = 404;
            req.response.write('{"code":0}');
          }
          await req.response.close();
        });

        final client = CmsClient(timeout: const Duration(seconds: 5));
        final qijiSite = CmsSite(
          key: 'qiji_pipe',
          name: '奇迹影视',
          type: 3,
          api: 'csp_AppQi',
          ext: '$origin/domains.txt|$aesKeyStr|$aesIvStr',
        );

        final (cats, home) = await client.fetchHome(qijiSite);
        expect(sawPostInit, isTrue);
        expect(verifiedSigns, contains('/api.php/qijiappapi.index/initV119'));
        expect(cats.map((c) => c.name), ['电影', '剧集']);
        expect(home.videos.single.title, '奇迹星河4K');

        final catListing = await client.fetchCategory(qijiSite, '1', 1);
        expect(catListing.videos.single.title, '分类大片');

        final searchListing = await client.fetchSearch(qijiSite, '奇迹');
        expect(searchListing.videos.single.title, '奇迹星河4K');

        final detail = await client.fetchDetail(qijiSite, home.videos.single);
        expect(detail.lines.single.name, '奇迹极速');
        final ep = detail.lines.single.episodes.single;
        expect(ep.url, startsWith('mmappget://play?'));
        expect(ep.needsSourceResolution, isTrue);

        final resolved = await client.resolveEpisodeForPlayback(qijiSite, ep);
        expect(sawPostVodParse, isTrue);
        expect(resolved.url, '$origin/stream/qiji_101.m3u8');
      },
    );

    test(
      'runs App3Q (/api.php/web/*) home, category, search, detail & get_show resolution end-to-end',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        server.listen((req) async {
          final path = req.uri.path;
          req.response.headers.contentType = ContentType.json;
          if (path == '/api.php/web/index/home') {
            req.response.write(jsonEncode({
              'code': 200,
              'data': {
                'class': [
                  {'type_id': 2, 'type_name': '热播剧'},
                ],
                'list': [
                  {
                    'vod_id': '301',
                    'vod_name': '三Q精选',
                    'vod_pic': '$origin/p/301.jpg',
                  },
                ],
              },
            }));
          } else if (path == '/api.php/web/filter/vod') {
            req.response.write(jsonEncode({
              'code': 200,
              'data': {
                'list': [
                  {'vod_id': '302', 'vod_name': '筛选剧集'},
                ],
              },
            }));
          } else if (path == '/api.php/web/search/index') {
            req.response.write(jsonEncode({
              'code': 200,
              'data': {
                'list': [
                  {'vod_id': '301', 'vod_name': '三Q精选'},
                ],
              },
            }));
          } else if (path == '/api.php/web/vod/get_detail') {
            req.response.write(jsonEncode({
              'code': 200,
              'data': {
                'vod': {
                  'vod_id': '301',
                  'vod_name': '三Q精选',
                  'vod_play_from': '3q_hd',
                  'vod_play_url': '第1集\$token_3q_ep1',
                },
              },
            }));
          } else if (path == '/api.php/web/vod/get_show') {
            req.response.write(jsonEncode({
              'code': 200,
              'data': {'url': '$origin/media/3q_ep1.m3u8'},
            }));
          } else {
            req.response.statusCode = 404;
            req.response.write('{}');
          }
          await req.response.close();
        });

        final client = CmsClient(timeout: const Duration(seconds: 5));
        final site3q = CmsSite(
          key: 'app3q_site',
          name: '3Q影视',
          type: 3,
          api: 'csp_App3Q',
          ext: origin,
        );

        final (cats, home) = await client.fetchHome(site3q);
        expect(cats.single.name, '热播剧');
        expect(home.videos.single.title, '三Q精选');

        final cat = await client.fetchCategory(site3q, '2', 1);
        expect(cat.videos.single.title, '筛选剧集');

        final srch = await client.fetchSearch(site3q, '三Q');
        expect(srch.videos.single.title, '三Q精选');

        final detail = await client.fetchDetail(site3q, home.videos.single);
        final resolved = await client.resolveEpisodeForPlayback(
          site3q,
          detail.lines.single.episodes.single,
        );
        expect(resolved.url, '$origin/media/3q_ep1.m3u8');
      },
    );
  });

  group('3. Zero-Dead-End Guard Fallback on Updated Community JARs', () {
    test(
      'recovers csp_AppgzGuard & csp_JianPian when GuardSource throws guard_artifact_unsupported / guard_artifact_invalid',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        final innerDex = _buildRichSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/AppgzGuard;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: [
              origin,
              '/api.php/getappapi.index/initV119',
            ],
            referencedTypeDescriptors: const [],
            fillByteArrays: const [],
            fillShortArrays: const [],
          ),
          (
            descriptor: 'Lcom/github/catvod/spider/JianPian;',
            superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
            staticStrings: const [],
            constStrings: ['$origin/jp_home'],
            referencedTypeDescriptors: const [],
            fillByteArrays: const [],
            fillShortArrays: const [],
          ),
        ]);
        final innerGuardZip = _zipFiles({'classes.dex': innerDex});
        final outerStubDex = _buildRichSyntheticDex([
          (
            descriptor: 'Lcom/github/catvod/spider/Stub;',
            superDescriptor: 'Ljava/lang/Object;',
            staticStrings: const [],
            constStrings: const [],
            referencedTypeDescriptors: const [],
            fillByteArrays: const [],
            fillShortArrays: const [],
          ),
        ]);
        final jarBytes = _zipFiles({
          'classes.dex': outerStubDex,
          'assets/ftyshinidie.guard': _wrapGuardXor(innerGuardZip),
        });
        final jarMd5 = md5.convert(jarBytes).toString();

        server.listen((req) async {
          final p = req.uri.path;
          if (p == '/updated.jar') {
            req.response.headers.contentType = ContentType.binary;
            req.response.add(jarBytes);
          } else if (p == '/api.php/getappapi.index/initV119') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'code': 1,
              'data': {
                'type_list': [
                  {'type_id': 1, 'type_name': '瓜子精选'},
                ],
                'recommend_list': [
                  {'vod_id': 'gz1', 'vod_name': '回退恢复片'},
                ],
              },
            }));
          } else if (p == '/api.php/getappapi.index/vodDetail') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'code': 1,
              'data': {
                'vod': {
                  'vod_id': 'gz1',
                  'vod_name': '回退恢复片',
                  'vod_play_from': '极速',
                  'vod_play_url': '正片\$$origin/media/gz1.m3u8',
                },
              },
            }));
          } else if (p == '/jp_home') {
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<html><body><a href="/vodtype/1.html">电影</a>'
              '<a href="/voddetail/88.html" title="荐片回退电影"><img src="/jp.jpg"></a>'
              '</body></html>',
            );
          } else {
            req.response.statusCode = 404;
            req.response.write('Not Found');
          }
          await req.response.close();
        });

        // A. guard_artifact_unsupported on csp_AppgzGuard
        final hostUnsupported = _RejectingGuardHost(
          failureCode: 'guard_artifact_unsupported',
        );
        final clientA = CmsClient(
          scriptHost: hostUnsupported,
          timeout: const Duration(seconds: 5),
        );
        final appgzSite = CmsSite(
          key: 'gz_guard',
          name: '瓜子Guard',
          type: 3,
          api: 'csp_AppgzGuard',
          spider: '$origin/updated.jar;md5;$jarMd5',
        );
        final (cats, home) = await clientA.fetchHome(appgzSite);
        expect(hostUnsupported.bootstrapCalls, 1);
        expect(cats.single.name, '瓜子精选');
        expect(home.videos.single.title, '回退恢复片');

        // Cached fallback skips GuardSource on subsequent detail & playback calls!
        final detail = await clientA.fetchDetail(appgzSite, home.videos.single);
        final play = await clientA.resolveEpisodeForPlayback(
          appgzSite,
          detail.lines.single.episodes.single,
        );
        expect(hostUnsupported.bootstrapCalls, 1);
        expect(play.url, '$origin/media/gz1.m3u8');

        // B. guard_artifact_invalid on csp_JianPian
        final hostInvalid = _RejectingGuardHost(
          failureCode: 'guard_artifact_invalid',
        );
        final clientB = CmsClient(
          scriptHost: hostInvalid,
          timeout: const Duration(seconds: 5),
        );
        final jianPianSite = CmsSite(
          key: 'jp_guard',
          name: '荐片Guard',
          type: 3,
          api: 'csp_JianPian',
          spider: '$origin/updated.jar;md5;$jarMd5',
        );
        final (_, jpHome) = await clientB.fetchHome(jianPianSite);
        expect(jpHome.videos.single.title, '荐片回退电影');
      },
    );
  });

  group('4. HTTP 403 UA Retry, Danmaku/Mogg Classification & Probe Throttling', () {
    test(
      'retries csp_XBPQ and standard type-1 HTTP sites with browser/mobile UA on HTTP 403',
      () async {
        final mockHttp = MockClient((req) async {
          final ua = (req.headers['user-agent'] ?? req.headers['User-Agent'] ?? '').toLowerCase();
          if (req.url.path == '/xbpq_waf') {
            if (!ua.contains('iphone') && !ua.contains('mobile')) {
              return http.Response('Forbidden', 403);
            }
            return http.Response(
              '<ul><li class="card"><a href="/v/9.html" title="抗403影片"><img src="/9.jpg"></a></li></ul>',
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          if (req.url.path == '/cms_waf') {
            if (ua.contains('okhttp')) {
              return http.Response('Forbidden', 403);
            }
            return http.Response(
              jsonEncode({
                'code': 1,
                'class': [
                  {'type_id': 1, 'type_name': '高清'},
                ],
                'list': [
                  {'vod_id': '99', 'vod_name': '标准源抗403片'},
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final client = CmsClient(client: mockHttp);

        final xbpqSite = CmsSite(
          key: 'xbpq_waf_site',
          name: 'XBPQ测试',
          type: 3,
          api: 'csp_XBPQ',
          ext: jsonEncode({
            '主页url': 'https://waf.example.test/xbpq_waf',
            '分类': '电影\$1',
            '数组': '<li class="card">&&</li>',
            '标题': 'title="&&"',
            '链接': 'href="&&"',
            '图片': 'src="&&"',
          }),
        );
        final (_, xbpqHome) = await client.fetchHome(xbpqSite);
        expect(xbpqHome.videos.single.title, '抗403影片');

        const cmsSite = CmsSite(
          key: 'cms_waf_site',
          name: '标准站',
          type: 1,
          api: 'https://waf.example.test/cms_waf',
        );
        final (cmsCats, cmsHome) = await client.fetchHome(cmsSite);
        expect(cmsCats.single.name, '高清');
        expect(cmsHome.videos.single.title, '标准源抗403片');
      },
    );

    test(
      'classifies csp_DanmakuSpider as builtin utility and recognizes csp_Mogg as netdisk adapter',
      () async {
        const danmakuSite = CmsSite(
          key: 'danmaku',
          name: '弹幕配置',
          type: 3,
          api: 'csp_DanmakuSpider',
          ext: '{"site":"https://dm.example.test"}',
        );
        expect(WoggNetdiskAdapter.supports(danmakuSite), isFalse);

        final client = CmsClient();
        final probe = await client.probeSiteConnectivity(danmakuSite);
        expect(probe.reachable, isTrue);
        expect(probe.category, 'builtin');
        expect(probe.reason, '内置/本地源');

        const moggSite = CmsSite(
          key: 'mogg_4k',
          name: '⚡ | 闪电 | 网盘',
          type: 3,
          api: 'csp_Mogg',
          ext: '{"site_urls":["https://mogg.example.test"]}',
        );
        expect(WoggNetdiskAdapter.supports(moggSite), isTrue);
      },
    );

    test(
      'probeSitesConnectivity throttles heavy JAR probes to <= 4 concurrent while running fast HTTP probes in parallel',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevOverrides);

        final activeHeavySiteRefCounts = <String, int>{};
        var peakConcurrentHeavySites = 0;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final origin = 'http://127.0.0.1:${server.port}';

        final jarSites = <CmsSite>[];
        final jarFiles = <String, Uint8List>{};
        for (var i = 0; i < 6; i++) {
          final dex = _buildRichSyntheticDex([
            (
              descriptor: 'Lcom/github/catvod/spider/HeavyBox$i;',
              superDescriptor: 'Lcom/github/catvod/crawler/Spider;',
              staticStrings: const [],
              constStrings: ['$origin/heavy_api/$i/api.php/provide/vod/'],
              referencedTypeDescriptors: const [],
              fillByteArrays: const [],
              fillShortArrays: const [],
            ),
          ]);
          jarFiles['/jar_$i.jar'] = _zipFiles({'classes.dex': dex});
          jarSites.add(CmsSite(
            key: 'heavy_$i',
            name: '重源$i',
            type: 3,
            api: 'csp_HeavyBox$i',
            spider: '$origin/jar_$i.jar',
          ));
        }

        final lightSites = <CmsSite>[
          for (var i = 0; i < 6; i++)
            CmsSite(
              key: 'light_$i',
              name: '轻源$i',
              type: 1,
              api: '$origin/light_api/$i',
            ),
        ];

        server.listen((req) async {
          final p = req.uri.path;
          if (jarFiles.containsKey(p)) {
            req.response.headers.contentType = ContentType.binary;
            req.response.add(jarFiles[p]!);
            await req.response.close();
            return;
          }
          if (p.startsWith('/heavy_api/')) {
            final siteToken = p.split('/')[2];
            activeHeavySiteRefCounts[siteToken] =
                (activeHeavySiteRefCounts[siteToken] ?? 0) + 1;
            if (activeHeavySiteRefCounts.length > peakConcurrentHeavySites) {
              peakConcurrentHeavySites = activeHeavySiteRefCounts.length;
            }
            await Future<void>.delayed(const Duration(milliseconds: 80));
            final left = (activeHeavySiteRefCounts[siteToken] ?? 1) - 1;
            if (left <= 0) {
              activeHeavySiteRefCounts.remove(siteToken);
            } else {
              activeHeavySiteRefCounts[siteToken] = left;
            }
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'code': 1,
              'class': [
                {'type_id': 1, 'type_name': '电影'},
              ],
              'list': [
                {'vod_id': '1', 'vod_name': '重源影片'},
              ],
            }));
            await req.response.close();
            return;
          }
          if (p.startsWith('/light_api/')) {
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'code': 1,
              'class': [
                {'type_id': 1, 'type_name': '电影'},
              ],
              'list': [
                {'vod_id': '2', 'vod_name': '轻源影片'},
              ],
            }));
            await req.response.close();
            return;
          }
          req.response.statusCode = 404;
          await req.response.close();
        });

        final client = CmsClient(timeout: const Duration(seconds: 5));
        final results = await client
            .probeSitesConnectivity(
              [...jarSites, ...lightSites],
              maxConcurrency: 12,
              perSiteTimeout: const Duration(seconds: 5),
            )
            .toList();

        expect(results.length, 12);
        expect(results.every((r) => r.reachable), isTrue);
        expect(peakConcurrentHeavySites, lessThanOrEqualTo(4));
      },
    );
  });
}
