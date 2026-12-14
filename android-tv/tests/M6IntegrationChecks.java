package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.File;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/**
 * M6 Integration regression checks verifying cross-group R2-R6 hooks between R2 (Artwork & ClearLogo),
 * R3 (Dual-style Frameless HUD & Top-left clearance), R4 (3-tier Detail Workbench & In-player
 * switching), R5 (Netdisk & Dialog Styler), and R6 (Dual-mode Home Nav, 10-ft UI hierarchy &
 * Live Drawer).
 */
final class M6IntegrationChecks {
    private static int passed = 0;

    private static void check(boolean cond, String msg) {
        if (!cond) throw new AssertionError("FAIL: " + msg);
        passed++;
        System.out.println("PASS " + msg);
    }

    private static String readSrc(Path root, String rel) throws Exception {
        return new String(Files.readAllBytes(root.resolve(rel)), StandardCharsets.UTF_8);
    }

    private static Context createInMemoryPrefsContext() throws Exception {
        final Map<String, Map<String, Object>> storeByFile = new HashMap<>();
        return new android.content.ContextWrapper(null) {
            @Override
            public Context getApplicationContext() {
                return this;
            }

            @Override
            public File getCacheDir() {
                return null;
            }

            @Override
            public synchronized SharedPreferences getSharedPreferences(String name, int mode) {
                final Map<String, Object> map =
                        storeByFile.computeIfAbsent(name, k -> new LinkedHashMap<>());
                return (SharedPreferences)
                        Proxy.newProxyInstance(
                                SharedPreferences.class.getClassLoader(),
                                new Class<?>[] {SharedPreferences.class},
                                (proxy, method, args) -> {
                                    String m = method.getName();
                                    if ("getString".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof String ? (String) v : (String) args[1];
                                    }
                                    if ("getInt".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof Integer
                                                ? (Integer) v
                                                : (Integer) args[1];
                                    }
                                    if ("getLong".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof Long ? (Long) v : (Long) args[1];
                                    }
                                    if ("getFloat".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof Float ? (Float) v : (Float) args[1];
                                    }
                                    if ("getBoolean".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof Boolean
                                                ? (Boolean) v
                                                : (Boolean) args[1];
                                    }
                                    if ("getStringSet".equals(m)) {
                                        Object v = map.get(args[0]);
                                        return v instanceof Set
                                                ? new LinkedHashSet<>((Set<?>) v)
                                                : args[1];
                                    }
                                    if ("getAll".equals(m)) return new LinkedHashMap<>(map);
                                    if ("contains".equals(m)) return map.containsKey(args[0]);
                                    if ("edit".equals(m)) return createEditor(map);
                                    return null;
                                });
            }

            private SharedPreferences.Editor createEditor(final Map<String, Object> map) {
                final Map<String, Object> pending = new LinkedHashMap<>();
                final Set<String> removals = new LinkedHashSet<>();
                final boolean[] clearAll = {false};
                return (SharedPreferences.Editor)
                        Proxy.newProxyInstance(
                                SharedPreferences.Editor.class.getClassLoader(),
                                new Class<?>[] {SharedPreferences.Editor.class},
                                (proxy, method, args) -> {
                                    String m = method.getName();
                                    if ("putString".equals(m)
                                            || "putInt".equals(m)
                                            || "putLong".equals(m)
                                            || "putFloat".equals(m)
                                            || "putBoolean".equals(m)) {
                                        removals.remove(args[0]);
                                        pending.put((String) args[0], args[1]);
                                        return proxy;
                                    }
                                    if ("putStringSet".equals(m)) {
                                        removals.remove(args[0]);
                                        pending.put(
                                                (String) args[0],
                                                args[1] == null
                                                        ? null
                                                        : new LinkedHashSet<>((Set<?>) args[1]));
                                        return proxy;
                                    }
                                    if ("remove".equals(m)) {
                                        removals.add((String) args[0]);
                                        pending.remove(args[0]);
                                        return proxy;
                                    }
                                    if ("clear".equals(m)) {
                                        clearAll[0] = true;
                                        pending.clear();
                                        removals.clear();
                                        return proxy;
                                    }
                                    if ("commit".equals(m) || "apply".equals(m)) {
                                        if (clearAll[0]) map.clear();
                                        for (String k : removals) map.remove(k);
                                        for (Map.Entry<String, Object> e : pending.entrySet()) {
                                            if (e.getValue() == null) map.remove(e.getKey());
                                            else map.put(e.getKey(), e.getValue());
                                        }
                                        return "commit".equals(m) ? Boolean.TRUE : null;
                                    }
                                    return proxy;
                                });
            }
        };
    }

