// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marco_movie/core/cms_parser.dart';
import 'package:marco_movie/core/models.dart';
import 'package:marco_movie/ui/ohos_hero_artwork.dart';
import 'package:marco_movie/ui/poster_image.dart';

const library = CmsSite(
    key: 'library', name: '测试片库', type: 1, api: 'emby://account/fixture');

Future<Uint8List> png(int width, int height, {bool transparent = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height * (transparent ? .5 : 1)),
      Paint()..color = const Color(0xFFCFAE76));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Widget page(Widget body) => MaterialApp(home: Scaffold(body: body));

Future<void> render(WidgetTester tester) async {
  for (int i = 0; i < 7; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
  }
}

void main() {
  test(
      'CMS listing keeps separate still and ClearLogo metadata in JSON and XML',
      () {
    const still = 'https://fixture.invalid/film-still.jpg';
    const logo = 'https://fixture.invalid/film-title.png';
    final listings = [
      CmsParser.parseListing(
          '{"list":[{"vod_id":"1","vod_name":"A","vod_backdrop":"$still","vod_clearlogo":"$logo","vod_backdrop_focus_x":0.74,"vod_backdrop_focus_y":"0.41"}]}'),
      CmsParser.parseListing(
          '<rss><list><video><id>1</id><name>A</name><backdrop>$still</backdrop><clearlogo>$logo</clearlogo><backdrop_focus_x>0.74</backdrop_focus_x><backdrop_focus_y>0.41</backdrop_focus_y></video></list></rss>'),
    ];
    for (final listing in listings) {
      expect(listing.videos.single.backdrop, still);
      expect(listing.videos.single.clearLogo, logo);
      expect(listing.videos.single.backdropFocus, (x: .74, y: .41));
    }
  });

  test('portrait crop preserves the supplied subject and rejects invalid hints',
      () {
    const focus = (x: 1415 / 1920, y: 440 / 1080);
    const phone = Size(393, 620);
    final alignment = OhosHeroArtwork.cropAlignment(focus, phone);
    final visible =
        applyBoxFit(BoxFit.cover, const Size(1920, 1080), phone).source;
    final crop =
        alignment.inscribe(visible, const Rect.fromLTWH(0, 0, 1920, 1080));
    expect(crop.center.dx, closeTo(1415, 1));
    expect(crop.contains(const Offset(1415, 440)), isTrue);
    expect(OhosHeroArtwork.cropAlignment(null, phone), Alignment.center);
    final invalid = CmsParser.parseListing(
        '{"list":[{"vod_id":"1","vod_name":"A","vod_backdrop_focus_x":1.4,"vod_backdrop_focus_y":"NaN"}]}');
    expect(invalid.videos.single.backdropFocus, isNull);
  });

  testWidgets(
      'valid artwork paints at viewport resolution and survives detail remount',
      (tester) async {
    const still = 'https://fixture.invalid/ohos-still.png';
    const logo = 'https://fixture.invalid/ohos-title.png';
    const video =
        CmsVideo(id: 'work', title: '本片', backdrop: still, clearLogo: logo);
    final backdrop = (await tester.runAsync(() => png(1280, 720)))!;
    final title =
        (await tester.runAsync(() => png(240, 80, transparent: true)))!;
    PosterLoader.seedMemoryForTest(still, backdrop);
    PosterLoader.seedMemoryForTest(logo, title);
    await tester.pumpWidget(page(const Column(children: [
      SizedBox(
          width: 300,
          height: 169,
          child: OhosHeroArtwork.backdrop(site: library, video: video)),
      OhosHeroArtwork.title(site: library, video: video),
    ])));
    await render(tester);
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2));
    expect((images.first.image as ResizeImage).width,
        (169 * 16 / 9 * tester.view.devicePixelRatio).ceil());
    expect(images.last.semanticLabel, '本片');

    await tester.pumpWidget(page(const SizedBox()));
    await tester.pumpWidget(
        page(const OhosHeroArtwork.title(site: library, video: video)));
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, '本片');
    expect(find.text('本片'), findsNothing);
  });

  testWidgets(
      'cover decodes the full crop at physical resolution and caps at the source and 4K',
      (tester) async {
    const url = 'https://fixture.invalid/ohos-decode-crop.png';
    const movie = CmsVideo(id: 'decode', title: '解码尺寸', backdrop: url);
    PosterLoader.seedMemoryForTest(
        url, (await tester.runAsync(() => png(1920, 1080)))!);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final (size, ratio, requested, actual) in [
      (const Size(390, 616), 2.0, 2191, 1920),
      (const Size(800, 450), 1.5, 1200, 1200),
      (const Size(2700, 1400), 2.0, 3840, 1920),
    ]) {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      await tester.pumpWidget(
          page(const OhosHeroArtwork.backdrop(site: library, video: movie)));
      await render(tester);
      final image = tester.widget<Image>(find.byType(Image));
      final decode = image.image as ResizeImage;
      expect(decode.width, requested);
      expect(decode.allowUpscaling, false);
      expect(
          tester.widget<RawImage>(find.byType(RawImage)).image?.width, actual);
    }
  });

  testWidgets(
      'official 2.40:1 Tears of Steel still keeps the actor in all form factors',
      (tester) async {
    const url = 'https://fixture.invalid/07_3f.jpg';
    const movie = CmsVideo(
        id: 'steel',
        title: 'Tears of Steel',
        backdrop: url,
        backdropFocus: (x: .57, y: .33));
    final bytes = (await tester.runAsync(() =>
        File('test/fixtures/harmony_art/tears-of-steel.jpg').readAsBytes()))!;
    PosterLoader.seedMemoryForTest(url, bytes);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final (size, ratio, decodeWidth) in [
      (const Size(390, 616), 2.0, 2957),
      (const Size(1100, 608), 1.5, 2189),
      (const Size(1920, 886), 1.0, 2127),
    ]) {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      await tester.pumpWidget(
          page(const OhosHeroArtwork.backdrop(site: library, video: movie)));
      // Decoding the actual 4K JPEG can race a fixed number of engine frames
      // on a shared runner. Wait specifically for this viewport's decoded frame.
      for (int attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        if (tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((raw) => raw.image?.width == decodeWidth)) {
          break;
        }
      }
      expect(OhosHeroArtwork.backdropAspectRatio(bytes), closeTo(2.4, .0001));
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as ResizeImage).width, decodeWidth);
      final raw = tester.widget<RawImage>(find.byType(RawImage));
      expect(raw.image?.width, decodeWidth);
      const native = Size(3840, 1600);
      final visible = applyBoxFit(BoxFit.cover, native, size).source;
      final crop = (image.alignment as Alignment)
          .inscribe(visible, Offset.zero & native);
      // Measured on the official, uncropped publicity still: full face and hair.
      expect(crop.contains(const Offset(3840 * .495, 1600 * .11)), isTrue);
      expect(crop.contains(const Offset(3840 * .64, 1600 * .54)), isTrue);
    }
  });

  testWidgets(
      'thumbnails, contact sheets and extra-wide strips are not hero stills',
      (tester) async {
    for (final (name, width, height) in [
      ('small.jpg', 1024, 576),
      ('poster-grid.jpg', 1920, 800),
      ('contact-sheet.jpg', 1920, 1080),
      ('wide-strip.jpg', 3200, 800),
    ]) {
      final url = 'https://fixture.invalid/$name';
      PosterLoader.seedMemoryForTest(
          url, (await tester.runAsync(() => png(width, height)))!);
      final movie = CmsVideo(id: name, title: name, backdrop: url);
      await tester.pumpWidget(
          page(OhosHeroArtwork.backdrop(site: library, video: movie)));
      await render(tester);
      expect(find.byType(Image), findsNothing, reason: name);
    }
  });

  testWidgets(
      'rejects invalid artwork and discards both late slots from another site with the same movie ID',
      (tester) async {
    const badStill = 'https://fixture.invalid/vertical.png';
    const opaque = 'https://fixture.invalid/opaque.png';
    final vertical = (await tester.runAsync(() => png(720, 1280)))!;
    final opaqueTitle = (await tester.runAsync(() => png(240, 80)))!;
    final goodTitle =
        (await tester.runAsync(() => png(240, 80, transparent: true)))!;
    PosterLoader.seedMemoryForTest(badStill, vertical);
    PosterLoader.seedMemoryForTest(opaque, opaqueTitle);
    const invalid = CmsVideo(
        id: 'bad', title: '无艺术字', backdrop: badStill, clearLogo: opaque);
    await tester.pumpWidget(page(const Column(children: [
      SizedBox(
          width: 360,
          height: 200,
          child: OhosHeroArtwork.backdrop(site: library, video: invalid)),
      OhosHeroArtwork.title(site: library, video: invalid),
    ])));
    await render(tester);
    expect(find.byType(Image), findsNothing);
    expect(find.text('无艺术字'), findsOneWidget);

    final slowTitle = Completer<Uint8List>();
    final slowBackdrop = Completer<Uint8List>();
    PosterLoader.debugPrivateFetcherOverride = (url) =>
        url.endsWith('title.png') ? slowTitle.future : slowBackdrop.future;
    addTearDown(() => PosterLoader.debugPrivateFetcherOverride = null);
    const a = CmsSite(
        key: 'a',
        type: 1,
        name: '甲站',
        isPrivate: true,
        api: 'https://a.fixture.invalid');
    const b = CmsSite(
        key: 'b',
        type: 1,
        name: '乙站',
        isPrivate: true,
        api: 'https://b.fixture.invalid');
    const first = CmsVideo(id: '1', title: '原片',
        clearLogo: 'https://a.fixture.invalid/title.png',
        backdrop: 'https://a.fixture.invalid/scene.png');
    const next = CmsVideo(id: '1', title: '下一部');
    Widget movie(CmsSite site, CmsVideo video) => page(Column(children: [
      SizedBox(width: 360, height: 200,
          child: OhosHeroArtwork.backdrop(site: site, video: video)),
      OhosHeroArtwork.title(site: site, video: video),
    ]));
    final goodBackdrop = (await tester.runAsync(() => png(1280, 720)))!;
    await tester.pumpWidget(movie(a, first));
    await tester.pumpWidget(movie(b, next));
    slowTitle.complete(goodTitle);
    slowBackdrop.complete(goodBackdrop);
    await render(tester);
    expect(find.text('下一部'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}