    private static void checkLegacyLogoMigration(Context ctx) throws Exception {
        String oldUrl = "https://image.example.invalid/original.png";
        String sourceKey = SeriesScrapeStore.primaryKey("first", "77");
        String secondKey = SeriesScrapeStore.primaryKey("other", "88");
        String screenedKey = SeriesScrapeStore.primaryKey("last-release", "77");
        String reboundKey = SeriesScrapeStore.primaryKey("rebound", "77");
        String oldEnglish = "https://image.example.invalid/076-en.png";
        String newChinese = "https://image.example.invalid/077-cn.png";
        org.json.JSONObject screened =
                new org.json.JSONObject()
                        .put("matchedTitle", "已核验作品")
                        .put("year", "2026")
                        .put("subjectId", "123")
                        .put("screenedTitleLogoUrl", oldEnglish);
        SharedPreferences prefs = ctx.getSharedPreferences("series_scrape_overrides", 0);
        org.json.JSONObject old =
                new org.json.JSONObject()
                        .put("matchedTitle", "同名剧")
                        .put("year", "2010")
                        .put("metadataSource", "douban")
                        .put("subjectId", "1234567")
                        .put("logoUrl", oldUrl);
        prefs.edit()
                .putString(
                        "records_v1",
                        new org.json.JSONObject()
                                .put(sourceKey, old)
                                .put(secondKey, new org.json.JSONObject().put("logoUrl", oldUrl))
                                .put(screenedKey, screened)
                                .put(reboundKey, screened)
                                .toString())
                .apply();

        SeriesScrapeStore.OverrideRecord first = SeriesScrapeStore.load(ctx, "first", "77", "同名剧");
        check(
                first.logoUrl.isEmpty()
                        && oldUrl.equals(first.copy().toJson().optString("logoUrl")),
                "A legacy logo is retained as an unverified candidate across record copies");
        SeriesScrapeStore.saveArtworkOverride(
                ctx, "unrelated", "12", "另一部剧", "https://img.example.invalid/bg", "");
        org.json.JSONObject saved = new org.json.JSONObject(prefs.getString("records_v1", ""));
        check(
                oldUrl.equals(saved.getJSONObject(sourceKey).optString("logoUrl"))
                        && oldUrl.equals(saved.getJSONObject(secondKey).optString("logoUrl"))
                        && !saved.getJSONObject(secondKey).has("screenedTitleLogoUrl"),
                "Saving an unrelated show preserves even a legacy record containing only a logo");

        SeriesScrapeStore.confirmResolvedLogo(ctx, "", "77", "同名剧", "2010", oldUrl);
        SeriesScrapeStore.confirmResolvedLogo(ctx, "other", "77", "同名剧", "2010", oldUrl);
        SeriesScrapeStore.confirmResolvedLogo(ctx, "first", "77", "同名剧", "2010", oldUrl + "?other");
        check(
                SeriesScrapeStore.load(ctx, "first", "77", "同名剧").logoUrl.isEmpty(),
                "An unrelated item, missing site or different selected URL cannot promote old artwork");
        SeriesScrapeStore.confirmResolvedLogo(ctx, "first", "77", "同名剧", "2010", oldUrl);
        first.hideSpecials = true;
        SeriesScrapeStore.save(ctx, "first", "77", "同名剧", first);
        saved = new org.json.JSONObject(prefs.getString("records_v1", ""));
        check(
                oldUrl.equals(saved.getJSONObject(sourceKey).optString("catalogTitleLogoUrl"))
                        && !saved.getJSONObject(sourceKey).has("logoUrl")
                        && !saved.getJSONObject(secondKey).has("screenedTitleLogoUrl"),
                "A matching current selection promotes only its item and survives an older dialog save");

        SeriesScrapeStore.OverrideRecord second = SeriesScrapeStore.load(ctx, "other", "88", "旧剧");
        second.subjectId = "9999999";
        second.matchedTitle = "另一个匹配";
        SeriesScrapeStore.save(ctx, "other", "88", "旧剧", second);
        SeriesScrapeStore.confirmResolvedLogo(ctx, "other", "88", "旧剧", "2010", oldUrl);
        check(
                SeriesScrapeStore.load(ctx, "other", "88", "旧剧").logoUrl.isEmpty(),
                "Rebinding to a different work discards the previous unverified candidate");

        SeriesScrapeStore.OverrideRecord remake = new SeriesScrapeStore.OverrideRecord();
        remake.matchedTitle = "同名剧";
        remake.year = "2020";
        remake.backdropUrl = "https://image.example.invalid/remake.jpg";
        SeriesScrapeStore.save(ctx, "remake", "77", "同名剧", remake);
        check(
                oldUrl.equals(SeriesScrapeStore.load(ctx, "newsite", "new", "同名剧", "2010").logoUrl)
                        && SeriesScrapeStore.load(ctx, "newsite", "new", "同名剧", "2020")
                                .logoUrl
                                .isEmpty()
                        && SeriesScrapeStore.load(ctx, "newsite", "new", "同名剧").logoUrl.isEmpty()
                        && SeriesScrapeStore.load(ctx, "", "77", "同名剧").logoUrl.isEmpty(),
                "Backdrop-only updates preserve another edition's screened logo and ambiguous item IDs do not share it");

        SeriesScrapeStore.OverrideRecord migrated =
                SeriesScrapeStore.load(ctx, "last-release", "77", "已核验作品", "2026");
        check(
                migrated.logoUrl.isEmpty()
                        && oldEnglish.equals(
                                SeriesScrapeStore.previousScreenedLogo(
                                        ctx, "last-release", "77", "已核验作品", "2026"))
                        && oldEnglish.equals(
                                saved.getJSONObject(screenedKey).optString("screenedTitleLogoUrl"))
                        && SeriesScrapeStore.previousScreenedLogo(
                                        ctx, "last-release", "77", "已核验作品", "2010")
                                .isEmpty()
                        && SeriesScrapeStore.previousScreenedLogo(
                                        ctx, "last-release", "77", "另一作品", "2026")
                                .isEmpty()
                        && SeriesScrapeStore.previousScreenedLogo(ctx, "", "77", "已核验作品", "2026")
                                .isEmpty()
                        && SeriesScrapeStore.previousScreenedLogo(ctx, "other", "88", "旧剧", "2010")
                                .isEmpty(),
                "Only the exact work and item may use a 0.7.6 screened logo as offline fallback");
        SeriesScrapeStore.confirmResolvedLogo(
                ctx, "last-release", "77", "已核验作品", "2026", newChinese);
        migrated.hideSpecials = true;
        SeriesScrapeStore.save(ctx, "last-release", "77", "已核验作品", migrated);
        saved = new org.json.JSONObject(prefs.getString("records_v1", ""));
        check(
                newChinese.equals(saved.getJSONObject(screenedKey).getString("catalogTitleLogoUrl"))
                        && !saved.getJSONObject(screenedKey).has("screenedTitleLogoUrl")
                        && SeriesScrapeStore.previousScreenedLogo(
                                        ctx, "last-release", "77", "已核验作品", "2026")
                                .isEmpty(),
                "The current Chinese pick replaces the previous English URL and survives an older dialog saving");
        SeriesScrapeStore.OverrideRecord originalBinding =
                SeriesScrapeStore.load(ctx, "rebound", "77", "已核验作品");
        SeriesScrapeStore.OverrideRecord changedBinding = originalBinding.copy();
        changedBinding.subjectId = "456";
        SeriesScrapeStore.save(ctx, "rebound", "77", "已核验作品", changedBinding);
        SeriesScrapeStore.confirmResolvedLogo(ctx, "rebound", "77", "已核验作品", "2026", oldEnglish);
        SeriesScrapeStore.save(ctx, "rebound", "77", "已核验作品", originalBinding);
        check(
                "456".equals(SeriesScrapeStore.load(ctx, "rebound", "77", "已核验作品").subjectId)
                        && SeriesScrapeStore.previousScreenedLogo(
                                        ctx, "rebound", "77", "已核验作品", "2026")
                                .isEmpty()
                        && SeriesScrapeStore.load(ctx, "rebound", "77", "已核验作品").logoUrl.isEmpty(),
                "Rebinding even a same-titled work drops the screened fallback and rejects a stale dialog");
    }

    public static void main(String[] args) throws Exception {
        Path root = Paths.get(".").toAbsolutePath().normalize();
        String tvDir = "android-tv/src/main/java/com/pilipala/marcomovie/";

        String mainSrc = readSrc(root, tvDir + "MainActivity.java");
        String regSrc = readSrc(root, tvDir + "TvSettingsRegistry.java");
        String setSrc = readSrc(root, tvDir + "SettingsScreen.java");
        String hostSrc = readSrc(root, tvDir + "TvDetailHost.java");
        String detSrc = readSrc(root, tvDir + "TvV17DetailScreen.java");
        String miniSrc = readSrc(root, tvDir + "MiniDetails.java");
        String scrapeSrc = readSrc(root, tvDir + "TvSeriesScrapeDialog.java");
        String homeSrc = readSrc(root, tvDir + "HomeScreen.java");
        String ctrlSrc = readSrc(root, tvDir + "PlaybackControls.java");
        String posterSrc = readSrc(root, tvDir + "ImmersivePoster.java");

        // 1. R1 backup contract + MainActivity pool/theme/eyebrow hooks
        check(Prefs.KEYS.length == 46, "Prefs.KEYS remains strictly 46 keys");
        check(
                mainSrc.contains("boundedTvPool(10, \"tv-artwork\")")
                        && mainSrc.contains("int cap = lowRam ? 8 : 12;")
                        && mainSrc.contains("ImageLoader.prewarmDiskIndexAsync(this);")
                        && mainSrc.contains("ImmersivePoster.prewarmDiskIndexAsync(this);"),
                "MainActivity expands artwork pool to 10 (8/12 runtime cap) and prewarms disk indexes");
        check(
                mainSrc.contains("tvStage.setBackgroundColor(TvV17Theme.BACKGROUND);")
                        && mainSrc.contains("root.setBackgroundColor(TvV17Theme.BACKGROUND);")
                        && mainSrc.contains("isTvDevice() ? TvV17Theme.BACKGROUND : DARK")
                        && mainSrc.contains("if (!isTvDevice() && eyebrow != null"),
                "MainActivity unifies canvas to TvV17Theme.BACKGROUND and hides ASCII eyebrows on TV");

        // 2. TvSettingsRegistry + SettingsScreen hooks (R2, R3, R6)
        check(
                regSrc.contains("\"settings-tmdb-artwork\"")
                        && TvSettingsRegistry.CAT_SOURCES.equals(
                                TvSettingsRegistry.categoryIdForRowTag("settings-tmdb-artwork")),
                "TvSettingsRegistry registers settings-tmdb-artwork under CAT_SOURCES");
        check(
                setSrc.contains("TvTmdbArtworkClient.showSettingsDialog(a, a::refresh)")
                        && setSrc.contains("\"极简无框影院（默认）\"")
                        && setSrc.contains("\"专业双层无大框仪表面板\"")
                        && setSrc.contains("modernStyle ? \"极简无框影院\" : \"专业双层无大框仪表面板\"")
                        && setSrc.contains("\"顶部极简顶栏（推荐）\"")
                        && setSrc.contains("\"左侧悬浮图标轨\"")
                        && setSrc.contains("final TextView caption = tv ? null :"),
                "SettingsScreen integrates TMDB QR settings, R3 HUD labels, R6 dock labels, and removes duplicate TV toggle captions");

        // 3. Artwork passthrough & TvArtisticTitleView mounting (R2 + R3 + R4)
        check(
                !posterSrc.contains("HERO_FEATHERED_CACHE_MAX_BYTES")
                        && posterSrc.contains("interface LogoListener"),
                "ImmersivePoster drops HERO_FEATHERED_CACHE_MAX_BYTES stub and exposes LogoListener");
        check(
                hostSrc.contains(
                                "ImmersivePoster.peekResolvedArtwork(\n                            a, site != null ? site.key : \"\", initialVideo)")
                        && hostSrc.contains("ImmersivePoster.peekResolvedArtwork(a, curated)")
                        && hostSrc.contains("ui.setTitleLogoUrl("),
                "TvDetailHost peeks resolved artwork & passes backdropUrl + logoUrl into TvV17DetailScreen");
        check(
                detSrc.contains("TvArtisticTitleView artistic = new TvArtisticTitleView(a);")
                        && detSrc.contains("setArtisticTitleView(artistic);")
                        && detSrc.contains("void setTitleLogoUrl(String logoUrl)")
                        && detSrc.contains("backFocusScrollSync")
                        && !detSrc.contains("back.setOnFocusChangeListener(")
                        && !detSrc.contains("ImmersivePoster.resolveMediaRatings(")
                        && detSrc.contains("ImmersivePoster.resolveSubjectDetails("),
                "TvV17DetailScreen mounts TvArtisticTitleView, preserves glassNavButton focus styling via topBarContainer global focus sync, and merges Douban callbacks");

        // 4. MiniDetails ClearLogo + In-Player Switcher + TvSeriesScrapeDialog override
        check(
                miniSrc.contains("TvArtisticTitleView titleView = new TvArtisticTitleView(a);")
                        && miniSrc.contains("titleView.setCompactMode(true);")
                        && miniSrc.contains(
                                "TvInPlayerSourceSwitcher.buildMiniSwitchButton(a, controls)")
                        && miniSrc.contains("switchSourceBtn.setNextFocusUpId(aboveActionId)"),
                "MiniDetails mounts compact TvArtisticTitleView and wires TvInPlayerSourceSwitcher");
        check(
                scrapeSrc.contains("SeriesScrapeStore.saveArtworkOverride("),
                "TvSeriesScrapeDialog persists backdropUrl & logoUrl artwork overrides");

        // 5. HomeScreen + PlaybackControls cross-group hooks
        check(
                homeSrc.contains("a.homeDock.contentLeftInsetPx()")
                        && homeSrc.contains("a.homeDock.topOverlayInsetDp()")
                        && homeSrc.contains("TvDetailHost.openCurated(")
                        && homeSrc.contains("a.homeDock.revealTopBarFromUp()")
                        && homeSrc.contains("VideoFilterDialog.show("),
                "HomeScreen wires HomeDock insets/revealTopBarFromUp, passes artwork to openCurated, and delegates filter dialog");
        check(
                ctrlSrc.contains(
                                "TvInPlayerSourceSwitcher.chooseLineOrSource(a, this, onCancelBack);")
                        && ctrlSrc.contains("if (a.controlsVisible) a.showControls(false);"),
                "PlaybackControls delegates non-live chooseLine to TvInPlayerSourceSwitcher and hides controls before live drawer");

        // 6. Runtime smoke invariants
        check(
                HomeDock.tvNavLabels().length == 9
                        && HomeDock.tvNavKeys().length == 9
                        && "nav-sources".equals(HomeDock.tvNavKeys()[1]),
                "HomeDock runtime nav config exposes 9 modules with nav-sources at index 1");
        check(
                TvV17Theme.BACKGROUND == 0xff0d0f14,
                "TvV17Theme.BACKGROUND canonical color is 0xff0d0f14");

        // 7. M7 Remediation: SeriesScrapeStore <-> ImmersivePoster artwork override & cache
        // invalidation seam
        Context ctx = createInMemoryPrefsContext();
        checkLegacyLogoMigration(ctx);
        ImmersivePoster.clearBundleCache();

        SeriesScrapeStore.saveArtworkOverride(
                ctx,
                "wogg",
                "vod_42",
                "庆余年",
                "https://old.example.invalid/bg.jpg",
                "https://old.example.invalid/logo.png");
        Cms.Video probeItem = new Cms.Video();
        probeItem.id = "vod_42";
        probeItem.title = "庆余年";
        probeItem.year = "2019";
        ImmersivePoster.ArtworkBundle b1 = ImmersivePoster.peekResolvedArtwork(ctx, probeItem);
        check(
                b1 != null
                        && "https://old.example.invalid/bg.jpg".equals(b1.backdropUrl)
                        && "https://old.example.invalid/logo.png".equals(b1.logoUrl)
                        && "https://old.example.invalid/logo.png"
                                .equals(ImmersivePoster.peekResolvedLogoUrl(ctx, probeItem)),
                "Site-keyed saveArtworkOverride resolves via ImmersivePoster.peekResolvedArtwork(siteKey='')");

        // Also resolves by titleKey even when videoId differs across sites
        Cms.Video otherSiteItem = new Cms.Video();
        otherSiteItem.id = "other_site_99";
        otherSiteItem.title = "庆余年";
        otherSiteItem.year = "2019";
        ImmersivePoster.ArtworkBundle bTitle =
                ImmersivePoster.peekResolvedArtwork(ctx, otherSiteItem);
        check(
                bTitle != null && "https://old.example.invalid/bg.jpg".equals(bTitle.backdropUrl),
                "Site-keyed saveArtworkOverride also indexes titleKey for cross-site lookup");

        // Updating override invalidates ARTWORK_BUNDLE_CACHE immediately
        SeriesScrapeStore.saveArtworkOverride(
                ctx,
                "wogg",
                "vod_42",
                "庆余年",
                "https://new.example.invalid/bg.jpg",
                "https://new.example.invalid/logo.png");
        ImmersivePoster.ArtworkBundle b2 = ImmersivePoster.peekResolvedArtwork(ctx, probeItem);
        check(
                b2 != null
                        && "https://new.example.invalid/bg.jpg".equals(b2.backdropUrl)
                        && "https://new.example.invalid/logo.png".equals(b2.logoUrl),
                "SeriesScrapeStore.saveArtworkOverride update invalidates ARTWORK_BUNDLE_CACHE immediately");

        // Removing override invalidates ARTWORK_BUNDLE_CACHE immediately
        SeriesScrapeStore.remove(ctx, "wogg", "vod_42", "庆余年");
        ImmersivePoster.ArtworkBundle b3 = ImmersivePoster.peekResolvedArtwork(ctx, probeItem);
        check(b3 == null, "SeriesScrapeStore.remove invalidates ARTWORK_BUNDLE_CACHE immediately");

        // TvSeriesScrapeDialog save + saveArtworkOverride(cand.title) sequence resolves cleanly
        SeriesScrapeStore.OverrideRecord dlgRec = new SeriesScrapeStore.OverrideRecord();
        dlgRec.matchedTitle = "三体";
        dlgRec.backdropUrl = "https://santi.example.invalid/bg.jpg";
        dlgRec.logoUrl = "https://santi.example.invalid/logo.png";
        SeriesScrapeStore.save(ctx, "wogg", "vod_55", "三体 4K", dlgRec);
        SeriesScrapeStore.saveArtworkOverride(
                ctx, "wogg", "vod_55", "三体", dlgRec.backdropUrl, dlgRec.logoUrl);
        Cms.Video santiItem = new Cms.Video();
        santiItem.id = "vod_55";
        santiItem.title = "三体";
        ImmersivePoster.ArtworkBundle bSanti = ImmersivePoster.peekResolvedArtwork(ctx, santiItem);
        check(
                bSanti != null
                        && "https://santi.example.invalid/bg.jpg".equals(bSanti.backdropUrl)
                        && "https://santi.example.invalid/logo.png".equals(bSanti.logoUrl),
                "TvSeriesScrapeDialog save + saveArtworkOverride(cand.title) resolves via peekResolvedArtwork");

        // Source checks for Reviewer Minor 1, 2, 3 & TvDetailHost refresh hook
        String tmdbSrc = readSrc(root, tvDir + "TvTmdbArtworkClient.java");
        String drawerSrc = readSrc(root, tvDir + "TvLiveChannelDrawer.java");
        String dockSrc = readSrc(root, tvDir + "HomeDock.java");
        check(
                !tmdbSrc.contains("new TvScrollView"),
                "TvTmdbArtworkClient avoids double-nested TvScrollView");
        check(
                drawerSrc.contains("drawer-epg-scroll"),
                "TvLiveChannelDrawer wraps middle EPG region in TvScrollView");
        check(
                hostSrc.contains("ui.refreshArtworkAfterScrapeUpdate(ov)")
                        && detSrc.contains("removeOnScrollChangedListener(backdropScrollSync)")
                        && miniSrc.contains("removeOnScrollChangedListener(scrimScrollSync)")
                        && dockSrc.contains("removeOnGlobalFocusChangeListener(dockFocusListener)")
                        && homeSrc.contains("removeOnScrollChangedListener(homeScrollListener)")
                        && homeSrc.contains("removeOnGlobalFocusChangeListener(homeFocusListener)"),
                "TvDetailHost refreshes artwork on scrape update & ViewTreeObserver listeners detach on exit");

        // 8. M7 Real-Device Visual Fixes: TvV17DetailScreen scroll below topbar & SettingsScreen
        // 110%/120% rail scroll
        int detTop100 = TvV17DetailScreen.computeScrollTopMarginPx(132);
        int detTop110 = TvV17DetailScreen.computeScrollTopMarginPx(145);
        int detTop120 = TvV17DetailScreen.computeScrollTopMarginPx(158);
        int inner100 = TvV17DetailScreen.computeInnerBreathingHeightPx(1080, 132, 2.0f);
        int inner110 = TvV17DetailScreen.computeInnerBreathingHeightPx(1080, 145, 2.2f);
        int inner120 = TvV17DetailScreen.computeInnerBreathingHeightPx(1080, 158, 2.4f);
        int innerTall = TvV17DetailScreen.computeInnerBreathingHeightPx(1080, 340, 2.4f);
        check(
                detTop100 == 132
                        && detTop110 == 145
                        && detTop120 == 158
                        && TvV17DetailScreen.computeScrollTopMarginPx(-5) == 0
                        && detTop100 + inner100
                                == TvV17DetailScreen.computeBreathingHeightPx(1080, 132, 2.0f)
                        && detTop110 + inner110
                                == TvV17DetailScreen.computeBreathingHeightPx(1080, 145, 2.2f)
                        && detTop120 + inner120
                                == TvV17DetailScreen.computeBreathingHeightPx(1080, 158, 2.4f)
                        && innerTall >= Math.round(12f * 2.4f),
                "TvV17DetailScreen clips scroll below topBarSafeInsetPx while preserving Hero top alignment at 100%/110%/120%");
        check(
                detSrc.contains("scrollLp.topMargin = computeScrollTopMarginPx(topBarSafeInsetPx);")
                        && detSrc.contains("if (scrollLp.topMargin != targetScrollTop)")
                        && detSrc.contains("scroll.setLayoutParams(scrollLp);")
                        && detSrc.contains("computeInnerBreathingHeightPx("),
                "TvV17DetailScreen keeps scrollLp.topMargin synchronized with topBarSafeInsetPx");

        int railViewport120 = SettingsScreen.computeLeftRailViewportHeightPx(816, 144, 19);
        check(
                railViewport120 == 653
                        && railViewport120 < Math.round(6 * 58 * 2.4f)
                        && SettingsScreen.computeLeftRailViewportHeightPx(100, 150, 20) == 0,
                "SettingsScreen computes non-negative scrollable rail budget beneath pinned footer at 120% scale");
        check(
                setSrc.contains("railScroll.setTag(\"tv-settings-left-rail-scroll\");")
                        && setSrc.contains(
                                "navigation.addView(railScroll, new LinearLayout.LayoutParams(-1, 0, 1f));")
                        && setSrc.contains(
                                "tvCategory(railList, spec.index, spec.title, spec.navTag);")
                        && setSrc.contains("brandFoot.setTag(\"tv-settings-brand-foot\");")
                        && setSrc.indexOf("navigation.addView(railScroll,")
                                < setSrc.indexOf("navigation.addView(brandFoot,"),
                "SettingsScreen wraps 6-category rail in weight=1f TvScrollView above pinned Marco Movie footer");

        System.out.println("ALL M6 INTEGRATION CHECKS PASSED (" + passed + " checks)");
    }
}
