// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.UiModeManager;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioManager;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.SystemClock;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.MultiFormatWriter;
import com.google.zxing.common.BitMatrix;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Android 4.0+ (API 14+) TV Lite Edition: TV-adapted multi-column poster grid, D-pad focus
 * navigation, line & episode group tabs, built-in remote search keyboard, watch history,
 * favorites, live TV, HTTPS media proxy, and auto-hiding playback OSD.
 */
public final class LiteActivity extends Activity {
    static final int COLOR_BG = 0xff101013;
    static final int COLOR_CARD = 0xff22232b;
    static final int COLOR_CARD_SUBTLE = 0xff1a1b22;
    static final int COLOR_BUTTON = 0xff28282f;
    static final int COLOR_BORDER = 0xff383a47;
    static final int COLOR_ACCENT = 0xff0a84ff;
    static final int COLOR_FOCUS = 0xfff5f5f7;
    static final int COLOR_TEXT = 0xffeeeef2;
    static final int COLOR_MUTED = 0xff9e9ea8;
    static final int EPISODE_GROUP_SIZE = 40;
    static final long OSD_AUTO_HIDE_MS = 4500L;
    static final String PREF_OFFICIAL_NOTICE_SEEN = "first_launch_official_notice_seen_v1";
    public static final String AUTHOR_SOCIAL_HANDLE = "PILIPALA来信";
    public static final String AUTHOR_SOCIAL_PLATFORMS = "小红书、B站、抖音、公众号、视频号";
    public static final String AUTHOR_SOCIAL_DISPLAY =
            AUTHOR_SOCIAL_HANDLE + "（" + AUTHOR_SOCIAL_PLATFORMS + "）";
    public static final String OFFICIAL_SITE_DISPLAY = "marcotv.wlj9919.top";
    public static final String OFFICIAL_SITE_URL = "https://marcotv.wlj9919.top";
    public static final String OFFICIAL_GROUP_URL = "https://marcotv.wlj9919.top/movie/#group";
    public static final String OFFICIAL_WARNING_TEXT =
            "下载软件请认准官网地址，以防不明渠道软件添加病毒等不良内容。";
    public static final String OFFICIAL_NOTICE_TITLE = "欢迎使用 Marco Movie Lite";
    public static final String OFFICIAL_NOTICE_MESSAGE =
            "作者各社媒账号名：\n"
                    + AUTHOR_SOCIAL_DISPLAY
                    + "\n\nMarco官网："
                    + OFFICIAL_SITE_DISPLAY
                    + "\n\n"
                    + OFFICIAL_WARNING_TEXT;

    final Handler ui = new Handler();
    final ThreadPoolExecutor io =
            new ThreadPoolExecutor(
                    3,
                    3,
                    0L,
                    TimeUnit.MILLISECONDS,
                    new LinkedBlockingQueue<Runnable>(16),
                    new ThreadPoolExecutor.DiscardOldestPolicy());
    Future<?> activeWork;
    ScrollView mainScroll;
    LinearLayout page;
    TextView status;
    ConfigServer pairing;
    LitePlayer player;
    com.pilipala.emby.EmbyLibrary.Reporter embyReporter;
    String playbackTitle = "";
    String playbackAddress = "";
    SurfaceView surface;
    SurfaceHolder activeSurfaceHolder;
    LiteCatalog.ResolvedPlay pendingResolvedPlay;
    FrameLayout playback;
    LinearLayout playerTopBar, playerBottomPanel, playerControlRow;
    TextView aspectBtnView, pauseResumeBtnView, proxyBtnView, switchLineBtnView, retryBtnView;
    TextView speedBtnView, skipBtnView, subtitleBtnView, danmakuBtnView;
    LiteSpecBadgeView playerBadgeView;
    TextView playerTitleView, playerSublineView, playerSubtitleView, playerEpgView;
    LiteDanmakuView playerDanmakuView;
    LiteSubtitleEngine activeSubtitleEngine;
    LiteLiveDrawer liveDrawer;
    final LiteLiveEpg liveEpg = new LiteLiveEpg();
    List<LiteCatalog.LiveGroup> lastLoadedLiveGroups = Collections.emptyList();
    int lastLiveFocusChannelIndex = -1;
    String activeLiveEpgUrl = "";
    int hudStyle = 0;
    float playbackSpeed = 1.0f;
    boolean subtitleEnabled = true;
    boolean danmakuEnabled = true;
    int autoRecoveryHops = 0;
    boolean autoProxyRetried = false;
    boolean introSkippedForSession = false;
    boolean outroSkippedForSession = false;
    String pendingHistoryFallbackTitle = "";
    String pendingDanmakuUrl = "";
    String pendingSubtitleUrl = "";
    Map<String, LiteSourceHealth.ProbeResult> lastHealthResults = Collections.emptyMap();
    TextView currentSiteNavPill;
    int videoWidth, videoHeight, aspectMode;
    java.util.List<LiteCatalog.Site> sites = new ArrayList<LiteCatalog.Site>();
    LiteCatalog.Site selected;
    java.util.List<LiteCatalog.Category> categories = new ArrayList<LiteCatalog.Category>();
    String categoriesSiteId = "";
    volatile int epoch;
    volatile boolean ready, dead;
    boolean playbackFailed;
    Runnable pendingSlowPrepareTask;
    AlertDialog activeInPlayerDialog;
    AlertDialog activeRecordSourceDialog;
    AlertDialog activeOfficialNoticeDialog;
    PlaybackSession activeSession;
    PlaybackSession lastSuspendedSession;
    int playbackSessionSeq;
    JSONObject currentDetail;
    int activeDetailLine;
    int activeEpisodeGroup;
    boolean episodeReversed;
    List<EpisodeItem> currentLineEpisodes = new ArrayList<EpisodeItem>();
    int playingEpisodeIndex = -1;
    LiteCatalog.LiveGroup playingLiveGroup;
    int lastLiveSourceIndex;
    int lastLiveGroupIndex;
    int playingLiveChannelIndex = -1;
    int playingLiveUrlIndex = 0;
    Map<String, String> playingLiveSourceHeaders = Collections.emptyMap();
    final Object importLock = new Object();
    boolean homeVisible, inPlayback, backgrounded, inDetail, inCastPlayback;
    String currentPageKind = "";
    DetailOrigin detailOrigin;
    List<View> lastRenderedCards = new ArrayList<View>();
    int lastRestoredFocusIndex = -1;
    String loadedConfigSignature = "";
    LiteCast castServer;
    WifiManager.MulticastLock castMulticastLock;
    boolean castMuted;
    int castSavedVolume = -1;
    TextView castStatusView;
    String selectedSiteGroup = "";
    String lastQuery = "", lastCategory = "";
    int lastPage = 1;
    SeekBar timeline;
    TextView clockView;
    boolean touchSeeking, sliderSeeking;
    int lastUserSeekMs = -1;
    long lastUserSeekAt;
    long lastUpKeyAt;
    int upKeyStreak;
    volatile boolean syncInFlight;
    boolean exitPushSubmitted;
    long lastAutoPushMs;
    final Runnable autoPushTask =
            new Runnable() {
                public void run() {
                    if (!dead) runBackgroundWebdavSync(true);
                }
            };

    static final class PlayLine {
        final String name;
        final String rawFrom;
        final List<EpisodeItem> episodes;
        final boolean directStream;

        PlayLine(String name, String rawFrom, List<EpisodeItem> episodes, boolean directStream) {
            this.name = name;
            this.rawFrom = rawFrom == null ? "" : rawFrom;
            this.episodes =
                    episodes == null
                            ? Collections.<EpisodeItem>emptyList()
                            : Collections.unmodifiableList(new ArrayList<EpisodeItem>(episodes));
            this.directStream = directStream;
        }
    }

    static final class EpisodeItem {
        final String name;
        final String url;
        final int originalIndex;

        EpisodeItem(String name, String url, int originalIndex) {
            this.name = name;
            this.url = url;
            this.originalIndex = originalIndex;
        }
    }

    static final class DetailOrigin {
        static final int KIND_HOME = 0;
        static final int KIND_CATALOG = 1;
        static final int KIND_GLOBAL_SEARCH = 2;
        static final int KIND_HISTORY = 3;
        static final int KIND_FAVORITES = 4;

        final int kind;
        final int scrollY;
        final int focusIndex;
        final String focusSiteKey;
        final String focusSiteApi;
        final String focusVodId;
        final LiteCatalog.Site catalogSite;
        final List<LiteCatalog.Category> catalogCategories;
        final String catalogKeyword;
        final String catalogCategoryId;
        final int catalogPage;
        final int catalogPageCount;
        final List<JSONObject> catalogItems;
        final String searchKeyword;
        final List<JSONObject> searchItems;
        final List<LiteCatalog.Site> searchSites;
        final String searchSummary;

        private DetailOrigin(
                int kind,
                int scrollY,
                int focusIndex,
                String focusSiteKey,
                String focusSiteApi,
                String focusVodId,
                LiteCatalog.Site catalogSite,
                List<LiteCatalog.Category> catalogCategories,
                String catalogKeyword,
                String catalogCategoryId,
                int catalogPage,
                int catalogPageCount,
                List<JSONObject> catalogItems,
                String searchKeyword,
                List<JSONObject> searchItems,
                List<LiteCatalog.Site> searchSites,
                String searchSummary) {
            this.kind = kind;
            this.scrollY = Math.max(0, scrollY);
            this.focusIndex = focusIndex;
            this.focusSiteKey = focusSiteKey == null ? "" : focusSiteKey;
            this.focusSiteApi = focusSiteApi == null ? "" : focusSiteApi;
            this.focusVodId = focusVodId == null ? "" : focusVodId;
            this.catalogSite = catalogSite;
            this.catalogCategories =
                    catalogCategories == null
                            ? Collections.<LiteCatalog.Category>emptyList()
                            : Collections.unmodifiableList(
                                    new ArrayList<LiteCatalog.Category>(catalogCategories));
            this.catalogKeyword = catalogKeyword == null ? "" : catalogKeyword;
            this.catalogCategoryId = catalogCategoryId == null ? "" : catalogCategoryId;
            this.catalogPage = Math.max(1, catalogPage);
            this.catalogPageCount = Math.max(1, catalogPageCount);
            this.catalogItems =
                    catalogItems == null
                            ? Collections.<JSONObject>emptyList()
                            : Collections.unmodifiableList(new ArrayList<JSONObject>(catalogItems));
            this.searchKeyword = searchKeyword == null ? "" : searchKeyword;
            this.searchItems =
                    searchItems == null
                            ? Collections.<JSONObject>emptyList()
                            : Collections.unmodifiableList(new ArrayList<JSONObject>(searchItems));
            this.searchSites =
                    searchSites == null
                            ? Collections.<LiteCatalog.Site>emptyList()
                            : Collections.unmodifiableList(
                                    new ArrayList<LiteCatalog.Site>(searchSites));
            this.searchSummary = searchSummary == null ? "" : searchSummary;
        }

        static DetailOrigin forSimple(int kind, int scrollY, int focusIndex) {
            return new DetailOrigin(
                    kind,
                    scrollY,
                    focusIndex,
                    "",
                    "",
                    "",
                    null,
                    null,
                    "",
                    "",
                    1,
                    1,
                    null,
                    "",
                    null,
                    null,
                    "");
        }

        static DetailOrigin forRecord(
                int kind,
                int scrollY,
                int focusIndex,
                String siteKey,
                String siteApi,
                String vodId) {
            return new DetailOrigin(
                    kind,
                    scrollY,
                    focusIndex,
                    siteKey,
                    siteApi,
                    vodId,
                    null,
                    null,
                    "",
                    "",
                    1,
                    1,
                    null,
                    "",
                    null,
                    null,
                    "");
        }

        static DetailOrigin forCatalog(
                int scrollY,
                int focusIndex,
                LiteCatalog.Site site,
                List<LiteCatalog.Category> cats,
                String keyword,
                String categoryId,
                int page,
                int pageCount,
                List<JSONObject> items) {
            return new DetailOrigin(
                    KIND_CATALOG,
                    scrollY,
                    focusIndex,
                    "",
                    "",
                    "",
                    site,
                    cats,
                    keyword,
                    categoryId,
                    page,
                    pageCount,
                    items,
                    "",
                    null,
                    null,
                    "");
        }

        static DetailOrigin forGlobalSearch(
                int scrollY,
                int focusIndex,
                String keyword,
                List<JSONObject> items,
                List<LiteCatalog.Site> itemSites,
                String summary) {
            return new DetailOrigin(
                    KIND_GLOBAL_SEARCH,
                    scrollY,
                    focusIndex,
                    "",
                    "",
                    "",
                    null,
                    null,
                    "",
                    "",
                    1,
                    1,
                    null,
                    keyword,
                    items,
                    itemSites,
                    summary);
        }
    }

    static final class SiteSearchOutcome {
        final LiteCatalog.Site site;
        final boolean succeeded;
        final List<JSONObject> items;
        final String error;

        SiteSearchOutcome(
                LiteCatalog.Site site, boolean succeeded, List<JSONObject> items, String error) {
            this.site = site;
            this.succeeded = succeeded;
            this.items =
                    items == null
                            ? Collections.<JSONObject>emptyList()
                            : Collections.unmodifiableList(new ArrayList<JSONObject>(items));
            this.error = error == null ? "" : error;
        }
    }

    public static String formatSearchEntryScope(
            int totalEligibleStandard,
            int embyCount,
            int unsupportedCount,
            int nonSearchableCount) {
        int capped = Math.min(12, Math.max(0, totalEligibleStandard));
        StringBuilder sb = new StringBuilder();
        if (totalEligibleStandard > 0) {
            sb.append("全站聚合搜索范围：")
                    .append(
                            totalEligibleStandard > capped
                                    ? ("前 " + capped + "/" + totalEligibleStandard + " 个")
                                    : (capped + " 个"))
                    .append("标准 CMS 源（最多 12 源、4 并发、每源 8 条）");
        } else {
            sb.append("当前无可用于全站聚合搜索的标准 CMS 源");
        }
        if (embyCount > 0) {
            sb.append("；另有 ")
                    .append(embyCount)
                    .append(" 个 Emby 媒体库（不参与聚合搜索，请进入对应 Emby 库内搜索）");
        }
        if (unsupportedCount > 0) {
            sb.append("；已跳过 ")
                    .append(unsupportedCount)
                    .append(" 个需外部 Spider/JAR/JS/Python 或网盘插件的源");
        }
        if (nonSearchableCount > 0) {
            sb.append("；另有 ")
                    .append(nonSearchableCount)
                    .append(" 个源关闭了搜索");
        }
        sb.append("。");
        return sb.toString();
    }

    public static String formatGlobalSearchSummary(
            String keyword,
            int totalEligibleStandard,
            int searchedCount,
            int succeededCount,
            int failedCount,
            List<String> failedSiteNames,
            int resultCount,
            int embyCount,
            int unsupportedCount) {
        String kw = keyword == null ? "" : keyword.trim();
        StringBuilder failedPreview = new StringBuilder();
        if (failedSiteNames != null && !failedSiteNames.isEmpty()) {
            int limit = Math.min(3, failedSiteNames.size());
            for (int i = 0; i < limit; i++) {
                if (i > 0) failedPreview.append("、");
                failedPreview.append(failedSiteNames.get(i));
            }
            if (failedSiteNames.size() > limit) {
                failedPreview.append(" 等 ").append(failedSiteNames.size()).append(" 个");
            }
        }
        StringBuilder sb = new StringBuilder();
        if (searchedCount > 0 && failedCount >= searchedCount) {
            sb.append("全站搜索全部失败（共请求 ")
                    .append(searchedCount)
                    .append(" 个标准源，均未响应");
            if (failedPreview.length() > 0) {
                sb.append("：").append(failedPreview);
            }
            sb.append("），请检查网络或片源状态");
        } else if (resultCount == 0 && failedCount == 0) {
            sb.append("未检索到「")
                    .append(kw)
                    .append("」相关结果（已检索 ")
                    .append(searchedCount)
                    .append(" 个标准源，全部响应正常、确实零命中）");
        } else if (resultCount == 0) {
            sb.append("未检索到「")
                    .append(kw)
                    .append("」相关结果（已检索 ")
                    .append(searchedCount)
                    .append(" 个标准源：")
                    .append(succeededCount)
                    .append(" 个正常无命中，")
                    .append(failedCount)
                    .append(" 个失败");
            if (failedPreview.length() > 0) {
                sb.append("：").append(failedPreview);
            }
            sb.append("）");
        } else if (failedCount == 0) {
            sb.append("已检索 ")
                    .append(searchedCount)
                    .append(" 个标准源（全部成功），共找到 ")
                    .append(resultCount)
                    .append(" 条结果");
        } else {
            sb.append("已检索 ")
                    .append(searchedCount)
                    .append(" 个标准源（")
                    .append(succeededCount)
                    .append(" 个成功，")
                    .append(failedCount)
                    .append(" 个失败");
            if (failedPreview.length() > 0) {
                sb.append("：").append(failedPreview);
            }
            sb.append("），共找到 ")
                    .append(resultCount)
                    .append(" 条结果");
        }
        if (totalEligibleStandard > searchedCount && searchedCount > 0) {
            sb.append(" · 范围：前 ")
                    .append(searchedCount)
                    .append("/")
                    .append(totalEligibleStandard)
                    .append(" 源（上限 12 源）");
        }
        if (embyCount > 0) {
            sb.append(" · 未含 ")
                    .append(embyCount)
                    .append(" 个 Emby 库（请进对应库内搜索）");
        }
        if (unsupportedCount > 0) {
            sb.append(" · 跳过 ")
                    .append(unsupportedCount)
                    .append(" 个插件/脚本源");
        }
        return sb.toString();
    }

    static final class PlaybackSession {
        static final int KIND_VOD = 0;
        static final int KIND_LIVE = 1;
        static final int KIND_CAST = 2;

        final int kind;
        final int generation;
        final String streamUrl;
        final String playbackIdentity;
        final String displayTitle;
        final Map<String, String> headers;
        // Immutable VOD metadata snapshot
        final String siteKey;
        final String siteName;
        final String siteApi;
        final String vodId;
        final String vodName;
        final String vodPic;
        final String lineName;
        final String lineFrom;
        final int lineIndex;
        final String epName;
        final String epUrl;
        final int epIndex;
        final List<EpisodeItem> lineEpisodes;
        final boolean embySource;
        int carryResumeMs;
        // Immutable Live metadata snapshot
        final LiteCatalog.LiveGroup liveGroup;
        final int liveSourceIndex;
        final int liveGroupIndex;
        final int liveChannelIndex;
        final int liveUrlIndex;
        final Map<String, String> liveSourceHeaders;

        private PlaybackSession(
                int kind,
                int generation,
                String streamUrl,
                String playbackIdentity,
                String displayTitle,
                Map<String, String> headers,
                String siteKey,
                String siteName,
                String siteApi,
                String vodId,
                String vodName,
                String vodPic,
                String lineName,
                String lineFrom,
                int lineIndex,
                String epName,
                String epUrl,
                int epIndex,
                List<EpisodeItem> lineEpisodes,
                boolean embySource,
                LiteCatalog.LiveGroup liveGroup,
                int liveSourceIndex,
                int liveGroupIndex,
                int liveChannelIndex,
                int liveUrlIndex,
                Map<String, String> liveSourceHeaders) {
            this.kind = kind;
            this.generation = generation;
            this.streamUrl = streamUrl == null ? "" : streamUrl;
            this.playbackIdentity = playbackIdentity == null ? "" : playbackIdentity;
            this.displayTitle = displayTitle == null ? "" : displayTitle;
            this.headers =
                    headers == null || headers.isEmpty()
                            ? Collections.<String, String>emptyMap()
                            : Collections.unmodifiableMap(
                                    new LinkedHashMap<String, String>(headers));
            this.siteKey = siteKey == null ? "" : siteKey;
            this.siteName = siteName == null ? "" : siteName;
            this.siteApi = siteApi == null ? "" : siteApi;
            this.vodId = vodId == null ? "" : vodId;
            this.vodName = vodName == null ? "" : vodName;
            this.vodPic = vodPic == null ? "" : vodPic;
            this.lineName = lineName == null ? "" : lineName;
            this.lineFrom = lineFrom == null ? "" : lineFrom;
            this.lineIndex = Math.max(0, lineIndex);
            this.epName = epName == null ? "" : epName;
            this.epUrl = epUrl == null ? "" : epUrl;
            this.epIndex = epIndex;
            this.lineEpisodes =
                    lineEpisodes == null || lineEpisodes.isEmpty()
                            ? Collections.<EpisodeItem>emptyList()
                            : Collections.unmodifiableList(
                                    new ArrayList<EpisodeItem>(lineEpisodes));
            this.embySource = embySource;
            this.liveGroup = liveGroup;
            this.liveSourceIndex = liveSourceIndex;
            this.liveGroupIndex = liveGroupIndex;
            this.liveChannelIndex = liveChannelIndex;
            this.liveUrlIndex = liveUrlIndex;
            this.liveSourceHeaders =
                    liveSourceHeaders == null || liveSourceHeaders.isEmpty()
                            ? Collections.<String, String>emptyMap()
                            : Collections.unmodifiableMap(
                                    new LinkedHashMap<String, String>(liveSourceHeaders));
        }

        static PlaybackSession forVod(
                int generation,
                String streamUrl,
                String identity,
                String epName,
                Map<String, String> headers,
                LiteCatalog.Site site,
                JSONObject detail,
                String lineName,
                int lineIndex,
                int epIndex,
                List<EpisodeItem> lineEpisodes) {
            String derivedFrom = "";
            if (detail != null && lineIndex >= 0) {
                List<PlayLine> extracted = extractPlayLines(detail, "");
                if (lineIndex < extracted.size()) {
                    PlayLine pl = extracted.get(lineIndex);
                    if (lineName == null
                            || lineName.length() == 0
                            || lineName.equals(pl.name)
                            || lineName.equals(pl.rawFrom)) {
                        derivedFrom = pl.rawFrom;
                    }
                }
            }
            return forVod(
                    generation,
                    streamUrl,
                    identity,
                    epName,
                    headers,
                    site,
                    detail,
                    lineName,
                    derivedFrom,
                    lineIndex,
                    epIndex,
                    lineEpisodes);
        }

        static PlaybackSession forVod(
                int generation,
                String streamUrl,
                String identity,
                String epName,
                Map<String, String> headers,
                LiteCatalog.Site site,
                JSONObject detail,
                String lineName,
                String lineFrom,
                int lineIndex,
                int epIndex,
                List<EpisodeItem> lineEpisodes) {
            String sKey = site != null && site.key != null ? site.key : "";
            String sName = site != null && site.name != null ? site.name : "";
            String sApi = site != null && site.api != null ? site.api : "";
            String vId = detail != null ? detail.optString("vod_id", "") : "";
            String vName = detail != null ? detail.optString("vod_name", epName) : epName;
            String vPic = detail != null ? detail.optString("vod_pic", "") : "";
            boolean isEmby = sApi.startsWith(com.pilipala.emby.EmbyLibrary.PREFIX);
            return new PlaybackSession(
                    KIND_VOD,
                    generation,
                    streamUrl,
                    identity,
                    epName,
                    headers,
                    sKey,
                    sName,
                    sApi,
                    vId,
                    vName,
                    vPic,
                    lineName,
                    lineFrom,
                    lineIndex,
                    epName,
                    identity,
                    epIndex,
                    lineEpisodes,
                    isEmby,
                    null,
                    0,
                    0,
                    -1,
                    0,
                    null);
        }

        static PlaybackSession forLive(
                int generation,
                String streamUrl,
                String title,
                Map<String, String> headers,
                LiteCatalog.LiveGroup group,
                int sourceIndex,
                int groupIndex,
                int channelIndex,
                int urlIndex,
                Map<String, String> sourceHeaders) {
            return new PlaybackSession(
                    KIND_LIVE,
                    generation,
                    streamUrl,
                    streamUrl,
                    title,
                    headers,
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    0,
                    "",
                    "",
                    -1,
                    null,
                    false,
                    group,
                    sourceIndex,
                    groupIndex,
                    channelIndex,
                    urlIndex,
                    sourceHeaders);
        }

        static PlaybackSession forCast(
                int generation,
                String streamUrl,
                String title,
                Map<String, String> headers) {
            return new PlaybackSession(
                    KIND_CAST,
                    generation,
                    streamUrl,
                    streamUrl,
                    title,
                    headers,
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    "",
                    0,
                    "",
                    "",
                    -1,
                    null,
                    false,
                    null,
                    0,
                    0,
                    -1,
                    0,
                    null);
        }
    }

    public static LiteStore.HistoryEntry buildHistoryEntryForSession(
            PlaybackSession session, int posMs, int durMs, long updatedAt) {
        if (session == null
                || session.kind != PlaybackSession.KIND_VOD
                || session.vodId.length() == 0
                || session.epUrl.length() == 0) {
            return null;
        }
        int adjustedPos = posMs;
        if (durMs > 0 && adjustedPos >= durMs * 0.95) adjustedPos = 0;
        LiteStore.HistoryEntry entry = new LiteStore.HistoryEntry();
        entry.siteKey = session.siteKey;
        entry.siteName = session.siteName;
        entry.siteApi = session.siteApi;
        entry.vodId = session.vodId;
        entry.vodName = session.vodName.length() > 0 ? session.vodName : session.epName;
        entry.vodPic = session.vodPic;
        entry.lineName = session.lineName;
        entry.lineFrom = session.lineFrom;
        entry.lineIndex = session.lineIndex;
        entry.epName = session.epName;
        entry.epUrl = session.epUrl;
        entry.epIndex = Math.max(0, session.epIndex);
        entry.positionMs = Math.max(0, adjustedPos);
        entry.durationMs = Math.max(0, durMs);
        entry.updatedAt = updatedAt > 0L ? updatedAt : System.currentTimeMillis();
        return entry;
    }

    public static boolean shouldAutoAdvanceNextEpisode(PlaybackSession session) {
        return session != null
                && session.kind == PlaybackSession.KIND_VOD
                && !session.lineEpisodes.isEmpty()
                && session.epIndex >= 0
                && session.epIndex + 1 < session.lineEpisodes.size();
    }

    final Runnable hideOsdTask =
            new Runnable() {
                public void run() {
                    if (dead || !inPlayback || !ready) return;
                    if (touchSeeking || sliderSeeking) {
                        scheduleOsdHide();
                        return;
                    }
                    setOsdVisibility(View.GONE);
                }
            };

    final Runnable clockTick =
            new Runnable() {
                public void run() {
                    if (dead || !inPlayback || player == null) return;
                    if (ready && !touchSeeking && !sliderSeeking) {
                        try {
                            int pos = player.getCurrentPosition(), dur = player.getDuration();
                            if (embyReporter != null)
                                embyReporter.update(pos, !player.isPlaying());
                            if (lastUserSeekMs >= 0
                                    && SystemClock.uptimeMillis() - lastUserSeekAt < 1500)
                                pos = lastUserSeekMs;
                            else lastUserSeekMs = -1;
                            if (timeline != null && dur > 0) {
                                timeline.setMax(dur);
                                timeline.setProgress(Math.max(0, Math.min(dur, pos)));
                            }
                            if (clockView != null)
                                clockView.setText(formatTime(pos) + " / " + formatTime(dur));
                            if (playerSubtitleView != null) {
                                if (subtitleEnabled && activeSubtitleEngine != null) {
                                    String sub = activeSubtitleEngine.textAt(pos);
                                    playerSubtitleView.setText(sub);
                                    playerSubtitleView.setVisibility(
                                            sub.length() > 0 ? View.VISIBLE : View.GONE);
                                } else {
                                    playerSubtitleView.setVisibility(View.GONE);
                                }
                            }
                            if (playerDanmakuView != null && danmakuEnabled) {
                                playerDanmakuView.updatePosition(pos);
                            }
                            if (activeSession != null
                                    && activeSession.kind == PlaybackSession.KIND_VOD
                                    && !outroSkippedForSession
                                    && dur > 0
                                    && shouldAutoAdvanceNextEpisode(activeSession)) {
                                LiteSkipStore.Rule skipRule =
                                        LiteSkipStore.getRule(
                                                LiteActivity.this,
                                                activeSession.siteKey,
                                                activeSession.vodId);
                                if (LiteSkipStore.shouldSkipOutro(skipRule, pos, dur)) {
                                    outroSkippedForSession = true;
                                    if (status != null) status.setText("已自动跳过片尾，切换下一集…");
                                    playNextEpisodeFromSession(activeSession);
                                    return;
                                }
                            }
                        } catch (Exception ignored) {
                        }
                    }
                    ui.postDelayed(this, playerDanmakuView != null && danmakuEnabled && playerDanmakuView.count() > 0 ? 120 : 500);
                }
            };

    interface Job {
        void run() throws Exception;
    }

    @Override
    public void onCreate(Bundle state) {
        super.onCreate(state);
        aspectMode = getPreferences(0).getInt("aspect_mode", 0);
        hudStyle = getPreferences(0).getInt("hud_style", 0);
        subtitleEnabled = getPreferences(0).getBoolean("subtitle_enabled", true);
        danmakuEnabled = getPreferences(0).getBoolean("danmaku_enabled", true);
        LiteCspEngine.attachActivity(this);
        LiteCspEngine.setMediaCallback(
                new LiteCspEngine.PluginMediaCallback() {
                    @Override
                    public void onDanmaku(final String urlOrPath) {
                        if (urlOrPath != null && urlOrPath.length() > 0) {
                            loadDanmakuAsync(urlOrPath, null);
                        }
                    }

                    @Override
                    public void onSubtitle(final String urlOrPath) {
                        if (urlOrPath != null && urlOrPath.length() > 0) {
                            loadSubtitleAsync(urlOrPath, null);
                        }
                    }
                });
        io.execute(
                new Runnable() {
                    public void run() {
                        try {
                            LiteCacheManager.enforceAutoLimit(getApplicationContext());
                        } catch (Throwable ignored) {
                        }
                    }
                });
        String crashedSite = getPreferences(0).getString("loading_site", "");
        if (crashedSite != null && crashedSite.length() > 0) {
            getPreferences(0)
                    .edit()
                    .putString("loading_site", "")
                    .putString("selected_site", "")
                    .commit();
        }
        home();
        syncCastServer();
        if (LiteStore.isHistoryCorrupted(this) && status != null) {
            status.setText("观看历史数据损坏，已自动备份至本地。");
        } else if (crashedSite != null && crashedSite.length() > 0 && status != null) {
            status.setText("上次加载片源时异常退出，已自动重置片源选择。");
        }
        if (isWebdavConfigured() && getPreferences(0).getBoolean("webdav_auto", true)) {
            runBackgroundWebdavSync(true);
        }
        maybeShowFirstLaunchOfficialNotice();
    }

    int dp(int n) {
        return (int) (n * getResources().getDisplayMetrics().density + .5f);
    }

    int screenWidthDp() {
        int w = getResources().getDisplayMetrics().widthPixels;
        float d = getResources().getDisplayMetrics().density;
        return d > 0 ? (int) (w / d) : 640;
    }

    boolean isTvOrLandscape() {
        try {
            UiModeManager um = (UiModeManager) getSystemService(Context.UI_MODE_SERVICE);
            if (um != null
                    && um.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION) {
                return true;
            }
        } catch (Throwable ignored) {
        }
        int w = getResources().getDisplayMetrics().widthPixels;
        int h = getResources().getDisplayMetrics().heightPixels;
        return w >= h || screenWidthDp() >= 560;
    }

    int posterColumns() {
        int w = screenWidthDp();
        if (w >= 860) return 5;
        if (w >= 560) return 4;
        if (w >= 380) return 3;
        return 2;
    }

    int siteColumns() {
        if (!isTvOrLandscape()) return 1;
        return screenWidthDp() >= 760 ? 3 : 2;
    }

    int episodeColumns(List<EpisodeItem> list) {
        int maxLen = 0;
        for (int i = 0; i < Math.min(list.size(), 20); i++) {
            maxLen = Math.max(maxLen, list.get(i).name.length());
        }
        if (isTvOrLandscape()) {
            if (maxLen > 14) return 3;
            return screenWidthDp() >= 800 ? 5 : 4;
        }
        return maxLen > 10 ? 2 : 3;
    }

    static String formatTime(int ms) {
        int total = Math.max(0, ms / 1000),
                s = total % 60,
                m = (total / 60) % 60,
                h = total / 3600;
        return h > 0
                ? String.format(Locale.US, "%d:%02d:%02d", h, m, s)
                : String.format(Locale.US, "%02d:%02d", m, s);
    }

    static String aspectLabel(int mode) {
        switch (mode % 4) {
            case 1:
                return "铺满";
            case 2:
                return "16:9";
            case 3:
                return "4:3";
            default:
                return "适应";
        }
    }

    static String proxyModeLabel(int mode) {
        switch (mode % 3) {
            case LiteMediaProxy.MODE_ALWAYS:
                return "始终开启";
            case LiteMediaProxy.MODE_OFF:
                return "关闭";
            default:
                return "自动(HTTPS/HLS)";
        }
    }

    public static int computeLongPressSeekStepMs(int repeatCount) {
        if (repeatCount <= 0) return 15000;
        if (repeatCount <= 3) return 25000;
        if (repeatCount <= 7) return 45000;
        if (repeatCount <= 12) return 75000;
        return 120000;
    }

    public static int[] computeAspectDimensions(
            int containerW, int containerH, int videoW, int videoH, int aspectMode) {
        if (containerW <= 0 || containerH <= 0) return new int[] {containerW, containerH};
        int mode = ((aspectMode % 4) + 4) % 4;
        if (mode == 1) {
            return new int[] {containerW, containerH};
        }
        double targetRatio;
        if (mode == 2) {
            targetRatio = 16.0 / 9.0;
        } else if (mode == 3) {
            targetRatio = 4.0 / 3.0;
        } else {
            if (videoW <= 0 || videoH <= 0) return new int[] {containerW, containerH};
            targetRatio = (double) videoW / videoH;
        }
        double containerRatio = (double) containerW / containerH;
        int outW, outH;
        if (containerRatio > targetRatio) {
            outH = containerH;
            outW = Math.max(1, (int) Math.round(outH * targetRatio));
        } else {
            outW = containerW;
            outH = Math.max(1, (int) Math.round(outW / targetRatio));
        }
        return new int[] {outW, outH};
    }

    TextView text(String value, int size) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(COLOR_TEXT);
        t.setPadding(dp(8), dp(8), dp(8), dp(8));
        return t;
    }

    void cancelWork() {
        if (activeWork != null) {
            activeWork.cancel(true);
            activeWork = null;
        }
        io.purge();
        LiteCatalog.cancelAll();
    }

    void cancelSlowPrepareTimer() {
        if (pendingSlowPrepareTask != null) {
            ui.removeCallbacks(pendingSlowPrepareTask);
            pendingSlowPrepareTask = null;
        }
    }

    void dismissActiveInPlayerDialog() {
        if (activeInPlayerDialog != null) {
            try {
                if (activeInPlayerDialog.isShowing()) {
                    activeInPlayerDialog.dismiss();
                }
            } catch (Throwable ignored) {
            }
            activeInPlayerDialog = null;
        }
    }

    void dismissActiveRecordSourceDialog() {
        if (activeRecordSourceDialog != null) {
            try {
                if (activeRecordSourceDialog.isShowing()) {
                    activeRecordSourceDialog.dismiss();
                }
            } catch (Throwable ignored) {
            }
            activeRecordSourceDialog = null;
        }
    }

    void dismissActiveOfficialNoticeDialog() {
        if (activeOfficialNoticeDialog != null) {
            try {
                if (activeOfficialNoticeDialog.isShowing()) {
                    activeOfficialNoticeDialog.dismiss();
                }
            } catch (Throwable ignored) {
            }
            activeOfficialNoticeDialog = null;
        }
    }

    public static boolean shouldShowFirstLaunchOfficialNotice(boolean alreadySeen) {
        return !alreadySeen;
    }

    void base(String title) {
        epoch++;
        ui.removeCallbacks(clockTick);
        ui.removeCallbacks(hideOsdTask);
        cancelSlowPrepareTimer();
        dismissActiveInPlayerDialog();
        dismissActiveRecordSourceDialog();
        dismissActiveOfficialNoticeDialog();
        cancelWork();
        closePairing();
        release();
        homeVisible = false;
        inDetail = false;
        inPlayback = false;
        inCastPlayback = false;
        currentPageKind = "";
        lastRenderedCards = new ArrayList<View>();
        lastRestoredFocusIndex = -1;
        playbackFailed = false;
        activeSurfaceHolder = null;
        pendingResolvedPlay = null;
        castStatusView = null;
        currentSiteNavPill = null;
        switchLineBtnView = null;
        retryBtnView = null;
        playingLiveGroup = null;
        playingLiveSourceHeaders = Collections.emptyMap();
        mainScroll = new ScrollView(this);
        mainScroll.setFillViewport(true);
        mainScroll.setBackgroundColor(COLOR_BG);
        page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        int hPad = isTvOrLandscape() ? dp(28) : dp(16);
        page.setPadding(hPad, dp(14), hPad, dp(28));
        mainScroll.addView(page);
        setContentView(mainScroll);
        addTopHeader(title);
        status = text("", 14);
        status.setTextColor(COLOR_MUTED);
        page.addView(status);
    }

    void updateCurrentSiteNavPill() {
        if (currentSiteNavPill == null) return;
        if (selected != null && selected.supported) {
            currentSiteNavPill.setVisibility(View.VISIBLE);
            currentSiteNavPill.setText("当前：" + truncate(selected.name, 8));
        } else {
            currentSiteNavPill.setVisibility(View.GONE);
            currentSiteNavPill.setText("当前源");
        }
    }

    void addTopHeader(String title) {
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(0, 0, 0, dp(4));

        TextView titleView = text(title, isTvOrLandscape() ? 24 : 20);
        titleView.setTypeface(null, Typeface.BOLD);
        header.addView(titleView, new LinearLayout.LayoutParams(0, -2, 1f));

        HorizontalScrollView navScroll = new HorizontalScrollView(this);
        navScroll.setHorizontalScrollBarEnabled(false);
        LinearLayout navRow = new LinearLayout(this);
        navRow.setOrientation(LinearLayout.HORIZONTAL);
        navRow.setGravity(Gravity.CENTER_VERTICAL);
        navScroll.addView(navRow);

        addNavPill(
                navRow,
                "首页片源",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
        currentSiteNavPill =
                addNavPill(
                        navRow,
                        selected != null && selected.supported
                                ? ("当前：" + truncate(selected.name, 8))
                                : "当前源",
                        new Runnable() {
                            public void run() {
                                catalog("", "", 1);
                            }
                        });
        updateCurrentSiteNavPill();
        addNavPill(
                navRow,
                "搜索",
                new Runnable() {
                    public void run() {
                        search();
                    }
                });
        addNavPill(
                navRow,
                "直播",
                new Runnable() {
                    public void run() {
                        livePage();
                    }
                });
        addNavPill(
                navRow,
                "投屏",
                new Runnable() {
                    public void run() {
                        castPage();
                    }
                });
        addNavPill(
                navRow,
                "历史",
                new Runnable() {
                    public void run() {
                        historyPage();
                    }
                });
        addNavPill(
                navRow,
                "收藏",
                new Runnable() {
                    public void run() {
                        favoritesPage();
                    }
                });
        addNavPill(
                navRow,
                "同步",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
        addNavPill(
                navRow,
                "配置",
                new Runnable() {
                    public void run() {
                        configure();
                    }
                });
        addNavPill(
                navRow,
                "设置",
                new Runnable() {
                    public void run() {
                        settingsPage();
                    }
                });
        header.addView(navScroll, new LinearLayout.LayoutParams(-2, -2));
        page.addView(header, new LinearLayout.LayoutParams(-1, -2));
    }

    TextView addNavPill(LinearLayout row, String label, final Runnable action) {
        final TextView pill = text(label, 14);
        pill.setPadding(dp(12), dp(6), dp(12), dp(6));
        pill.setGravity(Gravity.CENTER);
        pill.setSingleLine(true);
        pill.setFocusable(true);
        pill.setClickable(true);
        styleChip(pill, false, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(36));
        lp.setMargins(dp(3), dp(2), dp(3), dp(2));
        pill.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        styleChip(pill, false, focus);
                    }
                });
        pill.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        action.run();
                    }
                });
        row.addView(pill, lp);
        return pill;
    }

    static String truncate(String s, int maxChars) {
        if (s == null) return "";
        String t = s.trim();
        return t.length() <= maxChars ? t : t.substring(0, maxChars) + "…";
    }

    void button(String title, final Runnable action) {
        final TextView b = text(title, 17);
        b.setGravity(Gravity.CENTER);
        b.setFocusable(true);
        b.setClickable(true);
        style(b, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, dp(48));
        lp.setMargins(dp(4), dp(4), dp(4), dp(4));
        page.addView(b, lp);
        b.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        style(b, focus);
                    }
                });
        b.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        action.run();
                    }
                });
    }

    TextView makeActionButton(String title, final boolean primary, final Runnable action) {
        final TextView b = text(title, 15);
        b.setPadding(dp(14), dp(8), dp(14), dp(8));
        b.setGravity(Gravity.CENTER);
        b.setSingleLine(true);
        b.setEllipsize(TextUtils.TruncateAt.END);
        b.setFocusable(true);
        b.setClickable(true);
        styleChip(b, primary, false);
        b.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        styleChip(b, primary, focus);
                    }
                });
        b.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        action.run();
                    }
                });
        return b;
    }

    @SuppressWarnings("deprecation")
    void style(TextView b, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(focused ? COLOR_FOCUS : COLOR_BUTTON);
        bg.setCornerRadius(dp(12));
        bg.setStroke(dp(1), focused ? 0xffffffff : COLOR_BORDER);
        b.setBackgroundDrawable(bg);
        b.setTextColor(focused ? COLOR_BG : COLOR_TEXT);
        b.setTypeface(null, focused ? Typeface.BOLD : Typeface.NORMAL);
    }

    @SuppressWarnings("deprecation")
    void styleChip(TextView chip, boolean active, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        if (focused) {
            bg.setColor(COLOR_FOCUS);
            bg.setStroke(dp(2), COLOR_ACCENT);
            chip.setTextColor(COLOR_BG);
            chip.setTypeface(null, Typeface.BOLD);
        } else if (active) {
            bg.setColor(COLOR_ACCENT);
            bg.setStroke(dp(1), 0xff409cff);
            chip.setTextColor(0xffffffff);
            chip.setTypeface(null, Typeface.BOLD);
        } else {
            bg.setColor(COLOR_BUTTON);
            bg.setStroke(dp(1), COLOR_BORDER);
            chip.setTextColor(COLOR_TEXT);
            chip.setTypeface(null, Typeface.NORMAL);
        }
        bg.setCornerRadius(dp(10));
        chip.setBackgroundDrawable(bg);
    }

    @SuppressWarnings("deprecation")
    void styleCard(View card, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(focused ? 0xff2c3040 : COLOR_CARD);
        bg.setCornerRadius(dp(12));
        bg.setStroke(dp(focused ? 2 : 1), focused ? COLOR_FOCUS : COLOR_BORDER);
        card.setBackgroundDrawable(bg);
        try {
            card.setScaleX(focused ? 1.02f : 1.0f);
            card.setScaleY(focused ? 1.02f : 1.0f);
        } catch (Throwable ignored) {
        }
    }

    void addGridViews(LinearLayout container, List<View> views, int columns, int itemHeightDp) {
        if (views == null || views.isEmpty()) return;
        int cols = Math.max(1, columns);
        LinearLayout row = null;
        for (int i = 0; i < views.size(); i++) {
            if (i % cols == 0) {
                row = new LinearLayout(this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                container.addView(row, new LinearLayout.LayoutParams(-1, -2));
            }
            View child = views.get(i);
            LinearLayout.LayoutParams lp =
                    new LinearLayout.LayoutParams(
                            0, itemHeightDp > 0 ? dp(itemHeightDp) : -2, 1f);
            lp.setMargins(dp(4), dp(4), dp(4), dp(4));
            row.addView(child, lp);
        }
        int rem = views.size() % cols;
        if (rem != 0 && row != null) {
            for (int i = rem; i < cols; i++) {
                View spacer = new View(this);
                spacer.setFocusable(false);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, 1, 1f);
                lp.setMargins(dp(4), dp(4), dp(4), dp(4));
                row.addView(spacer, lp);
            }
        }
    }

    void addSectionHeader(String title) {
        TextView hdr = text(title, 16);
        hdr.setTextColor(COLOR_MUTED);
        hdr.setTypeface(null, Typeface.BOLD);
        hdr.setPadding(dp(4), dp(10), dp(4), dp(4));
        page.addView(hdr, new LinearLayout.LayoutParams(-1, -2));
    }

    void work(final Job job) {
        final int id = epoch;
        status.setText("正在加载…");
        cancelWork();
        activeWork =
                io.submit(
                        new Runnable() {
                            public void run() {
                                if (dead || epoch != id) return;
                                try {
                                    job.run();
                                } catch (final Throwable ex) {
                                    ui.post(
                                            new Runnable() {
                                                public void run() {
                                                    getPreferences(0)
                                                            .edit()
                                                            .putString("loading_site", "")
                                                            .commit();
                                                    if (!dead && epoch == id) {
                                                        String detailMsg =
                                                                ex.getMessage() == null
                                                                        ? ""
                                                                        : ex.getMessage().trim();
                                                        if (detailMsg.length() > 0) {
                                                            status.setText(
                                                                    "加载失败："
                                                                            + detailMsg
                                                                            + "。请检查网络、接口返回或重试。");
                                                        } else {
                                                            status.setText(
                                                                    "加载失败，请重试。请检查网络、配置类型及旧系统 HTTPS 兼容性。");
                                                        }
                                                    }
                                                }
                                            });
                                }
                            }
                        });
    }

    List<LiteCatalog.Site> loadRawConfiguredSites() {
        String raw = getPreferences(0).getString("config", "");
        List<LiteCatalog.Site> rawSites = new ArrayList<LiteCatalog.Site>();
        try {
            if (raw.length() > 0)
                rawSites = LiteCatalog.parse(raw, getPreferences(0).getString("address", ""));
        } catch (Throwable ignored) {
        }
        try {
            JSONObject libraries =
                    new JSONObject(getPreferences(0).getString("emby_libraries", "{}"));
            java.util.Iterator<String> it = libraries.keys();
            while (it.hasNext()) {
                JSONObject item = libraries.getJSONObject(it.next());
                rawSites.addAll(
                        LiteCatalog.parse(
                                new JSONObject().put("sites", new JSONArray().put(item)).toString(),
                                ""));
            }
        } catch (Exception ignored) {
        }
        try {
            List<LiteStore.DriveEntry> drives = LiteStore.getDrives(this);
            for (int i = 0; i < drives.size(); i++) {
                rawSites.add(drives.get(i).toLiteSite());
            }
        } catch (Exception ignored) {
        }
        return rawSites;
    }

    String currentConfigSignature() {
        android.content.SharedPreferences sp = getPreferences(0);
        int drivesHash = 0;
        try {
            drivesHash = LiteStore.getDrives(this).size() * 31
                    + getSharedPreferences("marco_lite_store", MODE_PRIVATE)
                            .getString("custom_drives_v1", "[]")
                            .hashCode();
        } catch (Exception ignored) {
        }
        return sp.getString("address", "")
                + "\n"
                + sp.getLong("sub_updated_at", 0L)
                + "\n"
                + sp.getString("config", "").hashCode()
                + "\n"
                + sp.getString("emby_libraries", "{}").hashCode()
                + "\n"
                + drivesHash
                + "\n"
                + sp.getString(sitePrefsKey(), "{}").hashCode();
    }

    boolean loadConfiguredSites() {
        String sig = currentConfigSignature();
        boolean configChanged = !sig.equals(loadedConfigSignature);
        loadedConfigSignature = sig;

        sites = loadRawConfiguredSites();
        applySiteEdits();
        String preferred = getPreferences(0).getString("preferred_site_identity", "");
        for (int i = 0; i < sites.size(); i++) {
            LiteCatalog.Site site = sites.get(i);
            if (site.supported
                    && ((site.key + "\n" + site.api).equals(preferred)
                            || site.siteId().equals(preferred))) {
                sites.remove(i);
                sites.add(0, site);
                break;
            }
        }
        LiteCatalog.Site previous = selected;
        String lastKey = getPreferences(0).getString("selected_site", "");
        String lastApi = getPreferences(0).getString("selected_site_api", "");
        LiteCatalog.Site rebound =
                LiteCatalog.resolveSelectedSite(sites, previous, lastKey, lastApi);
        boolean bindingChanged = !LiteCatalog.sameSiteBinding(previous, rebound);
        selected = rebound;
        if (bindingChanged || configChanged) {
            if (bindingChanged) {
                categories.clear();
                categoriesSiteId = selected != null ? selected.siteId() : "";
                lastCategory = "";
                lastPage = 1;
                lastQuery = "";
            }
            getPreferences(0)
                    .edit()
                    .putString("selected_site", selected != null ? selected.key : "")
                    .putString("selected_site_api", selected != null ? selected.api : "")
                    .putString("loading_site", "")
                    .apply();
        }
        return bindingChanged || configChanged;
    }

    void onSubscriptionReplaced(boolean bumpEpoch) {
        if (bumpEpoch) {
            epoch++;
            cancelWork();
        }
        currentDetail = null;
        categories.clear();
        categoriesSiteId = "";
        lastCategory = "";
        lastPage = 1;
        lastQuery = "";
        loadedConfigSignature = "";
        loadConfiguredSites();
        updateCurrentSiteNavPill();
    }

    int currentScrollY() {
        return mainScroll != null ? Math.max(0, mainScroll.getScrollY()) : 0;
    }

    void restoreScrollAndFocus(
            final List<View> targetViews, final int scrollY, final int focusIndex) {
        final ScrollView sv = mainScroll;
        final int targetId = epoch;
        if (sv == null) return;
        if (scrollY <= 0 && (targetViews == null || focusIndex < 0)) return;
        final int safeIdx =
                (targetViews != null && !targetViews.isEmpty() && focusIndex >= 0)
                        ? Math.min(focusIndex, targetViews.size() - 1)
                        : -1;
        lastRestoredFocusIndex = safeIdx;
        sv.post(
                new Runnable() {
                    public void run() {
                        if (dead || epoch != targetId) return;
                        if (safeIdx >= 0 && targetViews != null && safeIdx < targetViews.size()) {
                            View target = targetViews.get(safeIdx);
                            if (target != null && target.isFocusable()) {
                                target.requestFocus();
                            }
                        }
                        if (scrollY > 0) {
                            sv.post(
                                    new Runnable() {
                                        public void run() {
                                            if (!dead && epoch == targetId && sv == mainScroll) {
                                                sv.scrollTo(0, scrollY);
                                            }
                                        }
                                    });
                        }
                    }
                });
    }

    int resolveHistoryFocusIndex(
            List<LiteStore.HistoryEntry> list,
            int limit,
            int fallbackIndex,
            String siteKey,
            String siteApi,
            String vodId) {
        if (list == null || list.isEmpty()) return -1;
        int maxCount = Math.min(list.size(), limit);
        if (siteKey != null && siteKey.trim().length() > 0 && vodId != null && vodId.trim().length() > 0) {
            for (int i = 0; i < maxCount; i++) {
                LiteStore.HistoryEntry h = list.get(i);
                if (LiteStore.sameVideo(h.siteKey, h.siteApi, h.vodId, siteKey, siteApi, vodId)) {
                    return i;
                }
            }
            if (isUniqueSiteKey(siteKey)) {
                for (int i = 0; i < maxCount; i++) {
                    LiteStore.HistoryEntry h = list.get(i);
                    if (LiteStore.sameVideoLegacy(h.siteKey, h.vodId, siteKey, vodId)) {
                        return i;
                    }
                }
            }
        }
        return fallbackIndex >= 0 ? Math.min(fallbackIndex, maxCount - 1) : -1;
    }

    int resolveFavoriteFocusIndex(
            List<LiteStore.FavoriteEntry> list,
            int fallbackIndex,
            String siteKey,
            String siteApi,
            String vodId) {
        if (list == null || list.isEmpty()) return -1;
        if (siteKey != null && siteKey.trim().length() > 0 && vodId != null && vodId.trim().length() > 0) {
            for (int i = 0; i < list.size(); i++) {
                LiteStore.FavoriteEntry f = list.get(i);
                if (LiteStore.sameVideo(f.siteKey, f.siteApi, f.vodId, siteKey, siteApi, vodId)) {
                    return i;
                }
            }
            if (isUniqueSiteKey(siteKey)) {
                for (int i = 0; i < list.size(); i++) {
                    LiteStore.FavoriteEntry f = list.get(i);
                    if (LiteStore.sameVideoLegacy(f.siteKey, f.vodId, siteKey, vodId)) {
                        return i;
                    }
                }
            }
        }
        return fallbackIndex >= 0 ? Math.min(fallbackIndex, list.size() - 1) : -1;
    }

    boolean isUniqueSiteKey(String siteKey) {
        String sk = siteKey == null ? "" : siteKey.trim();
        if (sk.length() == 0) return true;
        String histRaw = "[]";
        String favRaw = "[]";
        String tombRaw = "";
        try {
            histRaw = LiteStore.getHistoryRaw(this);
            favRaw = LiteStore.getFavoritesRaw(this);
            tombRaw = LiteStore.getTombstonesRaw(this);
        } catch (Throwable ignored) {
        }
        return LiteSync.isSiteKeyUnambiguouslyUnique(sk, sites, histRaw, favRaw, tombRaw);
    }

    static String shortHostTag(String api) {
        if (api == null || api.trim().length() == 0) return "";
        try {
            java.net.URL u = new java.net.URL(api.trim());
            String host = u.getHost();
            int port = u.getPort();
            String path = u.getPath();
            StringBuilder sb = new StringBuilder();
            if (host != null && host.length() > 0) {
                sb.append(host);
                if (port > 0) sb.append(':').append(port);
            }
            if (path != null && path.length() > 1) {
                String clean = path.length() > 18 ? path.substring(0, 18) : path;
                sb.append(clean);
            }
            return sb.toString();
        } catch (Exception ignored) {
            return truncate(api, 24);
        }
    }

    void home() {
        home(0, -1, "", "", "");
    }

    void home(final int restoreScrollY, final int restoreFocusIndex) {
        home(restoreScrollY, restoreFocusIndex, "", "", "");
    }

    void home(
            final int restoreScrollY,
            final int restoreFocusIndex,
            final String focusSiteKey,
            final String focusSiteApi,
            final String focusVodId) {
        loadConfiguredSites();
        base("MARCO MOVIE  Lite");
        homeVisible = true;
        currentPageKind = "home";
        final String raw = getPreferences(0).getString("config", "");
        final String addr = getPreferences(0).getString("address", "");
        int supportedCountHome = 0;
        for (int i = 0; i < sites.size(); i++) {
            if (sites.get(i).supported) supportedCountHome++;
        }
        List<LiteCatalog.LiveSource> liveSourcesHome = LiteCatalog.parseLives(raw, addr);
        if (!sites.isEmpty() && supportedCountHome == 0) {
            status.setText(
                    "当前订阅共 "
                            + sites.size()
                            + " 个片源，均需外部插件/脚本或不受支持的类型，Android 4.0 轻量版无法直接浏览；"
                            + (liveSourcesHome.isEmpty()
                                    ? "请更换标准 JSON/XML CMS 订阅或长按线路手动编辑。"
                                    : "可点击顶部「直播」观看已导入的直播频道。"));
        } else if (sites.isEmpty() && !liveSourcesHome.isEmpty()) {
            status.setText(
                    "当前为纯直播订阅（共 "
                            + liveSourcesHome.size()
                            + " 个直播入口），点击顶部「直播」即可浏览频道与切线。");
        } else {
            status.setText("Android 4.0+ 电视轻量兼容版 · 遥控器方向键与确认键操作 · 不含任何影视资源");
        }

        LinearLayout quickBar = new LinearLayout(this);
        quickBar.setOrientation(LinearLayout.HORIZONTAL);
        List<View> quickBtns = new ArrayList<View>();
        quickBtns.add(
                makeActionButton(
                        "手机扫码配置",
                        sites.isEmpty(),
                        new Runnable() {
                            public void run() {
                                configure();
                            }
                        }));
        quickBtns.add(
                makeActionButton(
                        "多端网络同步",
                        sites.isEmpty(),
                        new Runnable() {
                            public void run() {
                                syncPage();
                            }
                        }));
        quickBtns.add(
                makeActionButton(
                        "无线投屏",
                        false,
                        new Runnable() {
                            public void run() {
                                castPage();
                            }
                        }));
        quickBtns.add(
                makeActionButton(
                        "输入配置地址",
                        false,
                        new Runnable() {
                            public void run() {
                                importUrlPage();
                            }
                        }));
        quickBtns.add(
                makeActionButton(
                        "多订阅管理 (" + LiteStore.getSubscriptions(this).size() + ")",
                        false,
                        new Runnable() {
                            public void run() {
                                subscriptionsPage();
                            }
                        }));
        quickBtns.add(
                makeActionButton(
                        "个人网盘 (AList/WebDAV)",
                        false,
                        new Runnable() {
                            public void run() {
                                drivesPage();
                            }
                        }));
        try {
            if (raw.length() > 0
                    && LiteCatalog.decodeConfig(raw)
                                    .optJSONArray(com.pilipala.source.Warehouse.DEPOTS)
                            != null) {
                quickBtns.add(
                        makeActionButton(
                                "切换子仓库",
                                false,
                                new Runnable() {
                                    public void run() {
                                        warehousePage();
                                    }
                                }));
            }
        } catch (Exception ignored) {
        }
        if (!sites.isEmpty()) {
            quickBtns.add(
                    makeActionButton(
                            "管理线路",
                            false,
                            new Runnable() {
                                public void run() {
                                    manageSites();
                                }
                            }));
            quickBtns.add(
                    makeActionButton(
                            "全站搜索",
                            false,
                            new Runnable() {
                                public void run() {
                                    search();
                                }
                            }));
        }
        int proxyMode = getPreferences(0).getInt("proxy_mode", LiteMediaProxy.MODE_AUTO);
        quickBtns.add(
                makeActionButton(
                        "HTTPS代理：" + proxyModeLabel(proxyMode),
                        false,
                        new Runnable() {
                            public void run() {
                                int next =
                                        (getPreferences(0)
                                                        .getInt(
                                                                "proxy_mode",
                                                                LiteMediaProxy.MODE_AUTO)
                                                + 1)
                                                % 3;
                                getPreferences(0).edit().putInt("proxy_mode", next).commit();
                                home();
                            }
                        }));
        if (PlayerFactory.hasCandidate()) {
            quickBtns.add(
                    makeActionButton(
                            getPreferences(0).getBoolean("experimental_decoder", false)
                                    ? "解码：IJK 实验版"
                                    : "解码：系统",
                            false,
                            new Runnable() {
                                public void run() {
                                    getPreferences(0)
                                            .edit()
                                            .putBoolean(
                                                    "experimental_decoder",
                                                    !getPreferences(0)
                                                            .getBoolean(
                                                                    "experimental_decoder", false))
                                            .commit();
                                    home();
                                }
                            }));
        }
        quickBtns.add(
                makeActionButton(
                        "设置与联系反馈",
                        false,
                        new Runnable() {
                            public void run() {
                                settingsPage();
                            }
                        }));
        addGridViews(page, quickBtns, isTvOrLandscape() ? 3 : 2, 46);

        List<LiteStore.HistoryEntry> history = LiteStore.getHistory(this);
        List<View> homeHistCards = new ArrayList<View>();
        if (!history.isEmpty()) {
            addSectionHeader("继续观看");
            for (int i = 0; i < Math.min(history.size(), 6); i++) {
                final int cardIdx = i;
                final LiteStore.HistoryEntry h = history.get(i);
                String progress =
                        h.epName
                                + (h.positionMs > 0 ? " · " + formatTime(h.positionMs) : "");
                String label = h.vodName + "\n" + progress + " (" + h.siteName + ")";
                final TextView card = text(label, 14);
                card.setMaxLines(2);
                card.setEllipsize(TextUtils.TruncateAt.END);
                card.setGravity(Gravity.CENTER_VERTICAL | Gravity.LEFT);
                card.setPadding(dp(12), dp(8), dp(12), dp(8));
                card.setFocusable(true);
                card.setClickable(true);
                styleCard(card, false);
                card.setOnFocusChangeListener(
                        new View.OnFocusChangeListener() {
                            public void onFocusChange(View v, boolean f) {
                                styleCard(card, f);
                            }
                        });
                card.setOnClickListener(
                        new View.OnClickListener() {
                            public void onClick(View v) {
                                detailOrigin =
                                        DetailOrigin.forRecord(
                                                DetailOrigin.KIND_HOME,
                                                currentScrollY(),
                                                cardIdx,
                                                h.siteKey,
                                                h.siteApi,
                                                h.vodId);
                                openHistoryOrFavorite(
                                        h.siteKey, h.siteApi, h.siteName, h.vodId, h.vodName);
                            }
                        });
                homeHistCards.add(card);
            }
            addGridViews(page, homeHistCards, isTvOrLandscape() ? 3 : 1, 60);
            lastRenderedCards = homeHistCards;
        }

        String preferred = getPreferences(0).getString("preferred_site_identity", "");
        if (!sites.isEmpty()) {
            int supportedCount = 0;
            Map<String, Integer> groupCounts = new LinkedHashMap<String, Integer>();
            for (int i = 0; i < sites.size(); i++) {
                LiteCatalog.Site item = sites.get(i);
                if (item.supported) supportedCount++;
                String g = item.group == null || item.group.length() == 0 ? "默认分组" : item.group;
                Integer prev = groupCounts.get(g);
                groupCounts.put(g, Integer.valueOf(prev == null ? 1 : prev.intValue() + 1));
            }
            if (selectedSiteGroup.length() > 0 && !groupCounts.containsKey(selectedSiteGroup)) {
                selectedSiteGroup = "";
            }
            addSectionHeader(
                    "选择片源（共 "
                            + sites.size()
                            + " 个，可直接浏览 "
                            + supportedCount
                            + " 个 · 长按确认键编辑/分组/删除）");
            if (groupCounts.size() > 1
                    || (groupCounts.size() == 1 && !groupCounts.containsKey("默认分组"))) {
                HorizontalScrollView grpScroll = new HorizontalScrollView(this);
                grpScroll.setHorizontalScrollBarEnabled(false);
                LinearLayout grpRow = new LinearLayout(this);
                grpRow.setOrientation(LinearLayout.HORIZONTAL);
                grpScroll.addView(grpRow);
                page.addView(grpScroll);
                addInteractiveChip(
                        grpRow,
                        "全部 (" + sites.size() + ")",
                        selectedSiteGroup.length() == 0,
                        new Runnable() {
                            public void run() {
                                selectedSiteGroup = "";
                                home();
                            }
                        });
                for (Map.Entry<String, Integer> entry : groupCounts.entrySet()) {
                    final String grpName = entry.getKey();
                    addInteractiveChip(
                            grpRow,
                            grpName + " (" + entry.getValue().intValue() + ")",
                            grpName.equals(selectedSiteGroup),
                            new Runnable() {
                                public void run() {
                                    selectedSiteGroup = grpName;
                                    home();
                                }
                            });
                }
            }
            List<View> siteButtons = new ArrayList<View>();
            for (int i = 0; i < sites.size(); i++) {
                final LiteCatalog.Site s = sites.get(i);
                String g = s.group == null || s.group.length() == 0 ? "默认分组" : s.group;
                if (selectedSiteGroup.length() > 0 && !selectedSiteGroup.equals(g)) continue;
                boolean isPref =
                        (s.key + "\n" + s.api).equals(preferred) || s.siteId().equals(preferred);
                String limitation = s.limitation();
                String limitationSuffix =
                        (!s.supported
                                        && limitation != null
                                        && limitation.length() > 0
                                        && !"正常可用".equals(limitation))
                                ? "（" + limitation + "）"
                                : "";
                String groupBadge =
                        (selectedSiteGroup.length() == 0 && !"默认分组".equals(g))
                                ? " [" + g + "]"
                                : "";
                String tag =
                        s.api.startsWith("emby://")
                                ? " [Emby]"
                                : s.type == 0
                                        ? " [XML]"
                                        : s.supported ? "" : " · 尚未兼容" + limitationSuffix;
                String title = (isPref ? "★ 默认 · " : "") + s.name + groupBadge + tag;
                final TextView b =
                        makeActionButton(
                                title,
                                isPref,
                                new Runnable() {
                                    public void run() {
                                        if (s.supported) {
                                            selected = s;
                                            categories.clear();
                                            categoriesSiteId = s.siteId();
                                            lastCategory = "";
                                            lastPage = 1;
                                            lastQuery = "";
                                            getPreferences(0)
                                                    .edit()
                                                    .putString("selected_site", s.key)
                                                    .putString("selected_site_api", s.api)
                                                    .putString("loading_site", s.key)
                                                    .commit();
                                            catalog("", "", 1);
                                        } else {
                                            String lim = s.limitation();
                                            String msg =
                                                    (lim != null
                                                                    && lim.length() > 0
                                                                    && !"正常可用".equals(lim))
                                                            ? lim
                                                            : "此来源需要插件、JS 或网页解析，Android 4.0 轻量版仅支持标准 JSON/XML CMS 与 Emby 片源。";
                                            status.setText(msg + "（长按确认键或点击上方“管理线路”可手动编辑/分组/删除）");
                                        }
                                    }
                                });
                b.setLongClickable(true);
                b.setOnLongClickListener(
                        new View.OnLongClickListener() {
                            public boolean onLongClick(View v) {
                                editSite(s);
                                return true;
                            }
                        });
                siteButtons.add(b);
            }
            addGridViews(page, siteButtons, siteButtons.size() <= 3 ? 1 : siteColumns(), 48);
        }
        int resolvedHomeFocus =
                resolveHistoryFocusIndex(
                        history, 6, restoreFocusIndex, focusSiteKey, focusSiteApi, focusVodId);
        int effectiveHomeScrollY =
                (resolvedHomeFocus >= 0
                                && restoreFocusIndex >= 0
                                && resolvedHomeFocus != restoreFocusIndex)
                        ? 0
                        : restoreScrollY;
        if (effectiveHomeScrollY > 0 || resolvedHomeFocus >= 0) {
            restoreScrollAndFocus(homeHistCards, effectiveHomeScrollY, resolvedHomeFocus);
        }
    }

    void openHistoryOrFavorite(
            final String siteKey,
            final String siteApi,
            final String siteName,
            final String vodId,
            final String vodName) {
        loadConfiguredSites();
        final boolean uniqueSite = isUniqueSiteKey(siteKey);
        final LiteCatalog.RecordSiteResolution res =
                LiteCatalog.resolveSiteForRecord(sites, siteKey, siteApi, siteName, uniqueSite);
        if (res.matchedSite != null) {
            selected = res.matchedSite;
            pendingHistoryFallbackTitle = vodName == null ? "" : vodName.trim();
            detail(vodId);
        } else if (!res.ambiguousCandidates.isEmpty()) {
            dismissActiveRecordSourceDialog();
            final boolean singleEnabledWithKnownAmbiguity =
                    res.ambiguousCandidates.size() == 1 && !uniqueSite;
            final String[] labels;
            if (singleEnabledWithKnownAmbiguity) {
                LiteCatalog.Site cand = res.ambiguousCandidates.get(0);
                labels =
                        new String[] {
                            "仍尝试用当前片源打开："
                                    + cand.name
                                    + " ("
                                    + shortHostTag(cand.api)
                                    + ")",
                            "导入 / 切换订阅以恢复原片源",
                            "多端同步恢复订阅"
                        };
                if (status != null) {
                    status.setText(
                            "旧记录未保存接口地址，本地记录显示该源键曾对应多个片源（当前仅启用 1 个），请确认来源或先恢复原订阅（原记录已保留）。");
                }
            } else {
                labels = new String[res.ambiguousCandidates.size()];
                for (int i = 0; i < res.ambiguousCandidates.size(); i++) {
                    LiteCatalog.Site cand = res.ambiguousCandidates.get(i);
                    labels[i] = cand.name + " (" + shortHostTag(cand.api) + ")";
                }
                if (status != null) {
                    status.setText(
                            "旧记录未保存接口地址，当前有 "
                                    + res.ambiguousCandidates.size()
                                    + " 个同名片源，请选择要打开的来源（原记录已保留）。");
                }
            }
            activeRecordSourceDialog =
                    new AlertDialog.Builder(this)
                            .setTitle(
                                    (singleEnabledWithKnownAmbiguity
                                                    ? "来源归属待确认"
                                                    : "选择来源")
                                            + (vodName != null && vodName.trim().length() > 0
                                                    ? " · " + vodName.trim()
                                                    : ""))
                            .setItems(
                                    labels,
                                    new DialogInterface.OnClickListener() {
                                        public void onClick(DialogInterface dialog, int which) {
                                            if (singleEnabledWithKnownAmbiguity) {
                                                if (which == 0) {
                                                    selected = res.ambiguousCandidates.get(0);
                                                    detail(vodId);
                                                } else if (which == 1) {
                                                    configure();
                                                } else if (which == 2) {
                                                    syncPage();
                                                }
                                            } else if (which >= 0
                                                    && which < res.ambiguousCandidates.size()) {
                                                selected = res.ambiguousCandidates.get(which);
                                                detail(vodId);
                                            }
                                        }
                                    })
                            .setNegativeButton("取消", null)
                            .show();
        } else if (!sites.isEmpty() && vodName != null && vodName.trim().length() > 0) {
            globalSearch(vodName.trim());
        } else {
            status.setText("未找到该记录对应的片源配置，请先导入配置或通过多端网络同步拉取订阅。");
        }
    }

    void resetWatchHistoryKeepBackups(final List<LiteStore.HistoryEntry> currentEntries) {
        final List<LiteStore.HistoryEntry> entries =
                currentEntries != null ? currentEntries : LiteStore.getHistory(this);
        LiteStore.resetHistoryKeepBackups(
                LiteStore.prefs(this),
                getPreferences(0),
                new Runnable() {
                    public void run() {
                        if (entries != null && !entries.isEmpty()) {
                            recordHistoryClearTombstones(entries);
                        }
                        scheduleAutoPush(true);
                    }
                });
    }

    void confirmResetWatchHistory(
            final String title,
            final List<LiteStore.HistoryEntry> currentEntries,
            final Runnable afterReset) {
        final List<LiteStore.HistoryEntry> entries =
                currentEntries != null ? currentEntries : LiteStore.getHistory(this);
        boolean corrupted = LiteStore.isHistoryCorrupted(this);
        String message =
                corrupted
                        ? "当前观看历史数据异常，重置后将清空本地观看历史以恢复正常记录功能（本地损坏备份将继续保留，且不会向其他设备同步删除标记）。\n\n是否确认重置？"
                        : "确定要重置本地观看历史吗？若已开启多端网络同步，清空操作会同步至其他设备（本地损坏备份仍会保留）。";
        new AlertDialog.Builder(this)
                .setTitle(title)
                .setMessage(message)
                .setPositiveButton(
                        "确认重置",
                        new DialogInterface.OnClickListener() {
                            public void onClick(DialogInterface dialog, int which) {
                                resetWatchHistoryKeepBackups(entries);
                                if (afterReset != null) afterReset.run();
                            }
                        })
                .setNegativeButton("取消", null)
                .show();
    }

    void historyPage() {
        historyPage(0, -1, "", "", "");
    }

    void historyPage(final int restoreScrollY, final int restoreFocusIndex) {
        historyPage(restoreScrollY, restoreFocusIndex, "", "", "");
    }

    void historyPage(
            final int restoreScrollY,
            final int restoreFocusIndex,
            final String focusSiteKey,
            final String focusSiteApi,
            final String focusVodId) {
        base("观看历史");
        currentPageKind = "history";
        final List<LiteStore.HistoryEntry> list = LiteStore.getHistory(this);
        button(
                "多端云同步（同步观看进度与收藏）",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
        if (list.isEmpty()) {
            boolean corrupted = LiteStore.isHistoryCorrupted(this);
            status.setText(
                    corrupted
                            ? "观看历史数据异常，已暂停更新并保留本地损坏备份。可点击下方重置后恢复记录。"
                            : "暂无观看历史记录。可点击上方“多端云同步”从其他设备拉取。");
            if (corrupted) {
                button(
                        "重置观看历史（保留损坏备份）",
                        new Runnable() {
                            public void run() {
                                confirmResetWatchHistory(
                                        "重置观看历史？",
                                        list,
                                        new Runnable() {
                                            public void run() {
                                                historyPage();
                                            }
                                        });
                            }
                        });
            }
            button(
                    "返回首页",
                    new Runnable() {
                        public void run() {
                            home();
                        }
                    });
            return;
        }
        status.setText("共 " + list.size() + " 条观看记录，点击即可断点续播：");
        button(
                "清空全部观看历史",
                new Runnable() {
                    public void run() {
                        confirmResetWatchHistory(
                                "清空观看历史？",
                                list,
                                new Runnable() {
                                    public void run() {
                                        historyPage();
                                    }
                                });
                    }
                });
        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < list.size(); i++) {
            final int cardIdx = i;
            final LiteStore.HistoryEntry h = list.get(i);
            String remark =
                    h.epName
                            + (h.positionMs > 0 ? " " + formatTime(h.positionMs) : "");
            String subSite = h.siteName;
            if (h.siteApi != null && h.siteApi.length() > 0) {
                for (int j = 0; j < list.size(); j++) {
                    if (j != i
                            && h.siteName.equals(list.get(j).siteName)
                            && !h.siteApi.equals(list.get(j).siteApi)) {
                        subSite = h.siteName + " · " + shortHostTag(h.siteApi);
                        break;
                    }
                }
            }
            cards.add(
                    createPosterCard(
                            h.vodName,
                            h.vodPic,
                            remark,
                            subSite,
                            Collections.<String, String>emptyMap(),
                            new Runnable() {
                                public void run() {
                                    detailOrigin =
                                            DetailOrigin.forRecord(
                                                    DetailOrigin.KIND_HISTORY,
                                                    currentScrollY(),
                                                    cardIdx,
                                                    h.siteKey,
                                                    h.siteApi,
                                                    h.vodId);
                                    openHistoryOrFavorite(
                                            h.siteKey,
                                            h.siteApi,
                                            h.siteName,
                                            h.vodId,
                                            h.vodName);
                                }
                            }));
        }
        addGridViews(page, cards, posterColumns(), -2);
        lastRenderedCards = cards;
        int resolvedHistFocus =
                resolveHistoryFocusIndex(
                        list,
                        list.size(),
                        restoreFocusIndex,
                        focusSiteKey,
                        focusSiteApi,
                        focusVodId);
        int effectiveHistScrollY =
                (resolvedHistFocus >= 0
                                && restoreFocusIndex >= 0
                                && resolvedHistFocus != restoreFocusIndex)
                        ? 0
                        : restoreScrollY;
        restoreScrollAndFocus(cards, effectiveHistScrollY, resolvedHistFocus);
    }

    void favoritesPage() {
        favoritesPage(0, -1, "", "", "");
    }

    void favoritesPage(final int restoreScrollY, final int restoreFocusIndex) {
        favoritesPage(restoreScrollY, restoreFocusIndex, "", "", "");
    }

    void favoritesPage(
            final int restoreScrollY,
            final int restoreFocusIndex,
            final String focusSiteKey,
            final String focusSiteApi,
            final String focusVodId) {
        base("我的收藏");
        currentPageKind = "favorites";
        final List<LiteStore.FavoriteEntry> list = LiteStore.getFavorites(this);
        button(
                "多端云同步（同步观看进度与收藏）",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
        if (list.isEmpty()) {
            status.setText("暂无收藏影片，可在影片详情页点击“加入收藏”，或通过上方“多端云同步”拉取。");
            button(
                    "返回首页",
                    new Runnable() {
                        public void run() {
                            home();
                        }
                    });
            return;
        }
        status.setText("共收藏 " + list.size() + " 部影片：");
        button(
                "清空收藏夹",
                new Runnable() {
                    public void run() {
                        recordFavoritesClearTombstones(list);
                        LiteStore.clearFavorites(LiteActivity.this);
                        scheduleAutoPush(true);
                        favoritesPage();
                    }
                });
        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < list.size(); i++) {
            final int cardIdx = i;
            final LiteStore.FavoriteEntry f = list.get(i);
            String subSite = f.siteName;
            if (f.siteApi != null && f.siteApi.length() > 0) {
                for (int j = 0; j < list.size(); j++) {
                    if (j != i
                            && f.siteName.equals(list.get(j).siteName)
                            && !f.siteApi.equals(list.get(j).siteApi)) {
                        subSite = f.siteName + " · " + shortHostTag(f.siteApi);
                        break;
                    }
                }
            }
            cards.add(
                    createPosterCard(
                            f.vodName,
                            f.vodPic,
                            f.vodRemarks,
                            subSite,
                            Collections.<String, String>emptyMap(),
                            new Runnable() {
                                public void run() {
                                    detailOrigin =
                                            DetailOrigin.forRecord(
                                                    DetailOrigin.KIND_FAVORITES,
                                                    currentScrollY(),
                                                    cardIdx,
                                                    f.siteKey,
                                                    f.siteApi,
                                                    f.vodId);
                                    openHistoryOrFavorite(
                                            f.siteKey,
                                            f.siteApi,
                                            f.siteName,
                                            f.vodId,
                                            f.vodName);
                                }
                            }));
        }
        addGridViews(page, cards, posterColumns(), -2);
        lastRenderedCards = cards;
        int resolvedFavFocus =
                resolveFavoriteFocusIndex(
                        list, restoreFocusIndex, focusSiteKey, focusSiteApi, focusVodId);
        int effectiveFavScrollY =
                (resolvedFavFocus >= 0
                                && restoreFocusIndex >= 0
                                && resolvedFavFocus != restoreFocusIndex)
                        ? 0
                        : restoreScrollY;
        restoreScrollAndFocus(cards, effectiveFavScrollY, resolvedFavFocus);
    }

    void livePage() {
        livePage(0, 0, -1);
    }

    void livePage(final int sourceIdx, final int groupIdx) {
        livePage(sourceIdx, groupIdx, -1);
    }

    void livePage(final int sourceIdx, final int groupIdx, final int focusChannelIdx) {
        base("电视直播");
        final int id = epoch;
        String raw = getPreferences(0).getString("config", "");
        String baseAddr = getPreferences(0).getString("address", "");
        final List<LiteCatalog.LiveSource> liveSources = LiteCatalog.parseLives(raw, baseAddr);
        String customLiveUrl = getPreferences(0).getString("custom_live_url", "").trim();
        if (customLiveUrl.length() > 0) {
            LiteCatalog.LiveSource custom = new LiteCatalog.LiveSource();
            custom.name = "自定义直播源";
            custom.url = customLiveUrl;
            liveSources.add(0, custom);
        }
        button(
                "输入/更新直播源地址 (M3U / TXT)",
                new Runnable() {
                    public void run() {
                        importLiveUrlPage();
                    }
                });
        if (liveSources.isEmpty()) {
            status.setText("当前配置未包含直播列表，可点击上方输入 M3U 或 TXT 直播源地址。");
            return;
        }
        final int safeSourceIdx = Math.max(0, Math.min(sourceIdx, liveSources.size() - 1));
        if (liveSources.size() > 1) {
            HorizontalScrollView srcScroll = new HorizontalScrollView(this);
            LinearLayout srcRow = new LinearLayout(this);
            srcRow.setOrientation(LinearLayout.HORIZONTAL);
            srcScroll.addView(srcRow);
            page.addView(srcScroll);
            for (int i = 0; i < liveSources.size(); i++) {
                final int idx = i;
                addInteractiveChip(
                        srcRow,
                        liveSources.get(i).name,
                        i == safeSourceIdx,
                        new Runnable() {
                            public void run() {
                                livePage(idx, 0, -1);
                            }
                        });
            }
        }
        final LiteCatalog.LiveSource activeSource = liveSources.get(safeSourceIdx);
        work(
                new Job() {
                    public void run() throws Exception {
                        final List<LiteCatalog.LiveGroup> groups =
                                LiteCatalog.fetchLiveGroups(activeSource);
                        final String epgUrl =
                                activeSource.epgUrl != null ? activeSource.epgUrl.trim() : "";
                        if (epgUrl.length() > 0 && !liveEpg.isLoadedFor(epgUrl)) {
                            io.execute(
                                    new Runnable() {
                                        public void run() {
                                            try {
                                                liveEpg.loadXmltvUrl(epgUrl, activeSource.headers);
                                            } catch (Throwable ignored) {
                                            }
                                        }
                                    });
                        }
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        if (dead || id != epoch) return;
                                        if (groups.isEmpty()) {
                                            status.setText("未能解析出有效直播频道。");
                                            return;
                                        }
                                        lastLoadedLiveGroups = groups;
                                        activeLiveEpgUrl = epgUrl;
                                        int safeGrp =
                                                Math.max(0, Math.min(groupIdx, groups.size() - 1));
                                        lastLiveSourceIndex = safeSourceIdx;
                                        lastLiveGroupIndex = safeGrp;
                                        HorizontalScrollView grpScroll =
                                                new HorizontalScrollView(LiteActivity.this);
                                        LinearLayout grpRow = new LinearLayout(LiteActivity.this);
                                        grpRow.setOrientation(LinearLayout.HORIZONTAL);
                                        grpScroll.addView(grpRow);
                                        page.addView(grpScroll);
                                        for (int i = 0; i < groups.size(); i++) {
                                            final int gIdx = i;
                                            LiteCatalog.LiveGroup g = groups.get(i);
                                            addInteractiveChip(
                                                    grpRow,
                                                    g.name + " (" + g.channels.size() + ")",
                                                    i == safeGrp,
                                                    new Runnable() {
                                                        public void run() {
                                                            livePage(safeSourceIdx, gIdx, -1);
                                                        }
                                                    });
                                        }
                                        final LiteCatalog.LiveGroup currentGrp =
                                                groups.get(safeGrp);
                                        status.setText(
                                                activeSource.name
                                                        + " · "
                                                        + currentGrp.name
                                                        + "（共 "
                                                        + currentGrp.channels.size()
                                                        + " 个频道 · 播放中按菜单/左键打开透明频道栏，上下键换台）");
                                        List<View> chBtns = new ArrayList<View>();
                                        long nowMs = System.currentTimeMillis();
                                        for (int i = 0; i < currentGrp.channels.size(); i++) {
                                            final int chIdx = i;
                                            final LiteCatalog.LiveChannel ch =
                                                    currentGrp.channels.get(i);
                                            String epgBrief =
                                                    liveEpg.formatBrief(ch.name, ch.tvgId, nowMs);
                                            String label =
                                                    (i + 1)
                                                            + ". "
                                                            + ch.name
                                                            + (ch.urls.size() > 1
                                                                    ? " [" + ch.urls.size() + "源]"
                                                                    : "")
                                                            + (epgBrief.length() > 0
                                                                    ? ("\n" + epgBrief)
                                                                    : "");
                                            TextView chBtn =
                                                    makeActionButton(
                                                            label,
                                                            chIdx == focusChannelIdx,
                                                            new Runnable() {
                                                                public void run() {
                                                                    lastLiveFocusChannelIndex = chIdx;
                                                                    playLiveChannel(
                                                                            currentGrp, chIdx, 0,
                                                                            activeSource.headers);
                                                                }
                                                            });
                                            if (epgBrief.length() > 0) {
                                                chBtn.setSingleLine(false);
                                                chBtn.setMaxLines(2);
                                            }
                                            chBtns.add(chBtn);
                                        }
                                        addGridViews(
                                                page,
                                                chBtns,
                                                isTvOrLandscape() ? 4 : 2,
                                                52);
                                        if (focusChannelIdx >= 0
                                                && focusChannelIdx < chBtns.size()) {
                                            final View targetBtn = chBtns.get(focusChannelIdx);
                                            targetBtn.post(
                                                    new Runnable() {
                                                        public void run() {
                                                            targetBtn.requestFocus();
                                                        }
                                                    });
                                        }
                                    }
                                });
                    }
                });
    }

    void importLiveUrlPage() {
        base("自定义直播源地址");
        status.setText("请输入合法获取的 HTTP(S) M3U 或 TXT 直播源地址：");
        final EditText input = new EditText(this);
        input.setSingleLine();
        input.setTextColor(0xffffffff);
        input.setHint("https://…/live.m3u 或 live.txt");
        input.setText(getPreferences(0).getString("custom_live_url", ""));
        page.addView(input);
        button(
                "保存并打开直播",
                new Runnable() {
                    public void run() {
                        String u = input.getText().toString().trim();
                        if (u.length() > 0) {
                            try {
                                u = LiteCatalog.http(u);
                            } catch (Exception e) {
                                status.setText("请输入有效的 HTTP(S) 直播地址");
                                return;
                            }
                        }
                        getPreferences(0).edit().putString("custom_live_url", u).commit();
                        livePage();
                    }
                });
        button(
                "返回直播列表",
                new Runnable() {
                    public void run() {
                        livePage();
                    }
                });
    }

    void playLiveChannel(
            LiteCatalog.LiveGroup group,
            int channelIndex,
            int urlIndex,
            Map<String, String> sourceHeaders) {
        if (group == null || group.channels.isEmpty()) return;
        int safeCh =
                ((channelIndex % group.channels.size()) + group.channels.size())
                        % group.channels.size();
        lastLiveFocusChannelIndex = safeCh;
        LiteCatalog.LiveChannel ch = group.channels.get(safeCh);
        if (ch.urls.isEmpty()) return;
        int safeUrl = ((urlIndex % ch.urls.size()) + ch.urls.size()) % ch.urls.size();
        String url = ch.urls.get(safeUrl);
        Map<String, String> cleanSourceHeaders =
                sourceHeaders != null
                        ? new LinkedHashMap<String, String>(sourceHeaders)
                        : Collections.<String, String>emptyMap();
        Map<String, String> mergedHeaders = new LinkedHashMap<String, String>();
        for (Map.Entry<String, String> e : cleanSourceHeaders.entrySet()) {
            LiteCatalog.putSafeSingleHeader(mergedHeaders, e.getKey(), e.getValue());
        }
        Map<String, String> perLineHeaders = ch.headersForLine(safeUrl);
        if (perLineHeaders != null) {
            for (Map.Entry<String, String> e : perLineHeaders.entrySet()) {
                LiteCatalog.putSafeSingleHeader(mergedHeaders, e.getKey(), e.getValue());
            }
        }
        String title =
                ch.name
                        + (ch.urls.size() > 1
                                ? " (源 " + (safeUrl + 1) + "/" + ch.urls.size() + ")"
                                : "");
        PlaybackSession session =
                PlaybackSession.forLive(
                        ++playbackSessionSeq,
                        url,
                        title,
                        mergedHeaders,
                        group,
                        lastLiveSourceIndex,
                        lastLiveGroupIndex,
                        safeCh,
                        safeUrl,
                        cleanSourceHeaders);
        playResolved(session, null);
    }

    String sitePrefsKey() {
        String address = getPreferences(0).getString("address", "");
        try {
            address =
                    LiteCatalog.decodeConfig(getPreferences(0).getString("config", ""))
                            .optString(com.pilipala.source.Warehouse.ORIGIN, address);
        } catch (Exception ignored) {
        }
        String key = "site_edits:" + address;
        String legacy = "site_edits:" + getPreferences(0).getString("address", "");
        if (!key.equals(legacy)
                && !getPreferences(0).contains(key)
                && getPreferences(0).contains(legacy)) {
            if (!getPreferences(0)
                    .edit()
                    .putString(key, getPreferences(0).getString(legacy, "{}"))
                    .remove(legacy)
                    .commit()) return legacy;
        }
        return key;
    }

    void applySiteEdits() {
        try {
            JSONObject saved = new JSONObject(getPreferences(0).getString(sitePrefsKey(), "{}"));
            sites = LiteCatalog.applySiteEditsToList(sites, saved);
        } catch (JSONException ignored) {
        }
    }

    JSONObject readSiteEditsJson() {
        try {
            return new JSONObject(getPreferences(0).getString(sitePrefsKey(), "{}"));
        } catch (JSONException ignored) {
            return new JSONObject();
        }
    }

    boolean writeSiteEditsJson(JSONObject data) {
        return getPreferences(0).edit().putString(sitePrefsKey(), data.toString()).commit();
    }

    List<String> collectExistingSiteGroups() {
        List<String> groups = new ArrayList<String>();
        groups.add("默认分组");
        groups.add("常用推荐");
        groups.add("高清影视");
        groups.add("动漫二次元");
        for (int i = 0; i < sites.size(); i++) {
            String g = sites.get(i).group;
            if (g != null && g.trim().length() > 0 && !groups.contains(g.trim())) {
                groups.add(g.trim());
            }
        }
        return groups;
    }

    void manageSites() {
        loadConfiguredSites();
        base("管理线路");
        status.setText("支持单条或批量手动分组、手动编辑线路参数、删除及恢复已删线路：");

        JSONObject saved = readSiteEditsJson();
        JSONArray hiddenArr = saved.optJSONArray("hidden");
        int hiddenCount = hiddenArr == null ? 0 : hiddenArr.length();

        List<View> topActions = new ArrayList<View>();
        topActions.add(
                makeActionButton(
                        "一键核验片源",
                        true,
                        new Runnable() {
                            public void run() {
                                runOneClickHealthCheck();
                            }
                        }));
        int deadCount = countProbedDeadSites();
        if (deadCount > 0) {
            topActions.add(
                    makeActionButton(
                            "一键清理失效 (" + deadCount + ")",
                            false,
                            new Runnable() {
                                public void run() {
                                    hideProbedDeadSites();
                                }
                            }));
        }
        topActions.add(
                makeActionButton(
                        "批量移动分组",
                        false,
                        new Runnable() {
                            public void run() {
                                batchGroupSitesPage();
                            }
                        }));
        topActions.add(
                makeActionButton(
                        "批量删除线路",
                        false,
                        new Runnable() {
                            public void run() {
                                batchDeleteSitesPage();
                            }
                        }));
        if (hiddenCount > 0) {
            topActions.add(
                    makeActionButton(
                            "恢复已删线路 (" + hiddenCount + ")",
                            false,
                            new Runnable() {
                                public void run() {
                                    restoreHiddenSitesPage();
                                }
                            }));
        }
        topActions.add(
                makeActionButton(
                        "返回首页",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        addGridViews(page, topActions, isTvOrLandscape() ? 4 : 2, 44);

        Map<String, Integer> groupCounts = new LinkedHashMap<String, Integer>();
        for (int i = 0; i < sites.size(); i++) {
            String g = sites.get(i).group;
            if (g == null || g.length() == 0) g = "默认分组";
            Integer prev = groupCounts.get(g);
            groupCounts.put(g, Integer.valueOf(prev == null ? 1 : prev.intValue() + 1));
        }
        if (selectedSiteGroup.length() > 0 && !groupCounts.containsKey(selectedSiteGroup)) {
            selectedSiteGroup = "";
        }
        if (!groupCounts.isEmpty()) {
            HorizontalScrollView grpScroll = new HorizontalScrollView(this);
            grpScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout grpRow = new LinearLayout(this);
            grpRow.setOrientation(LinearLayout.HORIZONTAL);
            grpScroll.addView(grpRow);
            page.addView(grpScroll);
            addInteractiveChip(
                    grpRow,
                    "全部 (" + sites.size() + ")",
                    selectedSiteGroup.length() == 0,
                    new Runnable() {
                        public void run() {
                            selectedSiteGroup = "";
                            manageSites();
                        }
                    });
            for (Map.Entry<String, Integer> entry : groupCounts.entrySet()) {
                final String grpName = entry.getKey();
                addInteractiveChip(
                        grpRow,
                        grpName + " (" + entry.getValue().intValue() + ")",
                        grpName.equals(selectedSiteGroup),
                        new Runnable() {
                            public void run() {
                                selectedSiteGroup = grpName;
                                manageSites();
                            }
                        });
            }
        }

        List<View> btns = new ArrayList<View>();
        for (int i = 0; i < sites.size(); i++) {
            final LiteCatalog.Site site = sites.get(i);
            String g = site.group == null || site.group.length() == 0 ? "默认分组" : site.group;
            if (selectedSiteGroup.length() > 0 && !selectedSiteGroup.equals(g)) continue;
            LiteSourceHealth.ProbeResult pr = lastHealthResults.get(site.siteId());
            String healthTag =
                    pr == null
                            ? ""
                            : (pr.alive ? (" · ✓" + pr.latencyMs + "ms") : " · ✗失效");
            String label =
                    site.name
                            + " ["
                            + LiteSourceEngine.engineBadge(site)
                            + "]"
                            + healthTag
                            + (site.supported ? "" : " · 未兼容");
            btns.add(
                    makeActionButton(
                            label,
                            false,
                            new Runnable() {
                                public void run() {
                                    editSite(site);
                                }
                            }));
        }
        addGridViews(page, btns, siteColumns(), 46);
    }

    int countProbedDeadSites() {
        if (lastHealthResults == null || lastHealthResults.isEmpty()) return 0;
        int deadCnt = 0;
        for (int i = 0; i < sites.size(); i++) {
            LiteSourceHealth.ProbeResult pr = lastHealthResults.get(sites.get(i).siteId());
            if (pr != null && !pr.alive) deadCnt++;
        }
        return deadCnt;
    }

    void runOneClickHealthCheck() {
        if (sites == null || sites.isEmpty()) return;
        final List<LiteCatalog.Site> targets = new ArrayList<LiteCatalog.Site>(sites);
        final int id = epoch;
        status.setText("正在并发核验 " + targets.size() + " 个片源（4 线程）…");
        work(
                new Job() {
                    public void run() throws Exception {
                        final Map<String, LiteSourceHealth.ProbeResult> res =
                                LiteSourceHealth.probeBatch(
                                        LiteActivity.this,
                                        targets,
                                        new LiteSourceHealth.ProgressListener() {
                                            @Override
                                            public void onProgress(
                                                    final int checked,
                                                    final int total,
                                                    final LiteSourceHealth.ProbeResult latest) {
                                                ui.post(
                                                        new Runnable() {
                                                            public void run() {
                                                                if (dead
                                                                        || id != epoch
                                                                        || status == null) return;
                                                                String latestName =
                                                                        latest != null
                                                                                        && latest.site
                                                                                                != null
                                                                                ? latest.site.name
                                                                                : "";
                                                                status.setText(
                                                                        "片源核验中 "
                                                                                + checked
                                                                                + "/"
                                                                                + total
                                                                                + " · "
                                                                                + latestName);
                                                            }
                                                        });
                                            }
                                        });
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        if (dead || id != epoch) return;
                                        lastHealthResults = res;
                                        int alive = 0;
                                        int deadCnt = 0;
                                        for (LiteSourceHealth.ProbeResult pr : res.values()) {
                                            if (pr.alive) alive++;
                                            else deadCnt++;
                                        }
                                        manageSites();
                                        if (status != null) {
                                            status.setText(
                                                    "核验完成：可用 "
                                                            + alive
                                                            + " 个，失效 "
                                                            + deadCnt
                                                            + " 个。"
                                                            + (deadCnt > 0
                                                                    ? "可点击「一键清理失效」隐藏失效源（随时可恢复）。"
                                                                    : "全部片源状态良好。"));
                                        }
                                    }
                                });
                    }
                });
    }

    void hideProbedDeadSites() {
        if (lastHealthResults == null || lastHealthResults.isEmpty()) return;
        try {
            JSONObject data = readSiteEditsJson();
            JSONArray hidden = data.optJSONArray("hidden");
            if (hidden == null) hidden = new JSONArray();
            java.util.Set<String> hiddenSet = new java.util.HashSet<String>();
            for (int i = 0; i < hidden.length(); i++) {
                hiddenSet.add(hidden.optString(i, ""));
            }
            int added = 0;
            for (int i = 0; i < sites.size(); i++) {
                LiteCatalog.Site s = sites.get(i);
                LiteSourceHealth.ProbeResult pr = lastHealthResults.get(s.siteId());
                if (pr != null && !pr.alive && hiddenSet.add(s.siteId())) {
                    hidden.put(s.siteId());
                    added++;
                }
            }
            data.put("hidden", hidden);
            writeSiteEditsJson(data);
            lastHealthResults = Collections.emptyMap();
            loadConfiguredSites();
            manageSites();
            if (status != null) {
                status.setText("已清理隐藏 " + added + " 个失效片源（可随时在「恢复已删线路」中还原）。");
            }
        } catch (Exception err) {
            if (status != null) status.setText("清理失败：" + err.getMessage());
        }
    }

    void subscriptionsPage() {
        base("多订阅管理");
        String currentAddr = getPreferences(0).getString("address", "").trim();
        final List<LiteStore.SubscriptionEntry> subs = LiteStore.getSubscriptions(this);
        status.setText("已保存 " + subs.size() + " 条订阅配置，点击即可一键切换导入：");
        List<View> topBtns = new ArrayList<View>();
        topBtns.add(
                makeActionButton(
                        "新增订阅地址",
                        true,
                        new Runnable() {
                            public void run() {
                                importUrlPage();
                            }
                        }));
        topBtns.add(
                makeActionButton(
                        "手机扫码控制台",
                        false,
                        new Runnable() {
                            public void run() {
                                configure();
                            }
                        }));
        topBtns.add(
                makeActionButton(
                        "返回首页",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        addGridViews(page, topBtns, isTvOrLandscape() ? 3 : 2, 46);

        if (subs.isEmpty()) {
            page.addView(text("暂无已保存的历史订阅。导入任意配置地址后将自动记录在此。", 14));
            return;
        }
        for (int i = 0; i < subs.size(); i++) {
            final LiteStore.SubscriptionEntry entry = subs.get(i);
            boolean active = entry.url.equals(currentAddr);
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            TextView useBtn =
                    makeActionButton(
                            (active ? "★ [当前] " : "")
                                    + (entry.name.length() > 0 ? entry.name : "订阅")
                                    + " · "
                                    + truncate(entry.url, 38),
                            active,
                            new Runnable() {
                                public void run() {
                                    importSubscriptionUrlAsync(entry.name, entry.url);
                                }
                            });
            row.addView(useBtn, new LinearLayout.LayoutParams(0, dp(46), 1f));
            TextView delBtn =
                    makeActionButton(
                            "删除",
                            false,
                            new Runnable() {
                                public void run() {
                                    LiteStore.removeSubscription(LiteActivity.this, entry.url);
                                    subscriptionsPage();
                                }
                            });
            LinearLayout.LayoutParams delLp = new LinearLayout.LayoutParams(dp(84), dp(46));
            delLp.leftMargin = dp(8);
            row.addView(delBtn, delLp);
            LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(-1, -2);
            rowLp.bottomMargin = dp(8);
            page.addView(row, rowLp);
        }
    }

    void importSubscriptionUrlAsync(final String subName, final String rawAddr) {
        status.setText("正在拉取并切换订阅…");
        work(
                new Job() {
                    public void run() throws Exception {
                        final String normalized = LiteCatalog.http(rawAddr);
                        final String raw =
                                LiteCatalog.importConfig(
                                        LiteCatalog.fetchConfig(normalized), normalized);
                        LiteCatalog.parse(raw, normalized);
                        synchronized (importLock) {
                            long ts = System.currentTimeMillis();
                            getPreferences(0)
                                    .edit()
                                    .putString("address", normalized)
                                    .putString("config", raw)
                                    .putLong("sub_updated_at", ts)
                                    .commit();
                            clearSubTombstone(normalized, raw);
                            LiteStore.saveSubscription(LiteActivity.this, subName, normalized);
                        }
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        if (dead) return;
                                        onSubscriptionReplaced(true);
                                        scheduleAutoPush(true);
                                        home();
                                    }
                                });
                    }
                });
    }

    void drivesPage() {
        base("个人网盘 (AList / WebDAV)");
        final List<LiteStore.DriveEntry> drives = LiteStore.getDrives(this);
        status.setText("挂载个人 AList 或 WebDAV 目录，添加后将直接出现在片源列表中，支持目录浏览与播放：");
        List<View> topBtns = new ArrayList<View>();
        topBtns.add(
                makeActionButton(
                        "添加 AList 网盘",
                        true,
                        new Runnable() {
                            public void run() {
                                addDrivePage("alist");
                            }
                        }));
        topBtns.add(
                makeActionButton(
                        "添加 WebDAV 网盘",
                        false,
                        new Runnable() {
                            public void run() {
                                addDrivePage("webdav");
                            }
                        }));
        topBtns.add(
                makeActionButton(
                        "手机扫码添加",
                        false,
                        new Runnable() {
                            public void run() {
                                configure();
                            }
                        }));
        topBtns.add(
                makeActionButton(
                        "返回首页",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        addGridViews(page, topBtns, isTvOrLandscape() ? 4 : 2, 46);

        if (drives.isEmpty()) {
            page.addView(text("尚未挂载个人网盘，可点击上方添加或使用手机扫码控制台快速输入。", 14));
            return;
        }
        for (int i = 0; i < drives.size(); i++) {
            final LiteStore.DriveEntry d = drives.get(i);
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            TextView openBtn =
                    makeActionButton(
                            "[" + d.kind.toUpperCase(Locale.ROOT) + "] " + d.name + " · " + truncate(d.url, 32),
                            false,
                            new Runnable() {
                                public void run() {
                                    loadConfiguredSites();
                                    LiteCatalog.Site site = d.toLiteSite();
                                    selected = site;
                                    catalog("", "", 1);
                                }
                            });
            row.addView(openBtn, new LinearLayout.LayoutParams(0, dp(46), 1f));
            TextView delBtn =
                    makeActionButton(
                            "移除",
                            false,
                            new Runnable() {
                                public void run() {
                                    LiteStore.removeDrive(LiteActivity.this, d.id);
                                    loadConfiguredSites();
                                    drivesPage();
                                }
                            });
            LinearLayout.LayoutParams delLp = new LinearLayout.LayoutParams(dp(84), dp(46));
            delLp.leftMargin = dp(8);
            row.addView(delBtn, delLp);
            LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(-1, -2);
            rowLp.bottomMargin = dp(8);
            page.addView(row, rowLp);
        }
    }

    void addDrivePage(final String kind) {
        final boolean isDav = "webdav".equals(kind);
        base(isDav ? "添加 WebDAV 媒体库" : "添加 AList 网盘");
        status.setText(isDav ? "请输入 WebDAV 目录地址及账号（公开只读可留空）：" : "请输入 AList 站点地址（支持 v2/v3）：");

        final EditText nameEt = new EditText(this);
        nameEt.setSingleLine();
        nameEt.setTextColor(0xffffffff);
        nameEt.setHint("显示名称（如：家庭 NAS）");
        page.addView(nameEt);

        final EditText urlEt = new EditText(this);
        urlEt.setSingleLine();
        urlEt.setTextColor(0xffffffff);
        urlEt.setHint(isDav ? "https://…/dav" : "https://…");
        page.addView(urlEt);

        final EditText userEt = new EditText(this);
        userEt.setSingleLine();
        userEt.setTextColor(0xffffffff);
        userEt.setHint("用户名（可选）");
        page.addView(userEt);

        final EditText passEt = new EditText(this);
        passEt.setSingleLine();
        passEt.setTextColor(0xffffffff);
        passEt.setHint("密码（可选）");
        passEt.setInputType(
                android.text.InputType.TYPE_CLASS_TEXT
                        | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        page.addView(passEt);

        button(
                "保存并挂载网盘",
                new Runnable() {
                    public void run() {
                        String u = urlEt.getText().toString().trim();
                        try {
                            u = LiteCatalog.http(u);
                        } catch (Exception e) {
                            status.setText("请输入有效的 HTTP(S) 网盘地址");
                            return;
                        }
                        LiteStore.DriveEntry entry = new LiteStore.DriveEntry();
                        entry.kind = isDav ? "webdav" : "alist";
                        entry.name = nameEt.getText().toString().trim();
                        if (entry.name.length() == 0) {
                            entry.name = isDav ? "WebDAV 网盘" : "AList 网盘";
                        }
                        entry.url = u;
                        entry.user = userEt.getText().toString().trim();
                        entry.pass = passEt.getText().toString();
                        LiteStore.saveDrive(LiteActivity.this, entry);
                        loadConfiguredSites();
                        drivesPage();
                    }
                });
        button(
                "返回网盘列表",
                new Runnable() {
                    public void run() {
                        drivesPage();
                    }
                });
    }

    ConfigServer.AdminHandler createPhoneAdminHandler() {
        return new ConfigServer.AdminHandler() {
            @Override
            public String renderSummaryHtml() {
                LiteCacheManager.CacheStats cs = LiteCacheManager.inspect(LiteActivity.this);
                int subCnt = LiteStore.getSubscriptions(LiteActivity.this).size();
                int drvCnt = LiteStore.getDrives(LiteActivity.this).size();
                return "<p>当前已加载片源：<strong>"
                        + sites.size()
                        + "</strong> 个 · 已存订阅：<strong>"
                        + subCnt
                        + "</strong> 条 · 个人网盘：<strong>"
                        + drvCnt
                        + "</strong> 个 · 本地缓存：<strong>"
                        + LiteCacheManager.formatBytes(cs.totalBytes)
                        + "</strong></p>";
            }

            @Override
            public String handleAdminAction(String action, Map<String, String> params)
                    throws Exception {
                if ("import_sub".equals(action)) {
                    String u = params.get("url");
                    String n = params.get("name");
                    if (u == null || u.trim().length() == 0) {
                        throw new java.io.IOException("请输入配置地址");
                    }
                    final String normalized = LiteCatalog.http(u.trim());
                    final String raw =
                            LiteCatalog.importConfig(
                                    LiteCatalog.fetchConfig(normalized), normalized);
                    LiteCatalog.parse(raw, normalized);
                    synchronized (importLock) {
                        getPreferences(0)
                                .edit()
                                .putString("address", normalized)
                                .putString("config", raw)
                                .putLong("sub_updated_at", System.currentTimeMillis())
                                .commit();
                        clearSubTombstone(normalized, raw);
                        LiteStore.saveSubscription(LiteActivity.this, n, normalized);
                    }
                    ui.post(
                            new Runnable() {
                                public void run() {
                                    if (!dead) {
                                        onSubscriptionReplaced(false);
                                        scheduleAutoPush(true);
                                    }
                                }
                            });
                    return "订阅配置已保存并导入到电视！";
                }
                if ("add_drive".equals(action)) {
                    String u = params.get("url");
                    if (u == null || u.trim().length() == 0) {
                        throw new java.io.IOException("请输入网盘地址");
                    }
                    LiteStore.DriveEntry entry = new LiteStore.DriveEntry();
                    entry.kind = "webdav".equalsIgnoreCase(params.get("kind")) ? "webdav" : "alist";
                    entry.name = params.get("name") != null ? params.get("name").trim() : "";
                    if (entry.name.length() == 0) {
                        entry.name = "webdav".equals(entry.kind) ? "WebDAV 网盘" : "AList 网盘";
                    }
                    entry.url = LiteCatalog.http(u.trim());
                    entry.user = params.get("user") != null ? params.get("user").trim() : "";
                    entry.pass = params.get("pass") != null ? params.get("pass") : "";
                    LiteStore.saveDrive(LiteActivity.this, entry);
                    ui.post(
                            new Runnable() {
                                public void run() {
                                    if (!dead) loadConfiguredSites();
                                }
                            });
                    return "已挂载网盘「" + entry.name + "」到电视片源列表！";
                }
                if ("clear_cache".equals(action)) {
                    long freed = LiteCacheManager.clearAll(LiteActivity.this);
                    return "已清理电视端缓存：" + LiteCacheManager.formatBytes(freed);
                }
                throw new java.io.IOException("未知操作");
            }
        };
    }

    void loadDanmakuAsync(final String danmakuUrl, final Map<String, String> headers) {
        if (danmakuUrl == null || danmakuUrl.trim().length() == 0) return;
        final int ticket = epoch;
        io.execute(
                new Runnable() {
                    public void run() {
                        try {
                            final List<LiteDanmakuView.DanmakuItem> loaded =
                                    LiteDanmakuView.loadFromUrl(danmakuUrl.trim(), headers);
                            ui.post(
                                    new Runnable() {
                                        public void run() {
                                            if (dead
                                                    || ticket != epoch
                                                    || playerDanmakuView == null) return;
                                            playerDanmakuView.setItems(loaded);
                                            playerDanmakuView.setDanmakuEnabled(danmakuEnabled);
                                            if (danmakuBtnView != null) {
                                                danmakuBtnView.setText(
                                                        "弹幕："
                                                                + (danmakuEnabled ? "开" : "关")
                                                                + "("
                                                                + loaded.size()
                                                                + ")");
                                            }
                                        }
                                    });
                        } catch (Throwable ignored) {
                        }
                    }
                });
    }

    void loadSubtitleAsync(final String subtitleUrl, final Map<String, String> headers) {
        if (subtitleUrl == null || subtitleUrl.trim().length() == 0) return;
        final int ticket = epoch;
        io.execute(
                new Runnable() {
                    public void run() {
                        try {
                            final LiteSubtitleEngine engine =
                                    LiteSubtitleEngine.loadUrl(subtitleUrl.trim(), headers);
                            ui.post(
                                    new Runnable() {
                                        public void run() {
                                            if (dead || ticket != epoch) return;
                                            activeSubtitleEngine = engine;
                                            if (subtitleBtnView != null) {
                                                subtitleBtnView.setText(
                                                        "字幕："
                                                                + (subtitleEnabled ? "开" : "关")
                                                                + "("
                                                                + engine.size()
                                                                + ")");
                                            }
                                        }
                                    });
                        } catch (Throwable ignored) {
                        }
                    }
                });
    }

    void editSite(final LiteCatalog.Site site) {
        base(site.name);
        String g = site.group == null || site.group.length() == 0 ? "默认分组" : site.group;
        status.setText(
                "分组："
                        + g
                        + " · 状态："
                        + (site.supported ? "可直接浏览" : "尚未兼容")
                        + (site.api != null && site.api.length() > 0 ? " · " + site.api : ""));
        if (site.supported) {
            button(
                    "设为默认偏好源 / 取消",
                    new Runnable() {
                        public void run() {
                            String identity = site.key + "\n" + site.api;
                            String prev = getPreferences(0).getString("preferred_site_identity", "");
                            boolean same = identity.equals(prev) || site.siteId().equals(prev);
                            getPreferences(0)
                                    .edit()
                                    .putString("preferred_site_identity", same ? "" : identity)
                                    .commit();
                            home();
                        }
                    });
        }
        button(
                "修改所属分组（当前：" + g + "）",
                new Runnable() {
                    public void run() {
                        changeSiteGroupPage(site);
                    }
                });
        button(
                "手动编辑线路参数（名称 / 分组 / 接口 / 解析 / 扩展）",
                new Runnable() {
                    public void run() {
                        editSiteFieldsPage(site);
                    }
                });
        JSONObject overrides = readSiteEditsJson().optJSONObject("overrides");
        if (overrides != null
                && (overrides.has(site.siteId()) || overrides.has(site.originalKey))) {
            button(
                    "恢复该线路原始配置",
                    new Runnable() {
                        public void run() {
                            JSONObject data = readSiteEditsJson();
                            JSONObject ov = data.optJSONObject("overrides");
                            if (ov != null) {
                                ov.remove(site.siteId());
                                ov.remove(site.originalKey);
                            }
                            writeSiteEditsJson(data);
                            loadConfiguredSites();
                            manageSites();
                        }
                    });
        }
        String[] titles = {"移到首位", "上移", "下移", "删除这条线路"};
        final int[] actionCodes = {2, 0, 1, 3};
        for (int i = 0; i < titles.length; i++) {
            final int action = actionCodes[i];
            button(
                    titles[i],
                    new Runnable() {
                        public void run() {
                            if (action == 3) {
                                base("删除「" + site.name + "」？");
                                status.setText("删除后可在“管理线路 → 恢复已删线路”中随时找回。");
                                button(
                                        "确认删除该线路",
                                        new Runnable() {
                                            public void run() {
                                                saveSiteEdit(site, 3);
                                            }
                                        });
                                button(
                                        "取消",
                                        new Runnable() {
                                            public void run() {
                                                editSite(site);
                                            }
                                        });
                            } else {
                                saveSiteEdit(site, action);
                            }
                        }
                    });
        }
        button(
                "返回管理线路",
                new Runnable() {
                    public void run() {
                        manageSites();
                    }
                });
    }

    void upsertSiteOverrideField(LiteCatalog.Site site, String field, Object value)
            throws JSONException {
        JSONObject data = readSiteEditsJson();
        JSONObject overrides = data.optJSONObject("overrides");
        if (overrides == null) {
            overrides = new JSONObject();
            data.put("overrides", overrides);
        }
        String id = site.siteId();
        JSONObject item = overrides.optJSONObject(id);
        if (item == null && site.originalKey != null) {
            JSONObject legacy = overrides.optJSONObject(site.originalKey);
            if (legacy != null) item = new JSONObject(legacy.toString());
        }
        if (item == null) item = new JSONObject();
        item.put(field, value);
        overrides.put(id, item);
        writeSiteEditsJson(data);
    }

    void changeSiteGroupPage(final LiteCatalog.Site site) {
        base("修改分组 · " + site.name);
        status.setText("可一键选择常用分组，或在下方输入自定义分组名称：");
        List<String> groups = collectExistingSiteGroups();
        List<View> grpBtns = new ArrayList<View>();
        for (int i = 0; i < groups.size(); i++) {
            final String grp = groups.get(i);
            grpBtns.add(
                    makeActionButton(
                            grp,
                            grp.equals(site.group),
                            new Runnable() {
                                public void run() {
                                    try {
                                        upsertSiteOverrideField(site, "group", grp);
                                        loadConfiguredSites();
                                        manageSites();
                                    } catch (JSONException ignored) {
                                    }
                                }
                            }));
        }
        addGridViews(page, grpBtns, isTvOrLandscape() ? 4 : 2, 44);

        final EditText customGroup = new EditText(this);
        customGroup.setSingleLine();
        customGroup.setTextColor(0xffffffff);
        customGroup.setHint("输入新分组名称（最多 32 字）…");
        customGroup.setText(site.group == null ? "默认分组" : site.group);
        page.addView(customGroup);
        button(
                "保存自定义分组",
                new Runnable() {
                    public void run() {
                        String grp = customGroup.getText().toString().trim();
                        if (grp.length() == 0) grp = "默认分组";
                        if (grp.length() > 32) grp = grp.substring(0, 32);
                        try {
                            upsertSiteOverrideField(site, "group", grp);
                            loadConfiguredSites();
                            manageSites();
                        } catch (JSONException ignored) {
                        }
                    }
                });
        button(
                "取消",
                new Runnable() {
                    public void run() {
                        editSite(site);
                    }
                });
    }

    void editSiteFieldsPage(final LiteCatalog.Site site) {
        base("编辑线路 · " + site.name);
        status.setText("修改后仅保存在本机并自动覆盖原订阅对应线路，刷新订阅不会丢失：");

        page.addView(text("线路名称", 13));
        final EditText nameInput = new EditText(this);
        nameInput.setSingleLine();
        nameInput.setTextColor(0xffffffff);
        nameInput.setText(site.name);
        page.addView(nameInput);

        page.addView(text("所属分组", 13));
        final EditText groupInput = new EditText(this);
        groupInput.setSingleLine();
        groupInput.setTextColor(0xffffffff);
        groupInput.setText(site.group == null ? "默认分组" : site.group);
        page.addView(groupInput);

        page.addView(text("接口地址 (API，填写 http(s):// 标准苹果 CMS JSON/XML 地址可直接启用)", 13));
        final EditText apiInput = new EditText(this);
        apiInput.setSingleLine();
        apiInput.setTextColor(0xffffffff);
        apiInput.setText(site.api == null ? "" : site.api);
        page.addView(apiInput);

        page.addView(text("解析前缀 (playUrl，可选 http(s)://，留空则沿用全局解析路由)", 13));
        final EditText playUrlInput = new EditText(this);
        playUrlInput.setSingleLine();
        playUrlInput.setTextColor(0xffffffff);
        final String initialDisplayedPlayUrl =
                site.explicitSitePlayUrl && site.playUrl != null ? site.playUrl : "";
        playUrlInput.setText(initialDisplayedPlayUrl);
        page.addView(playUrlInput);

        page.addView(text("扩展参数 (ext，可选)", 13));
        final EditText extInput = new EditText(this);
        extInput.setSingleLine();
        extInput.setTextColor(0xffffffff);
        extInput.setText(site.ext == null ? "" : String.valueOf(site.ext));
        page.addView(extInput);

        final boolean[] searchableState = new boolean[] {site.searchable};
        final TextView searchableBtn =
                makeActionButton(
                        "参与全站聚合搜索：" + (searchableState[0] ? "开启" : "关闭"),
                        searchableState[0],
                        null);
        searchableBtn.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        searchableState[0] = !searchableState[0];
                        searchableBtn.setText(
                                "参与全站聚合搜索：" + (searchableState[0] ? "开启" : "关闭"));
                    }
                });
        page.addView(searchableBtn);

        button(
                "保存线路修改",
                new Runnable() {
                    public void run() {
                        String newName = nameInput.getText().toString().trim();
                        if (newName.length() == 0) {
                            status.setText("线路名称不能为空");
                            return;
                        }
                        String newGroup = groupInput.getText().toString().trim();
                        if (newGroup.length() == 0) newGroup = "默认分组";
                        if (newGroup.length() > 32) newGroup = newGroup.substring(0, 32);
                        String newApi = apiInput.getText().toString().trim();
                        String newPlayUrl = playUrlInput.getText().toString().trim();
                        if (newPlayUrl.length() > 0) {
                            try {
                                newPlayUrl = LiteCatalog.http(newPlayUrl);
                            } catch (Exception e) {
                                status.setText("解析前缀须为合法的 HTTP(S) 地址或留空");
                                return;
                            }
                        }
                        String newExt = extInput.getText().toString().trim();
                        try {
                            JSONObject data = readSiteEditsJson();
                            JSONObject overrides = data.optJSONObject("overrides");
                            if (overrides == null) {
                                overrides = new JSONObject();
                                data.put("overrides", overrides);
                            }
                            JSONObject prevOv = overrides.optJSONObject(site.siteId());
                            if (prevOv == null && site.key != null && site.key.length() > 0) {
                                prevOv = overrides.optJSONObject(site.key);
                            }
                            JSONObject ov =
                                    prevOv != null
                                            ? new JSONObject(prevOv.toString())
                                            : new JSONObject();
                            ov.put("name", newName);
                            ov.put("group", newGroup);
                            String origApi = site.api == null ? "" : site.api.trim();
                            String baseApi =
                                    site.originalApi != null
                                                    && site.originalApi.trim().length() > 0
                                            ? site.originalApi.trim()
                                            : origApi;
                            if (!newApi.equals(origApi)) {
                                ov.remove("type");
                                if (newApi.length() == 0 || newApi.equals(baseApi)) {
                                    ov.remove("api");
                                } else {
                                    ov.put("api", newApi);
                                }
                            }
                            if (!newPlayUrl.equals(initialDisplayedPlayUrl)) {
                                ov.put("playUrl", newPlayUrl);
                                ov.put("playUrlExplicit", newPlayUrl.length() > 0);
                            }
                            ov.put("ext", newExt);
                            ov.put("searchable", searchableState[0]);
                            overrides.put(site.siteId(), ov);
                            if (!writeSiteEditsJson(data)) {
                                status.setText("保存失败，请重试");
                                return;
                            }
                            if (selected != null && selected.siteId().equals(site.siteId())) {
                                selected = null;
                            }
                            loadConfiguredSites();
                            manageSites();
                        } catch (JSONException e) {
                            status.setText("保存线路参数失败");
                        }
                    }
                });
        button(
                "取消",
                new Runnable() {
                    public void run() {
                        editSite(site);
                    }
                });
    }

    void batchGroupSitesPage() {
        loadConfiguredSites();
        base("批量移动分组");
        status.setText("点击下方线路切换勾选状态，随后选择或输入目标分组统一归类：");
        final List<String> checkedIds = new ArrayList<String>();
        final List<TextView> itemViews = new ArrayList<TextView>();

        final EditText targetGroupInput = new EditText(this);
        targetGroupInput.setSingleLine();
        targetGroupInput.setTextColor(0xffffffff);
        targetGroupInput.setHint("目标分组名称（如：高清主力 / 备用线路）");
        targetGroupInput.setText(selectedSiteGroup.length() > 0 ? selectedSiteGroup : "常用推荐");
        page.addView(targetGroupInput);

        HorizontalScrollView presetScroll = new HorizontalScrollView(this);
        presetScroll.setHorizontalScrollBarEnabled(false);
        LinearLayout presetRow = new LinearLayout(this);
        presetRow.setOrientation(LinearLayout.HORIZONTAL);
        presetScroll.addView(presetRow);
        page.addView(presetScroll);
        List<String> presets = collectExistingSiteGroups();
        for (int i = 0; i < presets.size(); i++) {
            final String g = presets.get(i);
            addInteractiveChip(
                    presetRow,
                    g,
                    false,
                    new Runnable() {
                        public void run() {
                            targetGroupInput.setText(g);
                        }
                    });
        }

        List<View> batchOps = new ArrayList<View>();
        batchOps.add(
                makeActionButton(
                        "全选当前列表",
                        false,
                        new Runnable() {
                            public void run() {
                                checkedIds.clear();
                                for (int i = 0; i < sites.size(); i++) {
                                    LiteCatalog.Site s = sites.get(i);
                                    checkedIds.add(s.siteId());
                                    if (i < itemViews.size()) {
                                        itemViews
                                                .get(i)
                                                .setText("☑ " + s.name + " [" + s.group + "]");
                                    }
                                }
                            }
                        }));
        batchOps.add(
                makeActionButton(
                        "全选未兼容线路",
                        false,
                        new Runnable() {
                            public void run() {
                                checkedIds.clear();
                                for (int i = 0; i < sites.size(); i++) {
                                    LiteCatalog.Site s = sites.get(i);
                                    boolean pick = !s.supported;
                                    if (pick) checkedIds.add(s.siteId());
                                    if (i < itemViews.size()) {
                                        itemViews
                                                .get(i)
                                                .setText(
                                                        (pick ? "☑ " : "☐ ")
                                                                + s.name
                                                                + " ["
                                                                + s.group
                                                                + "]");
                                    }
                                }
                            }
                        }));
        batchOps.add(
                makeActionButton(
                        "移动已选线路到该分组",
                        true,
                        new Runnable() {
                            public void run() {
                                if (checkedIds.isEmpty()) {
                                    status.setText("请至少勾选一条线路");
                                    return;
                                }
                                String grp = targetGroupInput.getText().toString().trim();
                                if (grp.length() == 0) grp = "默认分组";
                                if (grp.length() > 32) grp = grp.substring(0, 32);
                                try {
                                    JSONObject data = readSiteEditsJson();
                                    JSONObject overrides = data.optJSONObject("overrides");
                                    if (overrides == null) {
                                        overrides = new JSONObject();
                                        data.put("overrides", overrides);
                                    }
                                    for (int i = 0; i < checkedIds.size(); i++) {
                                        String id = checkedIds.get(i);
                                        JSONObject ov = overrides.optJSONObject(id);
                                        if (ov == null) ov = new JSONObject();
                                        ov.put("group", grp);
                                        overrides.put(id, ov);
                                    }
                                    writeSiteEditsJson(data);
                                    selectedSiteGroup = grp;
                                    loadConfiguredSites();
                                    manageSites();
                                } catch (JSONException ignored) {
                                }
                            }
                        }));
        batchOps.add(
                makeActionButton(
                        "取消",
                        false,
                        new Runnable() {
                            public void run() {
                                manageSites();
                            }
                        }));
        addGridViews(page, batchOps, isTvOrLandscape() ? 4 : 2, 44);

        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < sites.size(); i++) {
            final LiteCatalog.Site s = sites.get(i);
            final String id = s.siteId();
            final TextView b =
                    makeActionButton("☐ " + s.name + " [" + s.group + "]", false, null);
            b.setOnClickListener(
                    new View.OnClickListener() {
                        public void onClick(View v) {
                            if (checkedIds.contains(id)) {
                                checkedIds.remove(id);
                                b.setText("☐ " + s.name + " [" + s.group + "]");
                            } else {
                                checkedIds.add(id);
                                b.setText("☑ " + s.name + " [" + s.group + "]");
                            }
                        }
                    });
            itemViews.add(b);
            cards.add(b);
        }
        addGridViews(page, cards, siteColumns(), 46);
    }

    void batchDeleteSitesPage() {
        loadConfiguredSites();
        base("批量删除线路");
        status.setText("勾选不需要的线路后点击“确认删除已选线路”（删除后可随时恢复）：");
        final List<String> checkedIds = new ArrayList<String>();
        final List<TextView> itemViews = new ArrayList<TextView>();

        List<View> batchOps = new ArrayList<View>();
        batchOps.add(
                makeActionButton(
                        "一键勾选全部未兼容线路",
                        false,
                        new Runnable() {
                            public void run() {
                                checkedIds.clear();
                                for (int i = 0; i < sites.size(); i++) {
                                    LiteCatalog.Site s = sites.get(i);
                                    boolean pick = !s.supported;
                                    if (pick) checkedIds.add(s.siteId());
                                    if (i < itemViews.size()) {
                                        itemViews
                                                .get(i)
                                                .setText(
                                                        (pick ? "☑ " : "☐ ")
                                                                + s.name
                                                                + (s.supported ? "" : " · 未兼容"));
                                    }
                                }
                            }
                        }));
        batchOps.add(
                makeActionButton(
                        "确认删除已选线路",
                        true,
                        new Runnable() {
                            public void run() {
                                if (checkedIds.isEmpty()) {
                                    status.setText("请先勾选要删除的线路");
                                    return;
                                }
                                try {
                                    JSONObject data = readSiteEditsJson();
                                    JSONArray hidden = data.optJSONArray("hidden");
                                    if (hidden == null) hidden = new JSONArray();
                                    List<String> existing = new ArrayList<String>();
                                    for (int i = 0; i < hidden.length(); i++) {
                                        existing.add(hidden.optString(i));
                                    }
                                    for (int i = 0; i < checkedIds.size(); i++) {
                                        String id = checkedIds.get(i);
                                        if (!existing.contains(id)) {
                                            hidden.put(id);
                                            existing.add(id);
                                        }
                                        if (selected != null && id.equals(selected.siteId())) {
                                            selected = null;
                                        }
                                    }
                                    data.put("hidden", hidden);
                                    writeSiteEditsJson(data);
                                    loadConfiguredSites();
                                    manageSites();
                                } catch (JSONException ignored) {
                                }
                            }
                        }));
        batchOps.add(
                makeActionButton(
                        "取消",
                        false,
                        new Runnable() {
                            public void run() {
                                manageSites();
                            }
                        }));
        addGridViews(page, batchOps, isTvOrLandscape() ? 3 : 2, 44);

        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < sites.size(); i++) {
            final LiteCatalog.Site s = sites.get(i);
            final String id = s.siteId();
            final String suffix = s.supported ? "" : " · 未兼容";
            final TextView b = makeActionButton("☐ " + s.name + suffix, false, null);
            b.setOnClickListener(
                    new View.OnClickListener() {
                        public void onClick(View v) {
                            if (checkedIds.contains(id)) {
                                checkedIds.remove(id);
                                b.setText("☐ " + s.name + suffix);
                            } else {
                                checkedIds.add(id);
                                b.setText("☑ " + s.name + suffix);
                            }
                        }
                    });
            itemViews.add(b);
            cards.add(b);
        }
        addGridViews(page, cards, siteColumns(), 46);
    }

    void restoreHiddenSitesPage() {
        base("恢复已删线路");
        final JSONObject data = readSiteEditsJson();
        final JSONArray hidden = data.optJSONArray("hidden");
        if (hidden == null || hidden.length() == 0) {
            status.setText("当前没有已删除的线路。");
            button(
                    "返回管理线路",
                    new Runnable() {
                        public void run() {
                            manageSites();
                        }
                    });
            return;
        }
        status.setText("点击任意线路即可单独恢复，或点击“全部恢复”找回所有已删除线路：");
        button(
                "全部恢复 (" + hidden.length() + ")",
                new Runnable() {
                    public void run() {
                        data.remove("hidden");
                        writeSiteEditsJson(data);
                        loadConfiguredSites();
                        manageSites();
                    }
                });

        List<LiteCatalog.Site> rawSites = loadRawConfiguredSites();
        Map<String, String> idToName = new LinkedHashMap<String, String>();
        for (int i = 0; i < rawSites.size(); i++) {
            LiteCatalog.Site rs = rawSites.get(i);
            idToName.put(rs.siteId(), rs.name);
            idToName.put(rs.key, rs.name);
        }

        List<View> btns = new ArrayList<View>();
        for (int i = 0; i < hidden.length(); i++) {
            final String token = hidden.optString(i, "");
            if (token.length() == 0) continue;
            String display = idToName.get(token);
            if (display == null || display.length() == 0) {
                int nl = token.indexOf('\n');
                display = nl > 0 ? token.substring(0, nl) : token;
            }
            btns.add(
                    makeActionButton(
                            "恢复：" + display,
                            false,
                            new Runnable() {
                                public void run() {
                                    JSONArray next = new JSONArray();
                                    for (int j = 0; j < hidden.length(); j++) {
                                        String item = hidden.optString(j, "");
                                        if (!token.equals(item)) next.put(item);
                                    }
                                    try {
                                        data.put("hidden", next);
                                        writeSiteEditsJson(data);
                                    } catch (JSONException ignored) {
                                    }
                                    restoreHiddenSitesPage();
                                }
                            }));
        }
        addGridViews(page, btns, siteColumns(), 46);
        button(
                "返回管理线路",
                new Runnable() {
                    public void run() {
                        manageSites();
                    }
                });
    }

    void saveSiteEdit(LiteCatalog.Site site, int action) {
        try {
            JSONObject data = readSiteEditsJson();
            List<LiteCatalog.Site> nextSites = new ArrayList<LiteCatalog.Site>(sites);
            int index = -1;
            for (int i = 0; i < nextSites.size(); i++) {
                if (nextSites.get(i).siteId().equals(site.siteId())) {
                    index = i;
                    break;
                }
            }
            if (index < 0) return;
            nextSites.remove(index);
            if (action == 3) {
                JSONArray hidden = data.optJSONArray("hidden");
                if (hidden == null) hidden = new JSONArray();
                hidden.put(site.siteId());
                data.put("hidden", hidden);
                if (selected != null && selected.siteId().equals(site.siteId())) {
                    selected = null;
                }
            } else {
                nextSites.add(
                        action == 2
                                ? 0
                                : Math.max(
                                        0,
                                        Math.min(nextSites.size(), index + (action == 0 ? -1 : 1))),
                        site);
            }
            JSONArray order = new JSONArray();
            for (int i = 0; i < nextSites.size(); i++) {
                order.put(nextSites.get(i).siteId());
            }
            data.put("order", order);
            if (!writeSiteEditsJson(data)) {
                status.setText("线路变更未能保存，请重试");
                return;
            }
            sites = nextSites;
            manageSites();
        } catch (JSONException failed) {
            status.setText("无法保存线路");
        }
    }

    void importUrlPage() {
        base("输入配置地址");
        button(
                "连接 Emby 媒体库",
                new Runnable() {
                    public void run() {
                        com.pilipala.emby.EmbyAccounts.connect(
                                LiteActivity.this,
                                new com.pilipala.emby.EmbyAccounts.OnConnected() {
                                    public void save(JSONObject site) throws Exception {
                                        JSONObject libraries =
                                                new JSONObject(
                                                        getPreferences(0)
                                                                .getString("emby_libraries", "{}"));
                                        libraries.put(site.getString("key"), site);
                                        if (!getPreferences(0)
                                                .edit()
                                                .putString("emby_libraries", libraries.toString())
                                                .commit())
                                            throw new java.io.IOException("无法保存 Emby 来源");
                                        home();
                                    }
                                });
                    }
                });
        status.setText("请输入合法获取的 HTTP(S) JSON / 多仓配置地址：");
        final EditText input = new EditText(this);
        input.setSingleLine();
        input.setTextColor(0xffffffff);
        input.setHint("https://…/config.json");
        input.setText(getPreferences(0).getString("address", ""));
        page.addView(input);
        button(
                "导入并保存配置",
                new Runnable() {
                    public void run() {
                        final String addr = input.getText().toString().trim();
                        if (addr.length() == 0) {
                            status.setText("请输入有效的 HTTP(S) 配置地址");
                            return;
                        }
                        work(
                                new Job() {
                                    public void run() throws Exception {
                                        if (com.pilipala.emby.CheckedScript.matches(addr)) {
                                            com.pilipala.emby.CheckedScript.read(addr);
                                            throw new java.io.IOException(
                                                    "脚本校验通过，轻量版需要标准版的脚本运行环境");
                                        }
                                        final String normalized = LiteCatalog.http(addr);
                                        final String raw =
                                                LiteCatalog.importConfig(
                                                        LiteCatalog.fetchConfig(normalized),
                                                        normalized);
                                        LiteCatalog.parse(raw, normalized);
                                        synchronized (importLock) {
                                            long ts = System.currentTimeMillis();
                                            getPreferences(0)
                                                    .edit()
                                                    .putString("address", normalized)
                                                    .putString("config", raw)
                                                    .putLong("sub_updated_at", ts)
                                                    .commit();
                                            clearSubTombstone(normalized, raw);
                                            LiteStore.saveSubscription(
                                                    LiteActivity.this, "", normalized);
                                        }
                                        ui.post(
                                                new Runnable() {
                                                    public void run() {
                                                        if (dead) return;
                                                        onSubscriptionReplaced(true);
                                                        scheduleAutoPush(true);
                                                        home();
                                                    }
                                                });
                                    }
                                });
                    }
                });
        button(
                "返回片库",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
    }

    void warehousePage() {
        base("切换子仓库");
        final String previous = getPreferences(0).getString("config", "");
        try {
            JSONArray rows =
                    LiteCatalog.decodeConfig(previous)
                            .getJSONArray(com.pilipala.source.Warehouse.DEPOTS);
            List<View> btns = new ArrayList<View>();
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.getJSONObject(i);
                final String address = row.getString("url");
                btns.add(
                        makeActionButton(
                                row.optString("name"),
                                false,
                                new Runnable() {
                                    public void run() {
                                        work(
                                                new Job() {
                                                    public void run() throws Exception {
                                                        String selectedRaw =
                                                                LiteCatalog.importConfig(
                                                                        LiteCatalog.fetchConfig(
                                                                                address),
                                                                        address);
                                                        String combined =
                                                                com.pilipala.source.Warehouse
                                                                        .retainDirectory(
                                                                                selectedRaw,
                                                                                address,
                                                                                previous,
                                                                                new com.pilipala
                                                                                        .source
                                                                                        .Warehouse
                                                                                        .Decoder() {
                                                                                    public JSONObject
                                                                                            decode(
                                                                                                    String
                                                                                                            text)
                                                                                                    throws Exception {
                                                                                        return LiteCatalog
                                                                                                .decodeConfig(
                                                                                                        text);
                                                                                    }
                                                                                });
                                                        LiteCatalog.parse(combined, address);
                                                        synchronized (importLock) {
                                                            if (!previous.equals(
                                                                    getPreferences(0)
                                                                            .getString(
                                                                                    "config", "")))
                                                                return;
                                                            String rootAddr =
                                                                    LiteCatalog.decodeConfig(
                                                                                    combined)
                                                                            .optString(
                                                                                    com.pilipala
                                                                                            .source
                                                                                            .Warehouse
                                                                                            .ROOT,
                                                                                    address);
                                                            if (!getPreferences(0)
                                                                    .edit()
                                                                    .putString("config", combined)
                                                                    .putString("address", rootAddr)
                                                                    .putLong(
                                                                            "sub_updated_at",
                                                                            System
                                                                                    .currentTimeMillis())
                                                                    .commit())
                                                                throw new java.io.IOException(
                                                                        "保存失败");
                                                            clearSubTombstone(rootAddr, combined);
                                                        }
                                                        ui.post(
                                                                new Runnable() {
                                                                    public void run() {
                                                                        if (dead) return;
                                                                        onSubscriptionReplaced(true);
                                                                        scheduleAutoPush(true);
                                                                        home();
                                                                    }
                                                                });
                                                    }
                                                });
                                    }
                                }));
            }
            addGridViews(page, btns, siteColumns(), 46);
        } catch (Exception e) {
            status.setText("无法读取仓库目录，请重新导入");
        }
        button(
                "返回片库",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
    }

    void configure() {
        base("手机扫码配置与局域网接收");
        final int session = epoch;
        status.setText("同一局域网下扫码可推送配置地址，也可在手机/电脑「多端网络同步」中扫码双向合并观看进度、收藏与公开订阅源。");
        try {
            pairing =
                    new ConfigServer(
                            new ConfigServer.Importer() {
                                public void apply(String address) throws Exception {
                                    String raw =
                                            LiteCatalog.importConfig(
                                                    LiteCatalog.fetchConfig(address), address);
                                    LiteCatalog.parse(raw, address);
                                    synchronized (importLock) {
                                        if (dead || pairing == null || epoch != session)
                                            throw new java.io.IOException();
                                        if (!getPreferences(0)
                                                .edit()
                                                .putString("address", address)
                                                .putString("config", raw)
                                                .putLong(
                                                        "sub_updated_at",
                                                        System.currentTimeMillis())
                                                .commit()) throw new java.io.IOException();
                                        clearSubTombstone(address, raw);
                                        LiteStore.saveSubscription(LiteActivity.this, "", address);
                                    }
                                    ui.post(
                                            new Runnable() {
                                                public void run() {
                                                    if (dead) return;
                                                    onSubscriptionReplaced(false);
                                                    scheduleAutoPush(true);
                                                    if (pairing != null && status != null) {
                                                        if (selected != null && selected.supported) {
                                                            status.setText(
                                                                    "配置已保存，当前源已切换为「"
                                                                            + selected.name
                                                                            + "」，可直接点击顶部“当前源”或“返回片库”浏览。");
                                                        } else {
                                                            status.setText(
                                                                    "配置已保存（当前配置无可直接浏览的标准点播源，可返回片库查看提示或进入「直播」）。");
                                                        }
                                                    }
                                                }
                                            });
                                }
                            },
                            createLanSyncHandler())
                            .withBindHandler(createLanBindHandler())
                            .withAdminHandler(createPhoneAdminHandler());
            String host = null;
            Enumeration<NetworkInterface> nets = NetworkInterface.getNetworkInterfaces();
            while (nets.hasMoreElements()) {
                Enumeration<InetAddress> addresses = nets.nextElement().getInetAddresses();
                while (addresses.hasMoreElements()) {
                    InetAddress a = addresses.nextElement();
                    if (a instanceof Inet4Address
                            && !a.isLoopbackAddress()
                            && a.isSiteLocalAddress()) host = a.getHostAddress();
                }
            }
            if (host == null) throw new java.io.IOException();
            String url = "http://" + host + ":" + pairing.port() + "/" + pairing.token;
            String qrPayload = pairing.bindQrUrl(host);
            BitMatrix matrix =
                    new MultiFormatWriter().encode(qrPayload, BarcodeFormat.QR_CODE, 320, 320);
            Bitmap bitmap = Bitmap.createBitmap(320, 320, Bitmap.Config.RGB_565);
            for (int y = 0; y < 320; y++)
                for (int x = 0; x < 320; x++)
                    bitmap.setPixel(x, y, matrix.get(x, y) ? 0xff000000 : 0xffffffff);
            ImageView qr = new ImageView(this);
            qr.setImageBitmap(bitmap);
            page.addView(qr, new LinearLayout.LayoutParams(dp(220), dp(220)));
            page.addView(text(url, 14));
        } catch (Throwable failure) {
            closePairing();
            status.setText("请先连接局域网，或点击下方直接输入配置地址。");
        }
        button(
                "多端网络同步（WebDAV / 连接其他设备）",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
        button(
                "直接输入配置地址",
                new Runnable() {
                    public void run() {
                        importUrlPage();
                    }
                });
        button(
                "重置观看历史（保留损坏备份）",
                new Runnable() {
                    public void run() {
                        confirmResetWatchHistory(
                                "重置观看历史？",
                                null,
                                new Runnable() {
                                    public void run() {
                                        status.setText("已重置观看历史，本地损坏备份已继续保留。");
                                    }
                                });
                    }
                });
        button(
                "设置与联系反馈（社媒 / 官网交流群）",
                new Runnable() {
                    public void run() {
                        settingsPage();
                    }
                });
        button(
                "返回片库",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
    }

    String appVersionLabel() {
        try {
            android.content.pm.PackageInfo info =
                    getPackageManager().getPackageInfo(getPackageName(), 0);
            if (info != null && info.versionName != null && info.versionName.trim().length() > 0) {
                return "v" + info.versionName.trim();
            }
        } catch (Throwable ignored) {
        }
        return "v0.5.10";
    }

    void markOfficialNoticeSeen() {
        getPreferences(0).edit().putBoolean(PREF_OFFICIAL_NOTICE_SEEN, true).commit();
    }

    void maybeShowFirstLaunchOfficialNotice() {
        if (dead || isFinishing()) return;
        boolean seen = getPreferences(0).getBoolean(PREF_OFFICIAL_NOTICE_SEEN, false);
        if (!shouldShowFirstLaunchOfficialNotice(seen)) return;
        showOfficialNoticeDialog(true);
    }

    void showOfficialNoticeDialog(final boolean persistSeen) {
        if (dead || isFinishing()) return;
        dismissActiveOfficialNoticeDialog();
        AlertDialog.Builder builder =
                new AlertDialog.Builder(this)
                        .setTitle(OFFICIAL_NOTICE_TITLE)
                        .setMessage(OFFICIAL_NOTICE_MESSAGE)
                        .setPositiveButton(
                                "我知道了",
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (persistSeen) markOfficialNoticeSeen();
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                    }
                                })
                        .setNeutralButton(
                                "查看官网与交流群",
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (persistSeen) markOfficialNoticeSeen();
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                        settingsPage();
                                    }
                                })
                        .setOnCancelListener(
                                new DialogInterface.OnCancelListener() {
                                    public void onCancel(DialogInterface dialog) {
                                        if (persistSeen) markOfficialNoticeSeen();
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                    }
                                });
        try {
            activeOfficialNoticeDialog = builder.show();
        } catch (Throwable ignored) {
            activeOfficialNoticeDialog = null;
        }
    }

    Bitmap renderQrBitmap(String content, int sizePx) {
        try {
            BitMatrix matrix =
                    new MultiFormatWriter()
                            .encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx);
            Bitmap bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.RGB_565);
            for (int y = 0; y < sizePx; y++) {
                for (int x = 0; x < sizePx; x++) {
                    bitmap.setPixel(x, y, matrix.get(x, y) ? 0xff000000 : 0xffffffff);
                }
            }
            return bitmap;
        } catch (Throwable ignored) {
            return null;
        }
    }

    void openOfficialLinkOrQr(final String title, final String url, final String hint) {
        if (dead || isFinishing()) return;
        dismissActiveOfficialNoticeDialog();
        ScrollView scroll = new ScrollView(this);
        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER_HORIZONTAL);
        content.setPadding(dp(18), dp(14), dp(18), dp(10));

        if (hint != null && hint.length() > 0) {
            TextView hintView = text(hint, 14);
            hintView.setTextColor(COLOR_TEXT);
            hintView.setGravity(Gravity.CENTER);
            content.addView(hintView, new LinearLayout.LayoutParams(-1, -2));
        }

        Bitmap qrBitmap = renderQrBitmap(url, 320);
        if (qrBitmap != null) {
            LinearLayout qrBox = new LinearLayout(this);
            qrBox.setBackgroundColor(0xffffffff);
            qrBox.setPadding(dp(8), dp(8), dp(8), dp(8));
            ImageView qrView = new ImageView(this);
            qrView.setImageBitmap(qrBitmap);
            qrBox.addView(qrView, new LinearLayout.LayoutParams(dp(190), dp(190)));
            LinearLayout.LayoutParams qrLp = new LinearLayout.LayoutParams(-2, -2);
            qrLp.setMargins(0, dp(10), 0, dp(10));
            content.addView(qrBox, qrLp);
        }

        TextView urlView = text(url, 14);
        urlView.setTextColor(0xff7ec8ff);
        urlView.setGravity(Gravity.CENTER);
        content.addView(urlView, new LinearLayout.LayoutParams(-1, -2));
        scroll.addView(content);

        AlertDialog.Builder builder =
                new AlertDialog.Builder(this)
                        .setTitle(title)
                        .setView(scroll)
                        .setPositiveButton(
                                "浏览器打开",
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                        try {
                                            Intent intent =
                                                    new Intent(Intent.ACTION_VIEW, Uri.parse(url));
                                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                            startActivity(intent);
                                        } catch (Throwable ex) {
                                            if (status != null) {
                                                status.setText(
                                                        "当前设备未安装可用浏览器，请手机扫码或手动访问：" + url);
                                            }
                                        }
                                    }
                                })
                        .setNegativeButton(
                                "关闭",
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                    }
                                })
                        .setOnCancelListener(
                                new DialogInterface.OnCancelListener() {
                                    public void onCancel(DialogInterface dialog) {
                                        if (activeOfficialNoticeDialog == dialog) {
                                            activeOfficialNoticeDialog = null;
                                        }
                                    }
                                });
        try {
            activeOfficialNoticeDialog = builder.show();
        } catch (Throwable ignored) {
            activeOfficialNoticeDialog = null;
        }
    }

    @SuppressWarnings("deprecation")
    void settingsPage() {
        base("设置与联系反馈");
        currentPageKind = "settings";
        status.setText("Marco Movie Lite " + appVersionLabel() + " · 联系反馈作者、官方渠道与播放设置");

        addSectionHeader("联系反馈作者与官方渠道");
        LinearLayout infoCard = new LinearLayout(this);
        infoCard.setOrientation(LinearLayout.VERTICAL);
        infoCard.setPadding(dp(16), dp(12), dp(16), dp(12));
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(COLOR_CARD);
        cardBg.setCornerRadius(dp(12));
        cardBg.setStroke(dp(1), COLOR_BORDER);
        infoCard.setBackgroundDrawable(cardBg);

        TextView socialTitle = text("联系反馈作者（各社媒账号名）", 14);
        socialTitle.setTextColor(COLOR_MUTED);
        socialTitle.setPadding(0, dp(2), 0, dp(2));
        infoCard.addView(socialTitle);

        TextView socialValue = text(AUTHOR_SOCIAL_DISPLAY, 16);
        socialValue.setTypeface(null, Typeface.BOLD);
        socialValue.setPadding(0, dp(2), 0, dp(8));
        infoCard.addView(socialValue);

        TextView siteLine = text("Marco官网：" + OFFICIAL_SITE_DISPLAY, 15);
        siteLine.setPadding(0, dp(2), 0, dp(4));
        infoCard.addView(siteLine);

        TextView groupLine = text("官网交流群链接：" + OFFICIAL_GROUP_URL, 14);
        groupLine.setTextColor(0xff7ec8ff);
        groupLine.setPadding(0, dp(2), 0, dp(8));
        infoCard.addView(groupLine);

        TextView warnLine = text(OFFICIAL_WARNING_TEXT, 14);
        warnLine.setTextColor(0xffffd166);
        warnLine.setPadding(0, dp(2), 0, dp(2));
        infoCard.addView(warnLine);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(-1, -2);
        cardLp.setMargins(dp(4), dp(4), dp(4), dp(8));
        page.addView(infoCard, cardLp);

        List<View> contactBtns = new ArrayList<View>();
        contactBtns.add(
                makeActionButton(
                        "官网交流群链接",
                        true,
                        new Runnable() {
                            public void run() {
                                openOfficialLinkOrQr(
                                        "官网交流群链接",
                                        OFFICIAL_GROUP_URL,
                                        "手机扫码即可打开官网交流群页面，或点击“浏览器打开”。");
                            }
                        }));
        contactBtns.add(
                makeActionButton(
                        "打开 Marco 官网",
                        false,
                        new Runnable() {
                            public void run() {
                                openOfficialLinkOrQr(
                                        "Marco 官网",
                                        OFFICIAL_SITE_URL,
                                        "手机扫码访问 Marco 官网获取正版更新，或点击“浏览器打开”。");
                            }
                        }));
        contactBtns.add(
                makeActionButton(
                        "查看首次启动官方声明",
                        false,
                        new Runnable() {
                            public void run() {
                                showOfficialNoticeDialog(false);
                            }
                        }));
        addGridViews(page, contactBtns, isTvOrLandscape() ? 3 : 2, 46);

        addSectionHeader("播放与系统设置");
        List<View> settingBtns = new ArrayList<View>();
        settingBtns.add(
                makeActionButton(
                        hudStyle == 0 ? "播控 HUD：艺术堆叠影院风" : "播控 HUD：经典顶栏徽章风",
                        true,
                        new Runnable() {
                            public void run() {
                                hudStyle = (hudStyle + 1) % 2;
                                getPreferences(0).edit().putInt("hud_style", hudStyle).commit();
                                settingsPage();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        subtitleEnabled ? "外挂字幕：默认开启" : "外挂字幕：默认关闭",
                        false,
                        new Runnable() {
                            public void run() {
                                subtitleEnabled = !subtitleEnabled;
                                getPreferences(0)
                                        .edit()
                                        .putBoolean("subtitle_enabled", subtitleEnabled)
                                        .commit();
                                settingsPage();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        danmakuEnabled ? "弹幕叠加：默认开启" : "弹幕叠加：默认关闭",
                        false,
                        new Runnable() {
                            public void run() {
                                danmakuEnabled = !danmakuEnabled;
                                getPreferences(0)
                                        .edit()
                                        .putBoolean("danmaku_enabled", danmakuEnabled)
                                        .commit();
                                settingsPage();
                            }
                        }));
        int proxyMode = getPreferences(0).getInt("proxy_mode", LiteMediaProxy.MODE_AUTO);
        settingBtns.add(
                makeActionButton(
                        "HTTPS代理：" + proxyModeLabel(proxyMode),
                        false,
                        new Runnable() {
                            public void run() {
                                int next =
                                        (getPreferences(0)
                                                        .getInt(
                                                                "proxy_mode",
                                                                LiteMediaProxy.MODE_AUTO)
                                                + 1)
                                                % 3;
                                getPreferences(0).edit().putInt("proxy_mode", next).commit();
                                settingsPage();
                            }
                        }));
        if (PlayerFactory.hasCandidate()) {
            settingBtns.add(
                    makeActionButton(
                            getPreferences(0).getBoolean("experimental_decoder", false)
                                    ? "解码：IJK 实验版"
                                    : "解码：系统",
                            false,
                            new Runnable() {
                                public void run() {
                                    getPreferences(0)
                                            .edit()
                                            .putBoolean(
                                                    "experimental_decoder",
                                                    !getPreferences(0)
                                                            .getBoolean(
                                                                    "experimental_decoder", false))
                                            .commit();
                                    settingsPage();
                                }
                            }));
        }
        settingBtns.add(
                makeActionButton(
                        "多订阅管理 (" + LiteStore.getSubscriptions(this).size() + ")",
                        false,
                        new Runnable() {
                            public void run() {
                                subscriptionsPage();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        "个人网盘 (AList/WebDAV)",
                        false,
                        new Runnable() {
                            public void run() {
                                drivesPage();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        "手机扫码控制台",
                        false,
                        new Runnable() {
                            public void run() {
                                configure();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        "多端网络同步",
                        false,
                        new Runnable() {
                            public void run() {
                                syncPage();
                            }
                        }));
        settingBtns.add(
                makeActionButton(
                        "无线投屏",
                        false,
                        new Runnable() {
                            public void run() {
                                castPage();
                            }
                        }));
        if (!sites.isEmpty()) {
            settingBtns.add(
                    makeActionButton(
                            "管理线路 / 一键核验",
                            false,
                            new Runnable() {
                                public void run() {
                                    manageSites();
                                }
                            }));
        }
        addGridViews(page, settingBtns, isTvOrLandscape() ? 3 : 2, 46);

        // Built-in Cache Manager section
        addSectionHeader("缓存管理（图片 / 插件 JAR / 临时文件）");
        LiteCacheManager.CacheStats cacheStats = LiteCacheManager.inspect(this);
        final boolean autoClean = LiteCacheManager.isAutoCleanEnabled(this);
        final int maxMb = LiteCacheManager.getMaxCacheMb(this);
        TextView cacheInfo =
                text(
                        "当前已用缓存："
                                + LiteCacheManager.formatBytes(cacheStats.totalBytes)
                                + "（插件 JAR/SO："
                                + LiteCacheManager.formatBytes(cacheStats.spiderBytes)
                                + " · 海报及其他："
                                + LiteCacheManager.formatBytes(cacheStats.otherCacheBytes)
                                + " · 共 "
                                + cacheStats.fileCount
                                + " 个文件）",
                        13);
        cacheInfo.setTextColor(COLOR_MUTED);
        page.addView(cacheInfo);
        List<View> cacheBtns = new ArrayList<View>();
        cacheBtns.add(
                makeActionButton(
                        autoClean ? "自动清理缓存：开启" : "自动清理缓存：关闭",
                        false,
                        new Runnable() {
                            public void run() {
                                LiteCacheManager.setAutoCleanEnabled(LiteActivity.this, !autoClean);
                                settingsPage();
                            }
                        }));
        cacheBtns.add(
                makeActionButton(
                        "缓存上限：" + LiteCacheManager.formatLimitLabel(maxMb),
                        false,
                        new Runnable() {
                            public void run() {
                                int[] opts = LiteCacheManager.LIMIT_OPTIONS_MB;
                                int nextVal = opts[0];
                                for (int i = 0; i < opts.length; i++) {
                                    if (opts[i] == maxMb) {
                                        nextVal = opts[(i + 1) % opts.length];
                                        break;
                                    }
                                }
                                LiteCacheManager.setMaxCacheMb(LiteActivity.this, nextVal);
                                if (nextVal > 0 && LiteCacheManager.isAutoCleanEnabled(LiteActivity.this)) {
                                    LiteCacheManager.enforceAutoLimit(LiteActivity.this);
                                }
                                settingsPage();
                            }
                        }));
        cacheBtns.add(
                makeActionButton(
                        "立即手动清理缓存",
                        true,
                        new Runnable() {
                            public void run() {
                                long freed = LiteCacheManager.clearAll(LiteActivity.this);
                                settingsPage();
                                if (status != null) {
                                    status.setText(
                                            "已释放本地缓存 " + LiteCacheManager.formatBytes(freed));
                                }
                            }
                        }));
        cacheBtns.add(
                makeActionButton(
                        "重置观看历史",
                        false,
                        new Runnable() {
                            public void run() {
                                confirmResetWatchHistory(
                                        "重置观看历史？",
                                        null,
                                        new Runnable() {
                                            public void run() {
                                                status.setText("已重置观看历史，本地损坏备份已继续保留。");
                                            }
                                        });
                            }
                        }));
        cacheBtns.add(
                makeActionButton(
                        "返回片库",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        addGridViews(page, cacheBtns, isTvOrLandscape() ? 3 : 2, 46);
    }

    boolean isWebdavConfigured() {
        return getPreferences(0).getString("webdav_url", "").trim().length() > 0;
    }

    String syncStatusSummary() {
        String last = getPreferences(0).getString("sync_last_status", "").trim();
        if (last.length() > 0) return last;
        return isWebdavConfigured()
                ? "已配置 WebDAV · 待同步"
                : "支持 WebDAV 云同步与同局域网跨设备直连同步";
    }

    LiteSync.LocalSubscription readLocalSubscriptionForSync() {
        String addr = getPreferences(0).getString("address", "").trim();
        String raw = getPreferences(0).getString("config", "");
        if (addr.length() == 0 && raw.trim().length() == 0) return null;
        String sel = getPreferences(0).getString("selected_site", "");
        long ts = getPreferences(0).getLong("sub_updated_at", 1L);
        String name = "TV Lite 订阅";
        try {
            List<LiteCatalog.Site> parsed = LiteCatalog.parse(raw, addr);
            if (!parsed.isEmpty()) {
                name =
                        parsed.get(0).name
                                + (parsed.size() > 1 ? " · " + parsed.size() + " 个片源" : "");
            } else {
                List<LiteCatalog.LiveSource> parsedLives = LiteCatalog.parseLives(raw, addr);
                if (!parsedLives.isEmpty()) {
                    name = "TV Lite 直播 · " + parsedLives.size() + " 个入口";
                }
            }
        } catch (Throwable parseFailure) {
            if (parseFailure instanceof Error) throw (Error) parseFailure;
            android.util.Log.w(
                    "LiteActivity", "Failed to parse local subscription title for sync", parseFailure);
        }
        return LiteSync.LocalSubscription.create(name, addr, raw, sel, ts);
    }

    void clearSubTombstone(String origin, String raw) {
        try {
            String key = LiteSync.subscriptionIdentity(origin, LiteSync.sanitizePublicRawConfig(raw));
            LiteSync.Tombstones t = LiteSync.Tombstones.read(LiteStore.getTombstonesRaw(this));
            t.stamps.remove("sub:" + key);
            LiteStore.setTombstonesRaw(this, t.json());
        } catch (Exception e) {
            android.util.Log.w("LiteActivity", "Failed to clear subscription tombstone", e);
        }
    }

    void recordHistoryClearTombstones(List<LiteStore.HistoryEntry> list) {
        if (list == null || list.isEmpty()) return;
        long now = System.currentTimeMillis();
        LiteSync.Tombstones t = LiteSync.Tombstones.read(LiteStore.getTombstonesRaw(this));
        for (int i = 0; i < list.size(); i++) {
            LiteStore.HistoryEntry e = list.get(i);
            t.putMax("hist:" + LiteSync.itemKey(e.siteKey, e.siteApi, e.vodId), now);
        }
        LiteStore.setTombstonesRaw(this, t.json());
    }

    void recordFavoritesClearTombstones(List<LiteStore.FavoriteEntry> list) {
        if (list == null || list.isEmpty()) return;
        long now = System.currentTimeMillis();
        LiteSync.Tombstones t = LiteSync.Tombstones.read(LiteStore.getTombstonesRaw(this));
        for (int i = 0; i < list.size(); i++) {
            LiteStore.FavoriteEntry f = list.get(i);
            String k = LiteSync.itemKey(f.siteKey, f.siteApi, f.vodId);
            t.putMax("fav:" + k, now);
            t.stamps.remove("add:" + k);
        }
        LiteStore.setTombstonesRaw(this, t.json());
    }

    void recordFavoriteToggleTombstone(
            String siteKey,
            String siteApi,
            String vodId,
            boolean nowFavorited,
            boolean alsoTombstoneLegacyEmptyApi) {
        long now = System.currentTimeMillis();
        String k = LiteSync.itemKey(siteKey, siteApi, vodId);
        LiteSync.Tombstones t = LiteSync.Tombstones.read(LiteStore.getTombstonesRaw(this));
        if (nowFavorited) {
            t.stamps.put("add:" + k, Long.valueOf(now));
            t.stamps.remove("fav:" + k);
            if (alsoTombstoneLegacyEmptyApi
                    && siteApi != null
                    && siteApi.trim().length() > 0
                    && isUniqueSiteKey(siteKey)) {
                t.stamps.remove("fav:" + LiteSync.itemKey(siteKey, "", vodId));
            }
        } else {
            t.stamps.put("fav:" + k, Long.valueOf(now));
            t.stamps.remove("add:" + k);
            // Never emit an unscoped bare tombstone for an API-identified item: LiteSync.merge
            // already suppresses old no-API cloud copies via canonicalization when siteKey is
            // unique, while keeping unattributed legacy items safe whenever another API exists.
        }
        LiteStore.setTombstonesRaw(this, t.json());
    }

    LiteSync.MergeResult mergeAndApplyOnAnyThread(String remotePayloadJson) throws Exception {
        final long now = System.currentTimeMillis();
        final String[] snap = new String[3];
        final boolean[] syncSubsHolder = new boolean[1];
        final LiteSync.LocalSubscription[] localSubHolder = new LiteSync.LocalSubscription[1];
        final List<LiteCatalog.Site> configuredSitesSnap;
        synchronized (importLock) {
            snap[0] = LiteStore.getHistoryRaw(this);
            snap[1] = LiteStore.getFavoritesRaw(this);
            snap[2] = LiteStore.getTombstonesRaw(this);
            syncSubsHolder[0] = getPreferences(0).getBoolean("webdav_sync_subs", true);
            localSubHolder[0] = syncSubsHolder[0] ? readLocalSubscriptionForSync() : null;
            configuredSitesSnap =
                    LiteCatalog.applySiteEditsToList(loadRawConfiguredSites(), readSiteEditsJson());
        }
        final boolean syncSubs = syncSubsHolder[0];
        LiteSync.MergeResult res =
                LiteSync.merge(
                        snap[0],
                        snap[1],
                        snap[2],
                        localSubHolder[0],
                        syncSubs,
                        remotePayloadJson,
                        now,
                        configuredSitesSnap);

        String fetchedRaw = null;
        String fetchedOrigin = "";
        if (syncSubs && res.activeSubscription != null) {
            fetchedOrigin = res.activeSubscription.url;
            fetchedRaw = res.activeSubscription.rawContent;
            if ((fetchedRaw == null || fetchedRaw.trim().length() == 0)
                    && fetchedOrigin.length() > 0) {
                try {
                    fetchedRaw =
                            LiteCatalog.importConfig(
                                    LiteCatalog.fetchConfig(fetchedOrigin), fetchedOrigin);
                } catch (Exception fetchFailure) {
                    android.util.Log.w(
                            "LiteActivity",
                            "Failed to fetch synced subscription config from " + fetchedOrigin,
                            fetchFailure);
                    fetchedRaw = null;
                }
            }
        }

        synchronized (importLock) {
            if (!LiteStore.isHistoryCorrupted(this)) {
                LiteStore.setHistoryRaw(this, res.historyJson);
            }
            LiteStore.setFavoritesRaw(this, res.favoritesJson);
            LiteStore.setTombstonesRaw(this, res.tombstonesJson);
            if (syncSubs) {
                String currentCfg = getPreferences(0).getString("config", "");
                if (res.clearLocalSubscription && res.activeSubscription == null) {
                    getPreferences(0)
                            .edit()
                            .remove("address")
                            .remove("config")
                            .remove("selected_site")
                            .remove("selected_site_api")
                            .commit();
                    selected = null;
                    loadedConfigSignature = "";
                } else if (res.activeSubscription != null
                        && fetchedRaw != null
                        && fetchedRaw.trim().length() > 0) {
                    boolean shouldApply =
                            currentCfg.trim().length() == 0
                                    || !fetchedRaw.equals(currentCfg);
                    if (shouldApply) {
                        try {
                            List<LiteCatalog.Site> parsed =
                                    LiteCatalog.parse(fetchedRaw, fetchedOrigin);
                            List<LiteCatalog.LiveSource> parsedLives =
                                    LiteCatalog.parseLives(fetchedRaw, fetchedOrigin);
                            if (!parsed.isEmpty() || !parsedLives.isEmpty()) {
                                android.content.SharedPreferences.Editor ed =
                                        getPreferences(0)
                                                .edit()
                                                .putString("address", fetchedOrigin)
                                                .putString("config", fetchedRaw)
                                                .putLong(
                                                        "sub_updated_at",
                                                        res.activeSubscription.updatedAt)
                                                .remove("selected_site_api");
                                if (res.activeSubscription.selectedSiteKey.length() > 0) {
                                    ed.putString(
                                            "selected_site",
                                            res.activeSubscription.selectedSiteKey);
                                }
                                ed.commit();
                                selected = null;
                                loadedConfigSignature = "";
                            }
                        } catch (Throwable applyFailure) {
                            if (applyFailure instanceof Error) throw (Error) applyFailure;
                            android.util.Log.w(
                                    "LiteActivity",
                                    "Failed to parse or apply synced subscription config",
                                    applyFailure);
                        }
                    }
                }
            }
        }
        return res;
    }

    ConfigServer.SyncHandler createLanSyncHandler() {
        return new ConfigServer.SyncHandler() {
            public String sync(String remotePayloadJson) throws Exception {
                long now = System.currentTimeMillis();
                if (remotePayloadJson == null) {
                    boolean syncSubs = getPreferences(0).getBoolean("webdav_sync_subs", true);
                    return LiteSync.exportPayload(
                            LiteStore.getHistoryRaw(LiteActivity.this),
                            LiteStore.getFavoritesRaw(LiteActivity.this),
                            LiteStore.getTombstonesRaw(LiteActivity.this),
                            syncSubs ? readLocalSubscriptionForSync() : null,
                            syncSubs,
                            now);
                }
                final LiteSync.MergeResult merged = mergeAndApplyOnAnyThread(remotePayloadJson);
                final boolean syncSubs = getPreferences(0).getBoolean("webdav_sync_subs", true);
                final String summary =
                        "局域网已合并 · 历史 "
                                + merged.historyCount
                                + " / 收藏 "
                                + merged.favoriteCount
                                + (syncSubs ? (" / 订阅 " + merged.subscriptionCount) : "");
                getPreferences(0)
                        .edit()
                        .putLong("sync_last_time", now)
                        .putString("sync_last_status", summary)
                        .commit();
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (!dead && status != null) {
                                    status.setText(summary + "。点击“返回片库”查看最新内容。");
                                }
                            }
                        });
                return merged.payloadJson;
            }
        };
    }

    private static boolean isValidLiteHttpUrl(String rawUrl) {
        if (rawUrl == null) return false;
        String trimmed = rawUrl.trim();
        if (trimmed.length() == 0) return false;
        try {
            java.net.URI uri = java.net.URI.create(trimmed);
            String scheme = uri.getScheme();
            return ("http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme))
                    && uri.getHost() != null
                    && uri.getHost().trim().length() > 0;
        } catch (Exception ignored) {
            return false;
        }
    }

    ConfigServer.BindHandler createLanBindHandler() {
        return new ConfigServer.BindHandler() {
            public String handleBind(String method, byte[] bindKey, String requestBody)
                    throws Exception {
                if ("GET".equalsIgnoreCase(method)) {
                    String url = getPreferences(0).getString("webdav_url", "").trim();
                    org.json.JSONObject out = new org.json.JSONObject();
                    out.put("v", 1);
                    out.put("type", "webdav_bind");
                    if (isValidLiteHttpUrl(url)) {
                        String user = getPreferences(0).getString("webdav_user", "").trim();
                        String pass = SecureStorage.getWebdavPass(LiteActivity.this);
                        if (pass == null) pass = "";
                        out.put("mode", "config");
                        out.put("url", url);
                        out.put("username", user);
                        out.put("password", pass);
                        out.put("auto", getPreferences(0).getBoolean("webdav_auto", true));
                        out.put(
                                "syncSubs",
                                getPreferences(0).getBoolean("webdav_sync_subs", true));
                        out.put("syncHistory", true);
                    } else {
                        out.put("mode", "unconfigured");
                    }
                    return com.pilipala.source.WebdavBindCrypto.sealJson(bindKey, out);
                }
                if ("POST".equalsIgnoreCase(method)) {
                    org.json.JSONObject req =
                            com.pilipala.source.WebdavBindCrypto.openJson(bindKey, requestBody);
                    if (!"webdav_bind".equals(req.optString("type", ""))) {
                        throw new java.io.IOException("Unsupported bind payload");
                    }
                    final String url = req.optString("url", "").trim();
                    if (!isValidLiteHttpUrl(url)) {
                        throw new java.io.IOException("Invalid WebDAV URL");
                    }
                    final String user = req.optString("username", "").trim();
                    final String pass = req.optString("password", "");
                    final boolean auto = req.optBoolean("auto", true);
                    final boolean syncSubs = req.optBoolean("syncSubs", true);
                    getPreferences(0)
                            .edit()
                            .putString("webdav_url", url)
                            .putString("webdav_user", user)
                            .putBoolean("webdav_auto", auto)
                            .putBoolean("webdav_sync_subs", syncSubs)
                            .commit();
                    SecureStorage.setWebdavPass(LiteActivity.this, pass == null ? "" : pass);
                    ui.post(
                            new Runnable() {
                                public void run() {
                                    if (dead) return;
                                    if (status != null) {
                                        status.setText("已通过局域网扫码自动绑定 WebDAV：" + url);
                                    }
                                    if (auto) {
                                        runBackgroundWebdavSync(true);
                                    }
                                }
                            });
                    org.json.JSONObject ack = new org.json.JSONObject();
                    ack.put("v", 1);
                    ack.put("type", "webdav_bind_ack");
                    ack.put("ok", true);
                    ack.put("url", url);
                    return com.pilipala.source.WebdavBindCrypto.sealJson(bindKey, ack);
                }
                throw new java.io.IOException("Unsupported bind method");
            }
        };
    }

    private static String exchangeLiteLanBindHttp(String url, String method, String jsonBody)
            throws Exception {
        java.net.HttpURLConnection conn =
                (java.net.HttpURLConnection) new java.net.URL(url).openConnection();
        conn.setInstanceFollowRedirects(false);
        conn.setConnectTimeout(8000);
        conn.setReadTimeout(8000);
        conn.setUseCaches(false);
        conn.setRequestMethod(method);
        conn.setRequestProperty("User-Agent", "MarcoMovie-Sync/2.0");
        conn.setRequestProperty("Accept", "application/json");
        try {
            if ("POST".equals(method)) {
                byte[] bytes = (jsonBody == null ? "" : jsonBody).getBytes("UTF-8");
                conn.setDoOutput(true);
                conn.setFixedLengthStreamingMode(bytes.length);
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                java.io.OutputStream os = conn.getOutputStream();
                try {
                    os.write(bytes);
                } finally {
                    os.close();
                }
            }
            int code = conn.getResponseCode();
            if (code == 410) {
                throw new java.io.IOException("对方设备二维码已过期，请刷新后再试");
            }
            if (code < 200 || code >= 300) {
                throw new java.io.IOException("绑定请求失败 (HTTP " + code + ")");
            }
            java.io.InputStream is = conn.getInputStream();
            java.io.ByteArrayOutputStream bos = new java.io.ByteArrayOutputStream();
            try {
                byte[] buf = new byte[4096];
                int n;
                while ((n = is.read(buf)) != -1) {
                    if (bos.size() + n > 65536) {
                        throw new java.io.IOException("绑定响应超出大小限制");
                    }
                    bos.write(buf, 0, n);
                }
                return new String(bos.toByteArray(), "UTF-8");
            } finally {
                is.close();
            }
        } finally {
            conn.disconnect();
        }
    }

    void scheduleAutoPush(boolean immediate) {
        if (dead || !isWebdavConfigured() || !getPreferences(0).getBoolean("webdav_auto", true)) {
            return;
        }
        long now = SystemClock.uptimeMillis();
        long delay;
        if (immediate) {
            delay = 2500L;
        } else {
            long minInterval = 300000L; // 5 minutes
            long elapsed = now - lastAutoPushMs;
            if (elapsed < minInterval) {
                delay = minInterval - elapsed;
            } else {
                delay = 3000L;
            }
        }
        ui.removeCallbacks(autoPushTask);
        ui.postDelayed(autoPushTask, delay);
    }

    void runBackgroundWebdavSync(final boolean silent) {
        if (dead || syncInFlight || !isWebdavConfigured()) return;
        final String url = getPreferences(0).getString("webdav_url", "").trim();
        final String user = getPreferences(0).getString("webdav_user", "").trim();
        final String pass = SecureStorage.getWebdavPass(this);
        if (url.length() == 0) return;
        syncInFlight = true;
        lastAutoPushMs = SystemClock.uptimeMillis();
        if (!silent && status != null) {
            status.setText("正在与 WebDAV 服务器同步…");
        }
        io.execute(
                new Runnable() {
                    public void run() {
                        try {
                            final LiteSync.MergeResult res =
                                    LiteSync.syncWebdav(
                                            url,
                                            user,
                                            pass,
                                            new LiteSync.MergeCallback() {
                                                public LiteSync.MergeResult merge(String remote)
                                                        throws Exception {
                                                    return mergeAndApplyOnAnyThread(remote);
                                                }
                                            });
                            final boolean syncSubs =
                                    getPreferences(0).getBoolean("webdav_sync_subs", true);
                            final String msg =
                                    "WebDAV 同步成功 · 历史 "
                                            + res.historyCount
                                            + " / 收藏 "
                                            + res.favoriteCount
                                            + (syncSubs ? (" / 订阅 " + res.subscriptionCount) : "");
                            getPreferences(0)
                                    .edit()
                                    .putLong("sync_last_time", System.currentTimeMillis())
                                    .putString("sync_last_status", msg)
                                    .commit();
                            ui.post(
                                    new Runnable() {
                                        public void run() {
                                            if (dead) return;
                                            if (!silent) {
                                                syncPage();
                                                if (status != null) status.setText(msg);
                                            } else if (res.changed && homeVisible && !inPlayback) {
                                                home();
                                                if (status != null) status.setText(msg);
                                            }
                                        }
                                    });
                        } catch (final Exception err) {
                            final String failMsg =
                                    "同步未完成："
                                            + (err.getMessage() == null
                                                    ? err.getClass().getSimpleName()
                                                    : err.getMessage());
                            getPreferences(0)
                                    .edit()
                                    .putString("sync_last_status", failMsg)
                                    .commit();
                            if (!silent) {
                                ui.post(
                                        new Runnable() {
                                            public void run() {
                                                if (!dead && status != null) {
                                                    status.setText(failMsg);
                                                }
                                            }
                                        });
                            }
                        } finally {
                            syncInFlight = false;
                        }
                    }
                });
    }

    void syncPage() {
        base("多端网络同步");
        status.setText(syncStatusSummary() + "（仅同步常规观看进度、收藏与公开订阅，不含网盘或 Emby 私密凭据）");

        boolean autoOn = getPreferences(0).getBoolean("webdav_auto", true);
        boolean subsOn = getPreferences(0).getBoolean("webdav_sync_subs", true);

        List<View> btns = new ArrayList<View>();
        btns.add(
                makeActionButton(
                        isWebdavConfigured() ? "立即执行 WebDAV 同步" : "填写 WebDAV 云同步账号",
                        true,
                        new Runnable() {
                            public void run() {
                                if (isWebdavConfigured()) runBackgroundWebdavSync(false);
                                else webdavConfigPage();
                            }
                        }));
        btns.add(
                makeActionButton(
                        "配置 WebDAV 服务器",
                        false,
                        new Runnable() {
                            public void run() {
                                webdavConfigPage();
                            }
                        }));
        btns.add(
                makeActionButton(
                        "本机二维码接收局域网同步",
                        false,
                        new Runnable() {
                            public void run() {
                                configure();
                            }
                        }));
        btns.add(
                makeActionButton(
                        "输入对方局域网地址同步",
                        false,
                        new Runnable() {
                            public void run() {
                                lanPeerSyncPage();
                            }
                        }));
        btns.add(
                makeActionButton(
                        autoOn ? "自动云同步：已开启" : "自动云同步：已关闭",
                        autoOn,
                        new Runnable() {
                            public void run() {
                                boolean next =
                                        !getPreferences(0).getBoolean("webdav_auto", true);
                                getPreferences(0).edit().putBoolean("webdav_auto", next).commit();
                                syncPage();
                            }
                        }));
        btns.add(
                makeActionButton(
                        subsOn ? "同时同步公开订阅源：已开启" : "同时同步公开订阅源：仅进度与收藏",
                        subsOn,
                        new Runnable() {
                            public void run() {
                                boolean next =
                                        !getPreferences(0).getBoolean("webdav_sync_subs", true);
                                getPreferences(0)
                                        .edit()
                                        .putBoolean("webdav_sync_subs", next)
                                        .commit();
                                syncPage();
                            }
                        }));
        addGridViews(page, btns, isTvOrLandscape() ? 2 : 1, 48);

        button(
                "返回首页片库",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
    }

    void webdavConfigPage() {
        base("配置 WebDAV 云同步");
        status.setText("支持坚果云、Alist、群晖 NAS、Nextcloud 等标准 WebDAV 目录或 JSON 地址：");

        page.addView(text("WebDAV 目录或文件地址：", 14));
        final EditText urlInput = new EditText(this);
        urlInput.setSingleLine();
        urlInput.setTextColor(0xffffffff);
        urlInput.setHint("https://dav.example/dav/MarcoMovie/");
        urlInput.setText(getPreferences(0).getString("webdav_url", ""));
        page.addView(urlInput);

        page.addView(text("WebDAV 账号（可选）：", 14));
        final EditText userInput = new EditText(this);
        userInput.setSingleLine();
        userInput.setTextColor(0xffffffff);
        userInput.setHint("用户名或邮箱");
        userInput.setText(getPreferences(0).getString("webdav_user", ""));
        page.addView(userInput);

        page.addView(text("WebDAV 应用密码（可选）：", 14));
        final EditText passInput = new EditText(this);
        passInput.setSingleLine();
        passInput.setInputType(
                android.text.InputType.TYPE_CLASS_TEXT
                        | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        passInput.setTextColor(0xffffffff);
        passInput.setHint("应用专用密码");
        passInput.setText(SecureStorage.getWebdavPass(this));
        page.addView(passInput);

        button(
                "保存并立即同步",
                new Runnable() {
                    public void run() {
                        final String u = urlInput.getText().toString().trim();
                        final String user = userInput.getText().toString().trim();
                        final String pass = passInput.getText().toString();
                        if (u.length() > 0) {
                            try {
                                LiteSync.resolveWebdavFileUrl(u);
                            } catch (Exception e) {
                                status.setText(e.getMessage());
                                return;
                            }
                        }
                        final Runnable saveAction =
                                new Runnable() {
                                    public void run() {
                                        SecureStorage.setWebdavPass(LiteActivity.this, pass);
                                        getPreferences(0)
                                                .edit()
                                                .putString("webdav_url", u)
                                                .putString("webdav_user", user)
                                                .remove("webdav_pass")
                                                .commit();
                                        if (u.length() > 0) {
                                            runBackgroundWebdavSync(false);
                                        } else {
                                            syncPage();
                                        }
                                    }
                                };
                        if (u.toLowerCase(Locale.ROOT).startsWith("http://")
                                && pass.length() > 0) {
                            new AlertDialog.Builder(LiteActivity.this)
                                    .setTitle("明文传输风险提示")
                                    .setMessage(
                                            "您配置的 WebDAV 服务使用未加密的 HTTP 协议（http://），账号与应用密码将以明文在网络中传输，可能存在凭据泄露风险。建议使用 HTTPS 协议。\n\n是否确认继续保存？")
                                    .setPositiveButton(
                                            "继续保存",
                                            new DialogInterface.OnClickListener() {
                                                public void onClick(
                                                        DialogInterface dialog, int which) {
                                                    saveAction.run();
                                                }
                                            })
                                    .setNegativeButton("取消", null)
                                    .show();
                            return;
                        }
                        saveAction.run();
                    }
                });
        button(
                "返回同步页",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
    }

    void lanPeerSyncPage() {
        base("连接局域网设备双向同步");
        status.setText("在另一台手机、电脑或电视打开 Marco Movie「局域网同步接收码」，输入下方地址即可一次性双向合并记录与公开订阅：");

        final EditText peerInput = new EditText(this);
        peerInput.setSingleLine();
        peerInput.setTextColor(0xffffffff);
        peerInput.setHint("http://…:端口/configure/…");
        page.addView(peerInput);

        button(
                "立即双向合并同步",
                new Runnable() {
                    public void run() {
                        final String peer = peerInput.getText().toString().trim();
                        if (peer.length() == 0) {
                            status.setText("请输入对方设备显示的局域网同步地址");
                            return;
                        }
                        if (syncInFlight) return;
                        syncInFlight = true;
                        status.setText("正在连接局域网设备合并数据…");
                        io.execute(
                                new Runnable() {
                                    public void run() {
                                        try {
                                            com.pilipala.source.WebdavBindCrypto.ParsedBindTarget
                                                    bindTarget =
                                                            com.pilipala.source.WebdavBindCrypto
                                                                    .parseBindQrInput(peer);
                                            String syncEndpoint = peer;
                                            String bindPrefix = "局域网同步完成";
                                            if (bindTarget != null) {
                                                syncEndpoint = bindTarget.syncUrl;
                                                String localUrl =
                                                        getPreferences(0)
                                                                .getString("webdav_url", "")
                                                                .trim();
                                                if (isValidLiteHttpUrl(localUrl)) {
                                                    String localUser =
                                                            getPreferences(0)
                                                                    .getString("webdav_user", "")
                                                                    .trim();
                                                    String localPass =
                                                            SecureStorage.getWebdavPass(
                                                                    LiteActivity.this);
                                                    if (localPass == null) localPass = "";
                                                    org.json.JSONObject push =
                                                            new org.json.JSONObject();
                                                    push.put("v", 1);
                                                    push.put("type", "webdav_bind");
                                                    push.put("mode", "push");
                                                    push.put("url", localUrl);
                                                    push.put("username", localUser);
                                                    push.put("password", localPass);
                                                    push.put(
                                                            "auto",
                                                            getPreferences(0)
                                                                    .getBoolean(
                                                                            "webdav_auto", true));
                                                    push.put(
                                                            "syncSubs",
                                                            getPreferences(0)
                                                                    .getBoolean(
                                                                            "webdav_sync_subs",
                                                                            true));
                                                    push.put("syncHistory", true);
                                                    String reqEnv =
                                                            com.pilipala.source.WebdavBindCrypto
                                                                    .sealJson(bindTarget.key, push);
                                                    String ackEnv =
                                                            exchangeLiteLanBindHttp(
                                                                    bindTarget.bindUrl,
                                                                    "POST",
                                                                    reqEnv);
                                                    org.json.JSONObject ack =
                                                            com.pilipala.source.WebdavBindCrypto
                                                                    .openJson(
                                                                            bindTarget.key, ackEnv);
                                                    if (!ack.optBoolean("ok", false)) {
                                                        throw new java.io.IOException(
                                                                "对方拒绝了 WebDAV 绑定");
                                                    }
                                                    bindPrefix = "已推送 WebDAV 至对方设备并同步";
                                                } else {
                                                    String getEnv =
                                                            exchangeLiteLanBindHttp(
                                                                    bindTarget.bindUrl,
                                                                    "GET",
                                                                    null);
                                                    org.json.JSONObject remote =
                                                            com.pilipala.source.WebdavBindCrypto
                                                                    .openJson(
                                                                            bindTarget.key, getEnv);
                                                    String rUrl =
                                                            remote.optString("url", "").trim();
                                                    if ("config".equals(remote.optString("mode", ""))
                                                            && isValidLiteHttpUrl(rUrl)) {
                                                        getPreferences(0)
                                                                .edit()
                                                                .putString("webdav_url", rUrl)
                                                                .putString(
                                                                        "webdav_user",
                                                                        remote.optString(
                                                                                        "username",
                                                                                        "")
                                                                                .trim())
                                                                .putBoolean(
                                                                        "webdav_auto",
                                                                        remote.optBoolean(
                                                                                "auto", true))
                                                                .putBoolean(
                                                                        "webdav_sync_subs",
                                                                        remote.optBoolean(
                                                                                "syncSubs", true))
                                                                .commit();
                                                        SecureStorage.setWebdavPass(
                                                                LiteActivity.this,
                                                                remote.optString("password", ""));
                                                        bindPrefix = "已导入绑定 WebDAV 并同步";
                                                    }
                                                }
                                            }
                                            final LiteSync.MergeResult res =
                                                    LiteSync.syncLanPeer(
                                                            syncEndpoint,
                                                            new LiteSync.LanPeerCallback() {
                                                                public String exportLocalPayload() {
                                                                    boolean syncSubs =
                                                                            getPreferences(0)
                                                                                    .getBoolean(
                                                                                            "webdav_sync_subs",
                                                                                            true);
                                                                    return LiteSync.exportPayload(
                                                                            LiteStore.getHistoryRaw(
                                                                                    LiteActivity
                                                                                            .this),
                                                                            LiteStore
                                                                                    .getFavoritesRaw(
                                                                                            LiteActivity
                                                                                                    .this),
                                                                            LiteStore
                                                                                    .getTombstonesRaw(
                                                                                            LiteActivity
                                                                                                    .this),
                                                                            syncSubs
                                                                                    ? readLocalSubscriptionForSync()
                                                                                    : null,
                                                                            syncSubs,
                                                                            System
                                                                                    .currentTimeMillis());
                                                                }

                                                                public LiteSync.MergeResult
                                                                        applyMergedPayload(
                                                                                String
                                                                                        remoteMergedPayloadJson)
                                                                                throws Exception {
                                                                    return mergeAndApplyOnAnyThread(
                                                                            remoteMergedPayloadJson);
                                                                }
                                                            });
                                            final boolean syncSubs =
                                                    getPreferences(0)
                                                            .getBoolean("webdav_sync_subs", true);
                                            final String msg =
                                                    bindPrefix
                                                            + " · 历史 "
                                                            + res.historyCount
                                                            + " / 收藏 "
                                                            + res.favoriteCount
                                                            + (syncSubs
                                                                    ? (" / 订阅 "
                                                                            + res.subscriptionCount)
                                                                    : "");
                                            getPreferences(0)
                                                    .edit()
                                                    .putLong(
                                                            "sync_last_time",
                                                            System.currentTimeMillis())
                                                    .putString("sync_last_status", msg)
                                                    .commit();
                                            ui.post(
                                                    new Runnable() {
                                                        public void run() {
                                                            if (!dead) {
                                                                syncPage();
                                                                if (status != null)
                                                                    status.setText(msg);
                                                            }
                                                        }
                                                    });
                                        } catch (final Exception err) {
                                            ui.post(
                                                    new Runnable() {
                                                        public void run() {
                                                            if (!dead && status != null) {
                                                                status.setText(
                                                                        "局域网同步失败："
                                                                                + err.getMessage());
                                                            }
                                                        }
                                                    });
                                        } finally {
                                            syncInFlight = false;
                                        }
                                    }
                                });
                    }
                });
        button(
                "返回同步页",
                new Runnable() {
                    public void run() {
                        syncPage();
                    }
                });
    }

    void catalog(final String keyword, final int number) {
        catalog(keyword, "", number);
    }

    void catalog(final String keyword, final String categoryId, final int number) {
        LiteCatalog.Site beforeRebind = selected;
        boolean rebounded = loadConfiguredSites();
        if (selected == null || !selected.supported) {
            home();
            if (status != null) {
                status.setText(
                        sites.isEmpty()
                                ? "当前没有可用的标准点播片源，请先导入配置或前往「直播」。"
                                : "当前订阅中仅剩需插件/脚本环境或不受支持的片源，轻量版无法直接浏览。");
            }
            return;
        }
        final String selectedSiteId = selected.siteId();
        boolean categoriesBelongToSelected = selectedSiteId.equals(categoriesSiteId);
        if (!categoriesBelongToSelected) {
            categories.clear();
            categoriesSiteId = selectedSiteId;
        }
        boolean siteSwitched =
                (rebounded && !LiteCatalog.sameSiteBinding(beforeRebind, selected))
                        || !categoriesBelongToSelected;
        final String effectiveCategoryId =
                siteSwitched ? "" : (categoryId == null ? "" : categoryId);
        final int effectivePage = siteSwitched ? 1 : Math.max(1, number);
        final String effectiveKeyword = keyword == null ? "" : keyword;
        lastQuery = effectiveKeyword;
        lastCategory = effectiveCategoryId;
        lastPage = effectivePage;
        base(selected.name);
        currentPageKind = "catalog";
        final int id = epoch;
        final LiteCatalog.Site site = selected;

        addCatalogHeaderControls(effectiveKeyword, effectiveCategoryId);
        final boolean needCategoriesFetch =
                categories.isEmpty()
                        && effectiveKeyword.length() == 0
                        && effectiveCategoryId.length() == 0
                        && effectivePage == 1;
        final List<LiteCatalog.Category> initialCategoriesSnap =
                new ArrayList<LiteCatalog.Category>(categories);
        work(
                new Job() {
                    public void run() throws Exception {
                        List<LiteCatalog.Category> loadedCategories = initialCategoriesSnap;
                        com.pilipala.emby.EmbyLibrary emby =
                                site.api.startsWith("emby://account/")
                                        ? com.pilipala.emby.EmbyAccounts.open(
                                                LiteActivity.this, site.api)
                                        : null;
                        final JSONObject response;
                        if (emby != null) {
                            if (needCategoriesFetch) {
                                try {
                                    List<LiteCatalog.Category> parsedCats =
                                            LiteCatalog.categories(emby.home().toString());
                                    if (!parsedCats.isEmpty()) loadedCategories = parsedCats;
                                } catch (Throwable ignored) {
                                }
                            }
                            response =
                                    emby.list(
                                            effectiveCategoryId,
                                            effectiveKeyword,
                                            effectivePage);
                        } else if (effectiveKeyword.length() > 0) {
                            response =
                                    LiteSourceEngine.search(
                                            LiteActivity.this,
                                            site,
                                            effectiveKeyword,
                                            effectivePage);
                        } else if (effectiveCategoryId.length() > 0) {
                            response =
                                    LiteSourceEngine.loadCategory(
                                            LiteActivity.this,
                                            site,
                                            effectiveCategoryId,
                                            effectivePage,
                                            null);
                        } else if (needCategoriesFetch || effectivePage == 1) {
                            JSONObject homeResp =
                                    LiteSourceEngine.loadHome(LiteActivity.this, site);
                            List<LiteCatalog.Category> parsedCats =
                                    LiteCatalog.categories(homeResp.toString());
                            if (!parsedCats.isEmpty()) loadedCategories = parsedCats;
                            JSONArray homeList = homeResp.optJSONArray("list");
                            if ((homeList == null || homeList.length() == 0)
                                    && !loadedCategories.isEmpty()) {
                                // Many T4 / CSP / AList / XBPQ sites only return classes in homeContent
                                response =
                                        LiteSourceEngine.loadCategory(
                                                LiteActivity.this,
                                                site,
                                                loadedCategories.get(0).id,
                                                1,
                                                null);
                            } else {
                                response = homeResp;
                            }
                        } else {
                            response =
                                    LiteSourceEngine.loadCategory(
                                            LiteActivity.this,
                                            site,
                                            "",
                                            effectivePage,
                                            null);
                        }
                        final List<LiteCatalog.Category> fetchedCategories = loadedCategories;
                        final JSONArray list = response.optJSONArray("list");
                        final List<JSONObject> items = new ArrayList<JSONObject>();
                        if (list != null) {
                            for (int i = 0; i < Math.min(list.length(), 80); i++) {
                                JSONObject video = list.optJSONObject(i);
                                if (video != null) items.add(video);
                            }
                        } else if (fetchedCategories.isEmpty()) {
                            throw new java.io.IOException("片源未返回有效影片列表");
                        }
                        final int pageCount = Math.max(1, response.optInt("pagecount", 1));
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        getPreferences(0)
                                                .edit()
                                                .putString("loading_site", "")
                                                .commit();
                                        if (dead || id != epoch) return;
                                        categories = fetchedCategories;
                                        categoriesSiteId = site.siteId();
                                        showCategories(effectiveKeyword, effectiveCategoryId);
                                        renderCatalogResults(
                                                site,
                                                effectiveKeyword,
                                                effectiveCategoryId,
                                                effectivePage,
                                                pageCount,
                                                items,
                                                0,
                                                -1);
                                    }
                                });
                    }
                });
    }

    void addCatalogHeaderControls(final String effectiveKeyword, final String effectiveCategoryId) {
        List<View> topActions = new ArrayList<View>();
        topActions.add(
                makeActionButton(
                        "搜索此来源",
                        false,
                        new Runnable() {
                            public void run() {
                                search();
                            }
                        }));
        topActions.add(
                makeActionButton(
                        "切换片源",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        if (effectiveKeyword.length() > 0) {
            topActions.add(
                    makeActionButton(
                            "清除搜索：「" + truncate(effectiveKeyword, 6) + "」",
                            true,
                            new Runnable() {
                                public void run() {
                                    catalog("", "", 1);
                                }
                            }));
        }
        addGridViews(page, topActions, topActions.size(), 42);
        showCategories(effectiveKeyword, effectiveCategoryId);
    }

    void restoreCatalog(DetailOrigin origin) {
        if (origin == null || origin.catalogSite == null) {
            catalog(lastQuery, lastCategory, lastPage);
            return;
        }
        selected = origin.catalogSite;
        categories = new ArrayList<LiteCatalog.Category>(origin.catalogCategories);
        categoriesSiteId = selected != null ? selected.siteId() : "";
        lastQuery = origin.catalogKeyword;
        lastCategory = origin.catalogCategoryId;
        lastPage = origin.catalogPage;
        base(selected.name);
        currentPageKind = "catalog";
        addCatalogHeaderControls(origin.catalogKeyword, origin.catalogCategoryId);
        renderCatalogResults(
                selected,
                origin.catalogKeyword,
                origin.catalogCategoryId,
                origin.catalogPage,
                origin.catalogPageCount,
                origin.catalogItems,
                origin.scrollY,
                origin.focusIndex);
    }

    void renderCatalogResults(
            final LiteCatalog.Site site,
            final String effectiveKeyword,
            final String effectiveCategoryId,
            final int effectivePage,
            final int pageCount,
            final List<JSONObject> items,
            final int restoreScrollY,
            final int restoreFocusIndex) {
        if (items.isEmpty()) {
            status.setText(
                    effectiveKeyword.length() > 0
                            ? "当前源「"
                                    + site.name
                                    + "」中未检索到「"
                                    + effectiveKeyword
                                    + "」相关结果（响应正常，确实零命中）"
                            : "没有结果");
        } else {
            status.setText(
                    (effectiveKeyword.length() > 0 ? "搜索「" + effectiveKeyword + "」 · " : "")
                            + "第 "
                            + effectivePage
                            + " / "
                            + pageCount
                            + " 页（共 "
                            + items.size()
                            + " 项）");
        }
        final List<LiteCatalog.Category> catsSnap =
                new ArrayList<LiteCatalog.Category>(categories);
        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < items.size(); i++) {
            final int cardIdx = i;
            final JSONObject video = items.get(i);
            final String vodId = video.optString("vod_id");
            String vodName = video.optString("vod_name", "未命名");
            String vodPic = video.optString("vod_pic", "");
            String vodRemarks = video.optString("vod_remarks", "");
            String vodYear = video.optString("vod_year", "");
            cards.add(
                    createPosterCard(
                            vodName,
                            vodPic,
                            vodRemarks,
                            vodYear,
                            site.headers,
                            new Runnable() {
                                public void run() {
                                    detailOrigin =
                                            DetailOrigin.forCatalog(
                                                    currentScrollY(),
                                                    cardIdx,
                                                    site,
                                                    catsSnap,
                                                    effectiveKeyword,
                                                    effectiveCategoryId,
                                                    effectivePage,
                                                    pageCount,
                                                    items);
                                    selected = site;
                                    if ("folder".equalsIgnoreCase(video.optString("vod_tag", ""))) {
                                        catalog("", vodId, 1);
                                        return;
                                    }
                                    pendingHistoryFallbackTitle = "";
                                    detail(vodId);
                                }
                            }));
        }
        addGridViews(page, cards, posterColumns(), -2);
        lastRenderedCards = cards;

        List<View> pagerBtns = new ArrayList<View>();
        if (effectivePage > 1) {
            pagerBtns.add(
                    makeActionButton(
                            "上一页",
                            false,
                            new Runnable() {
                                public void run() {
                                    catalog(
                                            effectiveKeyword,
                                            effectiveCategoryId,
                                            effectivePage - 1);
                                }
                            }));
        }
        if (effectivePage < pageCount) {
            pagerBtns.add(
                    makeActionButton(
                            "下一页",
                            true,
                            new Runnable() {
                                public void run() {
                                    catalog(
                                            effectiveKeyword,
                                            effectiveCategoryId,
                                            effectivePage + 1);
                                }
                            }));
        }
        if (cards.size() > 8) {
            pagerBtns.add(
                    makeActionButton(
                            "返回顶部",
                            false,
                            new Runnable() {
                                public void run() {
                                    if (mainScroll != null)
                                        mainScroll.fullScroll(View.FOCUS_UP);
                                }
                            }));
        }
        if (!pagerBtns.isEmpty()) {
            addGridViews(page, pagerBtns, pagerBtns.size(), 46);
        }
        restoreScrollAndFocus(cards, restoreScrollY, restoreFocusIndex);
    }

    @SuppressWarnings("deprecation")
    View createPosterCard(
            String title,
            String picUrl,
            String remarks,
            String subInfo,
            Map<String, String> headers,
            final Runnable onClick) {
        final LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setFocusable(true);
        card.setClickable(true);
        card.setPadding(dp(6), dp(6), dp(6), dp(8));
        styleCard(card, false);

        int cols = posterColumns();
        int cardWidthPx =
                Math.max(
                        dp(110),
                        (getResources().getDisplayMetrics().widthPixels - dp(64)) / cols);
        int posterHeightPx = (int) (cardWidthPx * 1.32f);

        FrameLayout posterFrame = new FrameLayout(this);
        GradientDrawable posterBg = new GradientDrawable();
        posterBg.setColor(COLOR_CARD_SUBTLE);
        posterBg.setCornerRadius(dp(8));
        posterFrame.setBackgroundDrawable(posterBg);

        TextView placeholder = text(truncate(title, 4), 13);
        placeholder.setTextColor(0xff525466);
        placeholder.setGravity(Gravity.CENTER);
        posterFrame.addView(placeholder, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));

        ImageView img = new ImageView(this);
        img.setScaleType(ImageView.ScaleType.CENTER_CROP);
        posterFrame.addView(img, new FrameLayout.LayoutParams(-1, -1));
        LiteImageLoader.load(this, img, picUrl, headers, cardWidthPx, posterHeightPx);

        if (remarks != null && remarks.trim().length() > 0) {
            TextView badge = text( truncate(remarks.trim(), 10), 11);
            badge.setPadding(dp(6), dp(2), dp(6), dp(2));
            badge.setTextColor(0xffffffff);
            GradientDrawable badgeBg = new GradientDrawable();
            badgeBg.setColor(0xcc101013);
            badgeBg.setCornerRadius(dp(6));
            badge.setBackgroundDrawable(badgeBg);
            FrameLayout.LayoutParams blp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.RIGHT);
            blp.setMargins(dp(4), dp(4), dp(4), dp(4));
            posterFrame.addView(badge, blp);
        }

        card.addView(posterFrame, new LinearLayout.LayoutParams(-1, posterHeightPx));

        TextView nameView = text(title, 15);
        nameView.setPadding(dp(4), dp(6), dp(4), dp(2));
        nameView.setSingleLine(true);
        nameView.setEllipsize(TextUtils.TruncateAt.END);
        nameView.setTypeface(null, Typeface.BOLD);
        card.addView(nameView, new LinearLayout.LayoutParams(-1, -2));

        if (subInfo != null && subInfo.trim().length() > 0) {
            TextView subView = text(subInfo.trim(), 12);
            subView.setPadding(dp(4), 0, dp(4), 0);
            subView.setTextColor(COLOR_MUTED);
            subView.setSingleLine(true);
            subView.setEllipsize(TextUtils.TruncateAt.END);
            card.addView(subView, new LinearLayout.LayoutParams(-1, -2));
        }

        card.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        styleCard(card, focus);
                    }
                });
        card.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        onClick.run();
                    }
                });
        return card;
    }

    void showCategories(String keyword, String categoryId) {
        if (!categories.isEmpty()
                && selected != null
                && selected.siteId().equals(categoriesSiteId)
                && keyword.length() == 0
                && page.findViewWithTag("source-categories") == null) {
            HorizontalScrollView catScroll = new HorizontalScrollView(this);
            catScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout catRow = new LinearLayout(this);
            catRow.setOrientation(LinearLayout.HORIZONTAL);
            catScroll.setTag("source-categories");
            catScroll.addView(catRow);
            page.addView(catScroll);
            addCategoryChip(catRow, "全部", "", categoryId.length() == 0);
            for (int i = 0; i < Math.min(categories.size(), 25); i++) {
                final LiteCatalog.Category c = categories.get(i);
                addCategoryChip(catRow, c.name, c.id, c.id.equals(categoryId));
            }
        }
    }

    void addCategoryChip(
            LinearLayout row, String label, final String catId, final boolean active) {
        addInteractiveChip(
                row,
                label,
                active,
                new Runnable() {
                    public void run() {
                        catalog("", catId, 1);
                    }
                });
    }

    void addInteractiveChip(
            LinearLayout row, String label, final boolean active, final Runnable action) {
        final TextView chip = text(label, 14);
        chip.setPadding(dp(12), dp(6), dp(12), dp(6));
        chip.setFocusable(true);
        chip.setClickable(true);
        chip.setSingleLine(true);
        styleChip(chip, active, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(38));
        lp.setMargins(dp(4), dp(4), dp(4), dp(4));
        chip.setGravity(Gravity.CENTER);
        chip.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        styleChip(chip, active, focus);
                    }
                });
        chip.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        action.run();
                    }
                });
        row.addView(chip, lp);
    }

    void search() {
        loadConfiguredSites();
        String title = selected != null ? "搜索 · " + selected.name : "全站搜索";
        base(title);
        currentPageKind = "search";
        final int searchSession = epoch;
        int eligibleStd = 0;
        int embyCount = 0;
        int unsupportedCount = 0;
        int nonSearchableCount = 0;
        for (int i = 0; i < sites.size(); i++) {
            LiteCatalog.Site s = sites.get(i);
            if (!s.supported) {
                unsupportedCount++;
            } else if (s.api != null && s.api.startsWith("emby://")) {
                embyCount++;
            } else if (s.searchable) {
                eligibleStd++;
            } else {
                nonSearchableCount++;
            }
        }
        status.setText(
                "支持手机扫码打字输入、遥控器快捷键盘，或点击输入框调起系统输入法 · "
                        + formatSearchEntryScope(
                                eligibleStd, embyCount, unsupportedCount, nonSearchableCount));

        final EditText input = new EditText(this);
        input.setSingleLine();
        input.setTextColor(0xffffffff);
        input.setHint("输入片名关键词或拼音首字母…");
        input.setText(lastQuery);
        page.addView(input);

        List<View> searchActions = new ArrayList<View>();
        if (selected != null && selected.supported) {
            searchActions.add(
                    makeActionButton(
                            "搜索当前源",
                            true,
                            new Runnable() {
                                public void run() {
                                    String kw = input.getText().toString().trim();
                                    if (kw.length() > 0) {
                                        LiteStore.addSearchKeyword(LiteActivity.this, kw);
                                    }
                                    catalog(kw, 1);
                                }
                            }));
        }
        searchActions.add(
                makeActionButton(
                        "全站聚合搜索",
                        selected == null,
                        new Runnable() {
                            public void run() {
                                String kw = input.getText().toString().trim();
                                if (kw.length() == 0) {
                                    status.setText("请输入搜索关键词");
                                    return;
                                }
                                LiteStore.addSearchKeyword(LiteActivity.this, kw);
                                globalSearch(kw);
                            }
                        }));
        searchActions.add(
                makeActionButton(
                        "退格 ⌫",
                        false,
                        new Runnable() {
                            public void run() {
                                String s = input.getText().toString();
                                if (s.length() > 0) {
                                    input.setText(s.substring(0, s.length() - 1));
                                    input.setSelection(input.getText().length());
                                }
                            }
                        }));
        searchActions.add(
                makeActionButton(
                        "清空",
                        false,
                        new Runnable() {
                            public void run() {
                                input.setText("");
                            }
                        }));
        addGridViews(page, searchActions, isTvOrLandscape() ? 4 : 2, 44);

        try {
            String host = detectLanHost();
            if (host.length() > 0) {
                pairing =
                        new ConfigServer(
                                null,
                                null,
                                new ConfigServer.SearchHandler() {
                                    public void onKeyword(
                                            final String keyword, final boolean submitNow) {
                                        ui.post(
                                                new Runnable() {
                                                    public void run() {
                                                        if (dead || epoch != searchSession) return;
                                                        String kw =
                                                                keyword == null
                                                                        ? ""
                                                                        : keyword.trim();
                                                        if (kw.length() == 0) return;
                                                        input.setText(kw);
                                                        input.setSelection(
                                                                input.getText().length());
                                                        LiteStore.addSearchKeyword(
                                                                LiteActivity.this, kw);
                                                        if (submitNow) {
                                                            if (selected != null
                                                                    && selected.supported) {
                                                                catalog(kw, 1);
                                                            } else {
                                                                globalSearch(kw);
                                                            }
                                                        } else {
                                                            status.setText(
                                                                    "已填入手机输入的关键词：「"
                                                                            + kw
                                                                            + "」，点击搜索按钮即可查找。");
                                                        }
                                                    }
                                                });
                                    }
                                });
                String qrUrl = "http://" + host + ":" + pairing.port() + "/" + pairing.token + "/search";
                Bitmap qrBmp = buildQrBitmap(qrUrl, 240);
                if (qrBmp != null) {
                    LinearLayout qrCard = new LinearLayout(this);
                    qrCard.setOrientation(LinearLayout.HORIZONTAL);
                    qrCard.setGravity(Gravity.CENTER_VERTICAL);
                    qrCard.setPadding(dp(12), dp(10), dp(12), dp(10));
                    styleCard(qrCard, false);

                    ImageView qrImg = new ImageView(this);
                    qrImg.setImageBitmap(qrBmp);
                    qrCard.addView(qrImg, new LinearLayout.LayoutParams(dp(108), dp(108)));

                    LinearLayout qrInfo = new LinearLayout(this);
                    qrInfo.setOrientation(LinearLayout.VERTICAL);
                    qrInfo.setPadding(dp(12), 0, 0, 0);
                    TextView qrTitle = text("手机扫码打字搜片", 16);
                    qrTitle.setTypeface(null, Typeface.BOLD);
                    qrTitle.setPadding(0, 0, 0, dp(4));
                    qrInfo.addView(qrTitle);
                    TextView qrSub =
                            text("同一局域网下使用手机相机或浏览器扫码，输入中文片名提交后电视自动搜索", 13);
                    qrSub.setTextColor(COLOR_MUTED);
                    qrSub.setPadding(0, 0, 0, dp(2));
                    qrInfo.addView(qrSub);
                    TextView qrAddr = text(qrUrl, 12);
                    qrAddr.setTextColor(COLOR_ACCENT);
                    qrAddr.setPadding(0, 0, 0, 0);
                    qrInfo.addView(qrAddr);
                    qrCard.addView(qrInfo, new LinearLayout.LayoutParams(0, -2, 1f));

                    LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(-1, -2);
                    cardLp.setMargins(0, dp(6), 0, dp(6));
                    page.addView(qrCard, cardLp);
                }
            }
        } catch (Throwable ignored) {
            closePairing();
        }

        addSectionHeader("遥控器快捷键盘");
        String keys = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
        List<View> keyBtns = new ArrayList<View>();
        for (int i = 0; i < keys.length(); i++) {
            final String ch = String.valueOf(keys.charAt(i));
            keyBtns.add(
                    makeActionButton(
                            ch,
                            false,
                            new Runnable() {
                                public void run() {
                                    input.setText(input.getText().toString() + ch);
                                    input.setSelection(input.getText().length());
                                }
                            }));
        }
        addGridViews(page, keyBtns, isTvOrLandscape() ? 9 : 6, 40);

        List<String> history = LiteStore.getSearchHistory(this);
        if (!history.isEmpty()) {
            addSectionHeader("历史搜索");
            HorizontalScrollView histScroll = new HorizontalScrollView(this);
            LinearLayout histRow = new LinearLayout(this);
            histRow.setOrientation(LinearLayout.HORIZONTAL);
            histScroll.addView(histRow);
            page.addView(histScroll);
            for (int i = 0; i < history.size(); i++) {
                final String kw = history.get(i);
                addInteractiveChip(
                        histRow,
                        kw,
                        false,
                        new Runnable() {
                            public void run() {
                                input.setText(kw);
                                if (selected != null && selected.supported) catalog(kw, 1);
                                else globalSearch(kw);
                            }
                        });
            }
            addInteractiveChip(
                    histRow,
                    "清空历史",
                    false,
                    new Runnable() {
                        public void run() {
                            LiteStore.clearSearchHistory(LiteActivity.this);
                            search();
                        }
                    });
        }
    }

    void globalSearch(final String keyword) {
        loadConfiguredSites();
        final String cleanKeyword = keyword == null ? "" : keyword.trim();
        lastQuery = cleanKeyword;
        base("全站搜索 · " + cleanKeyword);
        currentPageKind = "global_search";
        final int id = epoch;
        final List<LiteCatalog.Site> searchableSites = new ArrayList<LiteCatalog.Site>();
        int totalEligibleStandardCount = 0;
        int embyCountVal = 0;
        int unsupportedCountVal = 0;
        int nonSearchableCountVal = 0;
        for (int i = 0; i < sites.size(); i++) {
            LiteCatalog.Site s = sites.get(i);
            if (!s.supported) {
                unsupportedCountVal++;
            } else if (s.api != null && s.api.startsWith("emby://")) {
                embyCountVal++;
            } else if (!s.searchable) {
                nonSearchableCountVal++;
            } else {
                totalEligibleStandardCount++;
                if (searchableSites.size() < 12) {
                    searchableSites.add(s);
                }
            }
        }
        final int totalEligibleStandard = totalEligibleStandardCount;
        final int embyCount = embyCountVal;
        final int unsupportedCount = unsupportedCountVal;
        if (searchableSites.isEmpty()) {
            if (embyCount > 0) {
                status.setText(
                        "当前没有可聚合检索的标准 CMS 片源（已配置 "
                                + embyCount
                                + " 个 Emby 媒体库，请从首页进入对应 Emby 库执行库内搜索）。");
            } else if (unsupportedCount > 0) {
                status.setText(
                        "当前配置中的 "
                                + unsupportedCount
                                + " 个片源均需外部 Spider / JAR / JS / Python 或网盘插件，轻量版无法执行全站聚合搜索。");
            } else if (nonSearchableCountVal > 0) {
                status.setText("当前配置中的标准片源均未开启搜索（searchable=0）。");
            } else {
                status.setText("没有可聚合检索的标准片源，请先导入配置。");
            }
            return;
        }
        work(
                new Job() {
                    public void run() throws Exception {
                        final List<JSONObject> merged = new ArrayList<JSONObject>();
                        final List<LiteCatalog.Site> matchedSites =
                                new ArrayList<LiteCatalog.Site>();
                        int okCount = 0;
                        int failCount = 0;
                        final List<String> failedSiteNames = new ArrayList<String>();
                        ExecutorService searchPool =
                                Executors.newFixedThreadPool(Math.min(4, searchableSites.size()));
                        try {
                            List<Future<SiteSearchOutcome>> futures =
                                    new ArrayList<Future<SiteSearchOutcome>>(
                                            searchableSites.size());
                            for (int i = 0; i < searchableSites.size(); i++) {
                                final LiteCatalog.Site s = searchableSites.get(i);
                                futures.add(
                                        searchPool.submit(
                                                new Callable<SiteSearchOutcome>() {
                                                    public SiteSearchOutcome call() {
                                                        List<JSONObject> found =
                                                                new ArrayList<JSONObject>();
                                                        if (dead
                                                                || id != epoch
                                                                || Thread.currentThread()
                                                                        .isInterrupted()) {
                                                            return new SiteSearchOutcome(
                                                                    s, false, found, "cancelled");
                                                        }
                                                        try {
                                                            JSONObject resp =
                                                                    LiteSourceEngine.search(
                                                                            LiteActivity.this,
                                                                            s,
                                                                            cleanKeyword,
                                                                            1);
                                                            JSONArray arr =
                                                                    resp.optJSONArray("list");
                                                            if (arr == null) {
                                                                return new SiteSearchOutcome(
                                                                        s,
                                                                        false,
                                                                        found,
                                                                        "missing list");
                                                            }
                                                            for (int j = 0;
                                                                    j < Math.min(arr.length(), 8);
                                                                    j++) {
                                                                JSONObject v = arr.optJSONObject(j);
                                                                if (v != null
                                                                        && v.optString("vod_id")
                                                                                        .length()
                                                                                > 0) {
                                                                    found.add(v);
                                                                }
                                                            }
                                                            return new SiteSearchOutcome(
                                                                    s, true, found, "");
                                                        } catch (Throwable err) {
                                                            return new SiteSearchOutcome(
                                                                    s,
                                                                    false,
                                                                    found,
                                                                    err.getMessage());
                                                        }
                                                    }
                                                }));
                            }
                            for (int i = 0; i < futures.size(); i++) {
                                if (dead || id != epoch || Thread.currentThread().isInterrupted()) {
                                    return;
                                }
                                LiteCatalog.Site s = searchableSites.get(i);
                                try {
                                    SiteSearchOutcome outcome = futures.get(i).get();
                                    if (outcome != null && outcome.succeeded) {
                                        okCount++;
                                        for (int j = 0; j < outcome.items.size(); j++) {
                                            merged.add(outcome.items.get(j));
                                            matchedSites.add(s);
                                        }
                                    } else {
                                        failCount++;
                                        failedSiteNames.add(s.name);
                                    }
                                } catch (InterruptedException ie) {
                                    Thread.currentThread().interrupt();
                                    return;
                                } catch (Throwable ignored) {
                                    failCount++;
                                    failedSiteNames.add(s.name);
                                }
                            }
                        } finally {
                            searchPool.shutdownNow();
                        }
                        final String summaryText =
                                formatGlobalSearchSummary(
                                        cleanKeyword,
                                        totalEligibleStandard,
                                        searchableSites.size(),
                                        okCount,
                                        failCount,
                                        failedSiteNames,
                                        merged.size(),
                                        embyCount,
                                        unsupportedCount);
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        if (dead || id != epoch) return;
                                        renderGlobalSearchResults(
                                                cleanKeyword,
                                                merged,
                                                matchedSites,
                                                summaryText,
                                                0,
                                                -1,
                                                false);
                                    }
                                });
                    }
                });
    }

    void renderGlobalSearchResults(
            final String keyword,
            final List<JSONObject> merged,
            final List<LiteCatalog.Site> matchedSites,
            final String summaryText,
            final int restoreScrollY,
            final int restoreFocusIndex,
            boolean rebuildBase) {
        if (rebuildBase) {
            base("全站搜索 · " + keyword);
        }
        currentPageKind = "global_search";
        lastQuery = keyword;
        status.setText(summaryText);
        List<View> topOps = new ArrayList<View>();
        topOps.add(
                makeActionButton(
                        "重新搜索",
                        false,
                        new Runnable() {
                            public void run() {
                                search();
                            }
                        }));
        topOps.add(
                makeActionButton(
                        "返回首页",
                        false,
                        new Runnable() {
                            public void run() {
                                home();
                            }
                        }));
        addGridViews(page, topOps, topOps.size(), 42);
        List<View> cards = new ArrayList<View>();
        for (int i = 0; i < merged.size(); i++) {
            final int cardIdx = i;
            final JSONObject v = merged.get(i);
            final LiteCatalog.Site s = matchedSites.get(i);
            cards.add(
                    createPosterCard(
                            v.optString("vod_name", "未命名"),
                            v.optString("vod_pic", ""),
                            v.optString("vod_remarks", ""),
                            "来源：" + s.name,
                            s.headers,
                            new Runnable() {
                                public void run() {
                                    detailOrigin =
                                            DetailOrigin.forGlobalSearch(
                                                    currentScrollY(),
                                                    cardIdx,
                                                    keyword,
                                                    merged,
                                                    matchedSites,
                                                    summaryText);
                                    selected = s;
                                    detail(v.optString("vod_id"));
                                }
                            }));
        }
        addGridViews(page, cards, posterColumns(), -2);
        lastRenderedCards = cards;
        restoreScrollAndFocus(cards, restoreScrollY, restoreFocusIndex);
    }

    void detail(final String videoId) {
        base("影片详情");
        inDetail = true;
        currentPageKind = "detail";
        final int id = epoch;
        final LiteCatalog.Site site = selected;
        final String fallbackTitle = pendingHistoryFallbackTitle;
        pendingHistoryFallbackTitle = "";
        work(
                new Job() {
                    public void run() throws Exception {
                        JSONObject video = null;
                        Exception primaryError = null;
                        try {
                            JSONObject detResp =
                                    site.api.startsWith("emby://account/")
                                            ? com.pilipala.emby.EmbyAccounts.open(
                                                            LiteActivity.this, site.api)
                                                    .detail(videoId)
                                            : LiteSourceEngine.loadDetail(
                                                    LiteActivity.this, site, videoId);
                            JSONArray arr = detResp != null ? detResp.optJSONArray("list") : null;
                            if (arr != null && arr.length() > 0) {
                                video = arr.optJSONObject(0);
                            }
                        } catch (Exception ex) {
                            primaryError = ex;
                        }
                        // History/Favorite recovery: if stale vod_id expired, re-search same site by title
                        if (video == null
                                && fallbackTitle != null
                                && fallbackTitle.length() > 0
                                && !site.api.startsWith("emby://account/")) {
                            try {
                                JSONObject sr =
                                        LiteSourceEngine.search(
                                                LiteActivity.this, site, fallbackTitle, 1);
                                JSONArray sArr = sr != null ? sr.optJSONArray("list") : null;
                                if (sArr != null && sArr.length() > 0) {
                                    JSONObject best = sArr.optJSONObject(0);
                                    for (int i = 0; i < sArr.length(); i++) {
                                        JSONObject cand = sArr.optJSONObject(i);
                                        if (cand != null
                                                && fallbackTitle.equalsIgnoreCase(
                                                        cand.optString("vod_name", "").trim())) {
                                            best = cand;
                                            break;
                                        }
                                    }
                                    String freshId =
                                            best != null ? best.optString("vod_id", "").trim() : "";
                                    if (freshId.length() > 0) {
                                        JSONObject freshDet =
                                                LiteSourceEngine.loadDetail(
                                                        LiteActivity.this, site, freshId);
                                        JSONArray fArr =
                                                freshDet != null
                                                        ? freshDet.optJSONArray("list")
                                                        : null;
                                        if (fArr != null && fArr.length() > 0) {
                                            video = fArr.optJSONObject(0);
                                        }
                                    }
                                }
                            } catch (Exception ignored) {
                            }
                        }
                        if (video == null) {
                            if (fallbackTitle != null && fallbackTitle.length() > 0) {
                                ui.post(
                                        new Runnable() {
                                            public void run() {
                                                if (!dead && epoch == id) {
                                                    globalSearch(fallbackTitle);
                                                    if (status != null) {
                                                        status.setText(
                                                                "原片源记录已失效，已自动为你全站搜索「"
                                                                        + fallbackTitle
                                                                        + "」的可用新线路：");
                                                    }
                                                }
                                            }
                                        });
                                return;
                            }
                            if (primaryError != null) throw primaryError;
                            throw new java.io.IOException("未获取到影片详情");
                        }
                        final JSONObject finalVideo = video;
                        ui.post(
                                new Runnable() {
                                    public void run() {
                                        if (!dead && epoch == id) {
                                            activeDetailLine = -1;
                                            activeEpisodeGroup = 0;
                                            episodeReversed = false;
                                            showDetail(finalVideo);
                                        }
                                    }
                                });
                    }
                });
    }

    private static String episodeUrlSignature(List<EpisodeItem> episodes) {
        if (episodes == null || episodes.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < episodes.size(); i++) {
            if (i > 0) sb.append('\n');
            sb.append(episodes.get(i).url);
        }
        return sb.toString();
    }

    private static boolean lineHasDirectStream(List<EpisodeItem> episodes) {
        if (episodes == null || episodes.isEmpty()) return false;
        for (int i = 0; i < Math.min(episodes.size(), 3); i++) {
            if (LiteCatalog.isDirectStreamUrl(episodes.get(i).url)) return true;
        }
        return false;
    }

    private static List<String> sortedJsonObjectKeys(JSONObject obj) {
        List<String> keys = new ArrayList<String>();
        if (obj == null) return keys;
        java.util.Iterator<String> it = obj.keys();
        while (it.hasNext()) keys.add(it.next());
        boolean allNumeric = !keys.isEmpty();
        for (int i = 0; i < keys.size(); i++) {
            String k = keys.get(i).trim();
            if (k.length() == 0) {
                allNumeric = false;
                break;
            }
            for (int c = 0; c < k.length(); c++) {
                char ch = k.charAt(c);
                if (ch < '0' || ch > '9') {
                    allNumeric = false;
                    break;
                }
            }
            if (!allNumeric) break;
        }
        if (allNumeric) {
            Collections.sort(
                    keys,
                    new java.util.Comparator<String>() {
                        public int compare(String a, String b) {
                            try {
                                long la = Long.parseLong(a.trim());
                                long lb = Long.parseLong(b.trim());
                                return la < lb ? -1 : (la > lb ? 1 : 0);
                            } catch (Exception ignored) {
                                return a.compareTo(b);
                            }
                        }
                    });
        }
        return keys;
    }

    private static List<EpisodeItem> parseStructuredPlayListEntryEpisodes(JSONObject entry) {
        List<EpisodeItem> out = new ArrayList<EpisodeItem>();
        if (entry == null) return out;
        Object urlsField = entry.opt("urls");
        if (urlsField instanceof JSONObject) {
            JSONObject urlsObj = (JSONObject) urlsField;
            List<String> keys = sortedJsonObjectKeys(urlsObj);
            for (int i = 0; i < keys.size(); i++) {
                String key = keys.get(i);
                Object val = urlsObj.opt(key);
                if (val instanceof JSONObject) {
                    JSONObject epObj = (JSONObject) val;
                    String epUrl = com.pilipala.source.Json.str(epObj, "url", "").trim();
                    if (epUrl.length() == 0) continue;
                    String epName = com.pilipala.source.Json.str(epObj, "name", "").trim();
                    if (epName.length() == 0) epName = "第" + (out.size() + 1) + "集";
                    out.add(new EpisodeItem(epName, epUrl, out.size()));
                } else if (val instanceof String) {
                    List<EpisodeItem> parsed = parseLineEpisodes((String) val, out.size() + 1);
                    for (int j = 0; j < parsed.size(); j++) {
                        EpisodeItem p = parsed.get(j);
                        out.add(new EpisodeItem(p.name, p.url, out.size()));
                    }
                }
            }
        } else if (urlsField instanceof JSONArray) {
            JSONArray urlsArr = (JSONArray) urlsField;
            for (int i = 0; i < urlsArr.length(); i++) {
                Object val = urlsArr.opt(i);
                if (val instanceof JSONObject) {
                    JSONObject epObj = (JSONObject) val;
                    String epUrl = com.pilipala.source.Json.str(epObj, "url", "").trim();
                    if (epUrl.length() == 0) continue;
                    String epName = com.pilipala.source.Json.str(epObj, "name", "").trim();
                    if (epName.length() == 0) epName = "第" + (out.size() + 1) + "集";
                    out.add(new EpisodeItem(epName, epUrl, out.size()));
                } else if (val instanceof String) {
                    List<EpisodeItem> parsed = parseLineEpisodes((String) val, out.size() + 1);
                    for (int j = 0; j < parsed.size(); j++) {
                        EpisodeItem p = parsed.get(j);
                        out.add(new EpisodeItem(p.name, p.url, out.size()));
                    }
                }
            }
        }
        if (out.isEmpty()) {
            String urlStr = com.pilipala.source.Json.str(entry, "url", "").trim();
            if (urlStr.length() > 0) {
                out.addAll(parseLineEpisodes(urlStr));
            }
        }
        return out;
    }

    private static PlayLine parseStructuredPlayListEntry(JSONObject p, int fallbackIndex) {
        if (p == null) return null;
        List<EpisodeItem> eps = parseStructuredPlayListEntryEpisodes(p);
        if (eps.isEmpty()) return null;
        JSONObject pInfo = p.optJSONObject("player_info");
        String showName =
                pInfo != null ? com.pilipala.source.Json.str(pInfo, "show", "").trim() : "";
        String fromCode =
                pInfo != null ? com.pilipala.source.Json.str(pInfo, "from", "").trim() : "";
        if (fromCode.length() == 0) fromCode = com.pilipala.source.Json.str(p, "from", "").trim();
        if (showName.length() == 0) {
            showName = com.pilipala.source.Json.str(p, "show", "").trim();
        }
        if (showName.length() == 0) {
            showName = fromCode.length() > 0 ? fromCode : com.pilipala.source.Json.str(p, "name", "").trim();
        }
        if (showName.length() == 0) {
            showName = "线路 " + fallbackIndex;
        }
        return new PlayLine(showName, fromCode, eps, lineHasDirectStream(eps));
    }

    public static List<PlayLine> extractPlayLines(JSONObject video, String preferredLine) {
        List<PlayLine> result = new ArrayList<PlayLine>();
        if (video == null) return result;

        // 1. Traditional vod_play_from / vod_play_url
        String rawPlayUrl = com.pilipala.source.Json.str(video, "vod_play_url", "").trim();
        String rawPlayFrom = com.pilipala.source.Json.str(video, "vod_play_from", "").trim();
        if (rawPlayUrl.length() > 0) {
            String[] rawLines = rawPlayUrl.split("\\$\\$\\$", -1);
            String[] rawNames =
                    rawPlayFrom.length() > 0 ? rawPlayFrom.split("\\$\\$\\$", -1) : new String[0];
            for (int i = 0; i < rawLines.length; i++) {
                List<EpisodeItem> eps = parseLineEpisodes(rawLines[i]);
                if (eps.isEmpty()) continue;
                String fromCode = i < rawNames.length ? rawNames[i].trim() : "";
                String name = fromCode.length() > 0 ? fromCode : ("线路 " + (result.size() + 1));
                result.add(new PlayLine(name, fromCode, eps, lineHasDirectStream(eps)));
            }
        }

        // 2. Structured vod_play_list (JSONArray or JSONObject)
        Object playListField = video.opt("vod_play_list");
        List<PlayLine> structured = new ArrayList<PlayLine>();
        if (playListField instanceof JSONArray) {
            JSONArray arr = (JSONArray) playListField;
            for (int i = 0; i < arr.length(); i++) {
                PlayLine pl = parseStructuredPlayListEntry(arr.optJSONObject(i), structured.size() + 1);
                if (pl != null) structured.add(pl);
            }
        } else if (playListField instanceof JSONObject) {
            JSONObject obj = (JSONObject) playListField;
            List<String> keys = sortedJsonObjectKeys(obj);
            for (int i = 0; i < keys.size(); i++) {
                PlayLine pl =
                        parseStructuredPlayListEntry(
                                obj.optJSONObject(keys.get(i)), structured.size() + 1);
                if (pl != null) structured.add(pl);
            }
        }

        // 3. Merge structured lines with traditional lines without dropping distinct from codes or episodes
        for (int i = 0; i < structured.size(); i++) {
            PlayLine cand = structured.get(i);
            String candSig = episodeUrlSignature(cand.episodes);
            int matchIdx = -1;
            for (int j = 0; j < result.size(); j++) {
                PlayLine existing = result.get(j);
                boolean conflictingFrom =
                        cand.rawFrom.length() > 0
                                && existing.rawFrom.length() > 0
                                && !cand.rawFrom.equals(existing.rawFrom);
                if (conflictingFrom) {
                    continue;
                }
                if (cand.rawFrom.length() > 0
                        && existing.rawFrom.length() > 0
                        && cand.rawFrom.equals(existing.rawFrom)) {
                    matchIdx = j;
                    break;
                }
                if (candSig.length() > 0 && candSig.equals(episodeUrlSignature(existing.episodes))) {
                    matchIdx = j;
                    break;
                }
                boolean sameNameOrCode =
                        (cand.rawFrom.length() > 0 && cand.rawFrom.equals(existing.name))
                                || (existing.rawFrom.length() > 0
                                        && existing.rawFrom.equals(cand.name))
                                || (cand.rawFrom.length() == 0
                                        && existing.rawFrom.length() == 0
                                        && cand.name.equals(existing.name));
                if (sameNameOrCode) {
                    matchIdx = j;
                    break;
                }
            }
            if (matchIdx >= 0) {
                PlayLine existing = result.get(matchIdx);
                String bestName =
                        (cand.name.length() > 0
                                        && (!cand.name.equals(existing.rawFrom)
                                                || existing.name.startsWith("线路 ")))
                                ? cand.name
                                : existing.name;
                List<EpisodeItem> mergedEps =
                        mergeEpisodesPreserveOrder(existing.episodes, cand.episodes);
                String bestFrom =
                        cand.rawFrom.length() > 0 ? cand.rawFrom : existing.rawFrom;
                result.set(
                        matchIdx,
                        new PlayLine(bestName, bestFrom, mergedEps, lineHasDirectStream(mergedEps)));
            } else {
                result.add(cand);
            }
        }

        if (result.size() <= 1) return result;

        // 4. Respect explicit preferred line if matched; otherwise prioritize direct streams
        if (preferredLine != null && preferredLine.trim().length() > 0) {
            String pref = preferredLine.trim();
            int prefMatch = -1;
            for (int n = 0; n < result.size(); n++) {
                PlayLine pl = result.get(n);
                if (pl.rawFrom.length() > 0 && pref.equals(pl.rawFrom)) {
                    prefMatch = n;
                    break;
                }
            }
            if (prefMatch < 0) {
                for (int n = 0; n < result.size(); n++) {
                    if (pref.equals(result.get(n).name)) {
                        prefMatch = n;
                        break;
                    }
                }
            }
            if (prefMatch >= 0) {
                if (prefMatch > 0) {
                    PlayLine pl = result.remove(prefMatch);
                    result.add(0, pl);
                }
                return result;
            }
        }

        List<PlayLine> directLines = new ArrayList<PlayLine>();
        List<PlayLine> otherLines = new ArrayList<PlayLine>();
        for (int i = 0; i < result.size(); i++) {
            PlayLine pl = result.get(i);
            if (pl.directStream) directLines.add(pl);
            else otherLines.add(pl);
        }
        if (!directLines.isEmpty() && !otherLines.isEmpty()) {
            List<PlayLine> ordered = new ArrayList<PlayLine>(result.size());
            ordered.addAll(directLines);
            ordered.addAll(otherLines);
            return ordered;
        }
        return result;
    }

    private static boolean isGenericEpisodeLabel(String name) {
        if (name == null) return true;
        String t = name.trim();
        return t.length() == 0 || t.matches("^第\\s*\\d+\\s*集$");
    }

    private static List<EpisodeItem> mergeEpisodesPreserveOrder(
            List<EpisodeItem> primary, List<EpisodeItem> secondary) {
        List<EpisodeItem> out = new ArrayList<EpisodeItem>();
        if (primary != null) {
            out.addAll(primary);
        }
        if (secondary != null && !secondary.isEmpty()) {
            int firstSecMatch = -1;
            int firstOutMatch = -1;
            for (int i = 0; i < secondary.size(); i++) {
                EpisodeItem sec = secondary.get(i);
                int found = indexOfEpisodeUrl(out, sec.url);
                if (found >= 0) {
                    firstSecMatch = i;
                    firstOutMatch = found;
                    break;
                }
            }
            if (firstSecMatch < 0) {
                for (int i = 0; i < secondary.size(); i++) {
                    EpisodeItem sec = secondary.get(i);
                    if (indexOfEpisodeUrl(out, sec.url) < 0) {
                        out.add(sec);
                    }
                }
            } else {
                int insertPos = firstOutMatch;
                for (int i = 0; i < firstSecMatch; i++) {
                    EpisodeItem sec = secondary.get(i);
                    if (indexOfEpisodeUrl(out, sec.url) < 0) {
                        out.add(insertPos++, sec);
                    }
                }
                for (int i = firstSecMatch; i < secondary.size(); i++) {
                    EpisodeItem sec = secondary.get(i);
                    int existingIdx = indexOfEpisodeUrl(out, sec.url);
                    if (existingIdx >= 0) {
                        EpisodeItem cur = out.get(existingIdx);
                        if (isGenericEpisodeLabel(cur.name) && !isGenericEpisodeLabel(sec.name)) {
                            out.set(existingIdx, new EpisodeItem(sec.name, cur.url, existingIdx));
                        }
                        insertPos = existingIdx + 1;
                    } else {
                        if (insertPos < 0 || insertPos > out.size()) insertPos = out.size();
                        out.add(insertPos++, sec);
                    }
                }
            }
        }
        List<EpisodeItem> reindexed = new ArrayList<EpisodeItem>(out.size());
        for (int i = 0; i < out.size(); i++) {
            EpisodeItem ep = out.get(i);
            reindexed.add(new EpisodeItem(ep.name, ep.url, i));
        }
        return reindexed;
    }

    private static int indexOfEpisodeUrl(List<EpisodeItem> list, String url) {
        if (url == null) return -1;
        for (int i = 0; i < list.size(); i++) {
            if (url.equals(list.get(i).url)) return i;
        }
        return -1;
    }

    static String formatPlayLineLabel(List<PlayLine> playLines, int idx) {
        if (playLines == null || idx < 0 || idx >= playLines.size()) return "";
        PlayLine pl = playLines.get(idx);
        String baseName =
                (pl.name != null && pl.name.trim().length() > 0)
                        ? pl.name.trim()
                        : ("线路 " + (idx + 1));
        if (pl.rawFrom != null && pl.rawFrom.length() > 0 && !pl.rawFrom.equals(baseName)) {
            for (int i = 0; i < playLines.size(); i++) {
                if (i == idx) continue;
                PlayLine other = playLines.get(i);
                String otherName =
                        (other.name != null && other.name.trim().length() > 0)
                                ? other.name.trim()
                                : ("线路 " + (i + 1));
                if (baseName.equals(otherName) && !pl.rawFrom.equals(other.rawFrom)) {
                    return baseName + " [" + pl.rawFrom + "]";
                }
            }
        }
        return baseName;
    }

    private static String normalizeEpisodeTitle(String name) {
        if (name == null) return "";
        String t = name.trim();
        if (t.startsWith("▶")) t = t.substring(1).trim();
        return t.replaceAll("\\s+", " ").toLowerCase(Locale.ROOT);
    }

    private static boolean isSpecialOrPreviewEpisode(String name) {
        String lower = normalizeEpisodeTitle(name);
        if (lower.length() == 0) return false;
        String[] markers = {
            "预告", "預告", "先导", "先導", "花絮", "彩蛋", "特辑", "特輯", "番外", "幕后", "幕後",
            "片花", "总集", "總集", "trailer", "preview", "teaser", "promo", "making"
        };
        for (int i = 0; i < markers.length; i++) {
            if (lower.contains(markers[i])) return true;
        }
        return lower.matches(".*(?:^|[\\s_\\-.\\[\\(])(?:pv|cm|sp|ova|oad|tc)(?:\\d*|[\\s_\\-.\\]\\)]|$).*");
    }

    private static int parseChineseOrArabicPositiveInt(String raw) {
        if (raw == null) return -1;
        String s = raw.trim();
        if (s.length() == 0) return -1;
        if (s.matches("^0*[1-9]\\d{0,4}$")) {
            return parsePositiveIntSafe(s);
        }
        int total = 0;
        int current = 0;
        boolean sawTen = false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            int digit = -1;
            if (c == '一') digit = 1;
            else if (c == '二' || c == '两' || c == '兩') digit = 2;
            else if (c == '三') digit = 3;
            else if (c == '四') digit = 4;
            else if (c == '五') digit = 5;
            else if (c == '六') digit = 6;
            else if (c == '七') digit = 7;
            else if (c == '八') digit = 8;
            else if (c == '九') digit = 9;
            else if (c == '零' || c == '〇') digit = 0;
            if (digit >= 0) {
                if (sawTen) {
                    total += digit;
                    current = 0;
                } else {
                    current = current * 10 + digit;
                }
            } else if (c == '十') {
                if (sawTen) return -1;
                total += (current == 0 ? 1 : current) * 10;
                current = 0;
                sawTen = true;
            } else {
                return -1;
            }
        }
        int val = total + current;
        return val > 0 ? val : -1;
    }

    private static int canonicalSeasonNumber(String name) {
        if (name == null || isSpecialOrPreviewEpisode(name)) return -1;
        String norm = normalizeEpisodeTitle(name);
        if (norm.length() == 0) return -1;
        java.util.regex.Matcher m =
                java.util.regex.Pattern.compile(
                                "(?:^|[\\s_\\-.\\[\\(])s0*([1-9]\\d{0,2})e0*[1-9]\\d{0,4}(?:$|[\\s_\\-.\\]\\)])")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        m =
                java.util.regex.Pattern.compile(
                                "(?:^|[\\s_\\-.\\[\\(])s0*([1-9]\\d{0,2})(?:$|[\\s_\\-.\\]\\)])")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        m =
                java.util.regex.Pattern.compile("第\\s*([0-9一二三四五六七八九十两兩零〇]{1,4})\\s*季")
                        .matcher(norm);
        if (m.find()) {
            int val = parseChineseOrArabicPositiveInt(m.group(1));
            if (val > 0) return val;
        }
        m =
                java.util.regex.Pattern.compile(
                                "(?:^|[\\s_\\-.\\[\\(])season\\s*0*([1-9]\\d{0,2})(?:$|[\\s_\\-.\\]\\)])")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        return -1;
    }

    private static int canonicalEpisodeNumber(String name) {
        if (name == null || isSpecialOrPreviewEpisode(name)) return -1;
        String norm = normalizeEpisodeTitle(name);
        if (norm.length() == 0) return -1;
        java.util.regex.Matcher m =
                java.util.regex.Pattern.compile("第\\s*0*([1-9]\\d{0,4})\\s*[集话話期回部]")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        m =
                java.util.regex.Pattern.compile("第\\s*([一二三四五六七八九十两兩零〇]{1,4})\\s*[集话話期回]")
                        .matcher(norm);
        if (m.find()) {
            int val = parseChineseOrArabicPositiveInt(m.group(1));
            if (val > 0) return val;
        }
        m =
                java.util.regex.Pattern.compile(
                                "(?:^|[\\s_\\-.\\[\\(])s\\d{1,3}e0*([1-9]\\d{0,4})(?:$|[\\s_\\-.\\]\\)])")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        m =
                java.util.regex.Pattern.compile(
                                "(?:^|[\\s_\\-.\\[\\(])(?:ep|e)\\s*0*([1-9]\\d{0,4})(?:$|[\\s_\\-.\\]\\)])")
                        .matcher(norm);
        if (m.find()) {
            return parsePositiveIntSafe(m.group(1));
        }
        if (norm.matches("^0*([1-9]\\d{0,4})$")) {
            return parsePositiveIntSafe(norm);
        }
        return -1;
    }

    private static boolean hasExplicitEpisodeConflict(String nameA, String nameB) {
        if (nameA == null || nameB == null) return false;
        String a = nameA.trim();
        String b = nameB.trim();
        if (a.length() == 0 || b.length() == 0) return false;
        boolean specialA = isSpecialOrPreviewEpisode(a);
        boolean specialB = isSpecialOrPreviewEpisode(b);
        if (specialA != specialB) return true;
        int seasonA = canonicalSeasonNumber(a);
        int seasonB = canonicalSeasonNumber(b);
        if (seasonA > 0 && seasonB > 0 && seasonA != seasonB) return true;
        int numA = canonicalEpisodeNumber(a);
        int numB = canonicalEpisodeNumber(b);
        if (numA > 0 && numB > 0 && numA != numB) return true;
        return false;
    }

    private static boolean sameCanonicalEpisode(String nameA, String nameB) {
        if (nameA == null || nameB == null) return false;
        if (isSpecialOrPreviewEpisode(nameA) || isSpecialOrPreviewEpisode(nameB)) {
            String na = normalizeEpisodeTitle(nameA);
            return na.length() > 0 && na.equals(normalizeEpisodeTitle(nameB));
        }
        int numA = canonicalEpisodeNumber(nameA);
        int numB = canonicalEpisodeNumber(nameB);
        if (numA <= 0 || numB <= 0 || numA != numB) return false;
        return canonicalSeasonNumber(nameA) == canonicalSeasonNumber(nameB);
    }

    private static int parsePositiveIntSafe(String digits) {
        try {
            int val = Integer.parseInt(digits.trim());
            return val > 0 ? val : -1;
        } catch (Exception ignored) {
            return -1;
        }
    }

    public static int matchEpisodeIndexForLineSwitch(
            List<EpisodeItem> targetEpisodes,
            String currentEpUrl,
            String currentEpName,
            int currentEpIndex,
            int sourceLineSize) {
        if (targetEpisodes == null || targetEpisodes.isEmpty()) return -1;

        int curSeason = canonicalSeasonNumber(currentEpName);
        String url = currentEpUrl == null ? "" : currentEpUrl.trim();
        if (url.length() > 0) {
            boolean isHttpUrl =
                    url.regionMatches(true, 0, "http://", 0, 7)
                            || url.regionMatches(true, 0, "https://", 0, 8);
            int urlMatch = -1;
            int urlHits = 0;
            for (int i = 0; i < targetEpisodes.size(); i++) {
                EpisodeItem cand = targetEpisodes.get(i);
                if (!url.equals(cand.url)) continue;
                if (hasExplicitEpisodeConflict(currentEpName, cand.name)) continue;
                if (!isHttpUrl && curSeason != canonicalSeasonNumber(cand.name)) continue;
                urlMatch = i;
                urlHits++;
            }
            if (urlHits == 1) return urlMatch;
        }

        String normCurName = normalizeEpisodeTitle(currentEpName);
        if (normCurName.length() > 0) {
            int nameMatch = -1;
            int nameHits = 0;
            for (int i = 0; i < targetEpisodes.size(); i++) {
                if (normCurName.equals(normalizeEpisodeTitle(targetEpisodes.get(i).name))) {
                    nameMatch = i;
                    nameHits++;
                }
            }
            if (nameHits == 1) return nameMatch;
        }

        int curNum = canonicalEpisodeNumber(currentEpName);
        if (curNum > 0) {
            int numMatch = -1;
            int numHits = 0;
            for (int i = 0; i < targetEpisodes.size(); i++) {
                String candName = targetEpisodes.get(i).name;
                int candSeason = canonicalSeasonNumber(candName);
                if (curSeason != candSeason) {
                    continue;
                }
                if (canonicalEpisodeNumber(candName) == curNum) {
                    numMatch = i;
                    numHits++;
                }
            }
            if (numHits == 1) return numMatch;
        }

        if (sourceLineSize == 1 && targetEpisodes.size() == 1) {
            String targetName = targetEpisodes.get(0).name;
            int targetSeason = canonicalSeasonNumber(targetName);
            int targetNum = canonicalEpisodeNumber(targetName);
            boolean curSpecial = isSpecialOrPreviewEpisode(currentEpName);
            boolean targetSpecial = isSpecialOrPreviewEpisode(targetName);
            if (curSeason < 0
                    && targetSeason < 0
                    && curNum < 0
                    && targetNum < 0
                    && curSpecial == targetSpecial) {
                return 0;
            }
        }
        return -1;
    }

    static int resolveSavedLineIndex(
            List<PlayLine> playLines, LiteStore.HistoryEntry savedHist) {
        if (playLines == null || playLines.isEmpty() || savedHist == null) return 0;
        String savedFrom = savedHist.lineFrom == null ? "" : savedHist.lineFrom.trim();
        String savedName = savedHist.lineName == null ? "" : savedHist.lineName.trim();
        String savedUrl = savedHist.epUrl == null ? "" : savedHist.epUrl.trim();
        int savedIdx = savedHist.lineIndex;

        // 1. Persisted lineFrom code (most reliable, distinguishes same-display-name lines sharing a URL)
        if (savedFrom.length() > 0) {
            List<Integer> fromMatches = new ArrayList<Integer>();
            for (int n = 0; n < playLines.size(); n++) {
                if (savedFrom.equals(playLines.get(n).rawFrom)) {
                    fromMatches.add(Integer.valueOf(n));
                }
            }
            if (fromMatches.size() == 1) return fromMatches.get(0).intValue();
            if (fromMatches.size() > 1) {
                return disambiguateLineCandidates(
                        playLines, fromMatches, savedUrl, savedName, savedIdx);
            }
        }

        // 2. Episode URL match: unambiguous when only one line contains the saved epUrl;
        // when multiple lines share the same raw episode URL (legacy history without lineFrom),
        // disambiguate via saved lineName and saved lineIndex instead of always picking index 0.
        if (savedUrl.length() > 0) {
            List<Integer> urlMatches = new ArrayList<Integer>();
            for (int n = 0; n < playLines.size(); n++) {
                if (lineContainsEpisodeUrl(playLines.get(n), savedUrl)) {
                    urlMatches.add(Integer.valueOf(n));
                }
            }
            if (urlMatches.size() == 1) return urlMatches.get(0).intValue();
            if (urlMatches.size() > 1) {
                return disambiguateLineCandidates(
                        playLines, urlMatches, savedUrl, savedName, savedIdx);
            }
        }

        // 3. Fallback to saved lineName (matching rawFrom first, then display name)
        if (savedName.length() > 0) {
            List<Integer> rawFromHits = new ArrayList<Integer>();
            for (int n = 0; n < playLines.size(); n++) {
                PlayLine pl = playLines.get(n);
                if (pl.rawFrom.length() > 0 && savedName.equals(pl.rawFrom)) {
                    rawFromHits.add(Integer.valueOf(n));
                }
            }
            if (rawFromHits.size() == 1) return rawFromHits.get(0).intValue();
            if (rawFromHits.size() > 1) {
                return disambiguateLineCandidates(
                        playLines, rawFromHits, savedUrl, savedName, savedIdx);
            }
            List<Integer> nameHits = new ArrayList<Integer>();
            for (int n = 0; n < playLines.size(); n++) {
                if (savedName.equals(playLines.get(n).name)) {
                    nameHits.add(Integer.valueOf(n));
                }
            }
            if (nameHits.size() == 1) return nameHits.get(0).intValue();
            if (nameHits.size() > 1) {
                return disambiguateLineCandidates(
                        playLines, nameHits, savedUrl, savedName, savedIdx);
            }
        }
        return 0;
    }

    private static boolean lineContainsEpisodeUrl(PlayLine pl, String url) {
        if (pl == null || url == null || url.length() == 0) return false;
        for (int k = 0; k < pl.episodes.size(); k++) {
            if (url.equals(pl.episodes.get(k).url)) return true;
        }
        return false;
    }

    private static int disambiguateLineCandidates(
            List<PlayLine> playLines,
            List<Integer> candidates,
            String savedUrl,
            String savedName,
            int savedIdx) {
        List<Integer> pool = candidates;
        if (savedUrl.length() > 0) {
            List<Integer> withUrl = new ArrayList<Integer>();
            for (int i = 0; i < pool.size(); i++) {
                int idx = pool.get(i).intValue();
                if (lineContainsEpisodeUrl(playLines.get(idx), savedUrl)) {
                    withUrl.add(Integer.valueOf(idx));
                }
            }
            if (withUrl.size() == 1) return withUrl.get(0).intValue();
            if (!withUrl.isEmpty()) pool = withUrl;
        }
        if (savedName.length() > 0) {
            List<Integer> withName = new ArrayList<Integer>();
            for (int i = 0; i < pool.size(); i++) {
                int idx = pool.get(i).intValue();
                PlayLine pl = playLines.get(idx);
                if (savedName.equals(pl.name) || savedName.equals(pl.rawFrom)) {
                    withName.add(Integer.valueOf(idx));
                }
            }
            if (withName.size() == 1) return withName.get(0).intValue();
            if (!withName.isEmpty()) pool = withName;
        }
        if (savedIdx >= 0) {
            for (int i = 0; i < pool.size(); i++) {
                if (pool.get(i).intValue() == savedIdx) return savedIdx;
            }
        }
        return pool.get(0).intValue();
    }

    static EpisodeItem findSavedEpisodeInLine(
            List<EpisodeItem> episodes, LiteStore.HistoryEntry savedHist) {
        if (episodes == null || episodes.isEmpty() || savedHist == null) return null;
        String savedUrl = savedHist.epUrl == null ? "" : savedHist.epUrl.trim();
        String savedName = savedHist.epName == null ? "" : savedHist.epName.trim();
        int savedEpIdx = savedHist.epIndex;

        // 1. Exact episode URL match ALWAYS takes precedence over episode display name
        if (savedUrl.length() > 0) {
            List<EpisodeItem> urlHits = new ArrayList<EpisodeItem>();
            for (int i = 0; i < episodes.size(); i++) {
                EpisodeItem cand = episodes.get(i);
                if (savedUrl.equals(cand.url)) {
                    urlHits.add(cand);
                }
            }
            if (urlHits.size() == 1) return urlHits.get(0);
            if (urlHits.size() > 1) {
                for (int i = 0; i < urlHits.size(); i++) {
                    if (urlHits.get(i).originalIndex == savedEpIdx) return urlHits.get(i);
                }
                if (savedName.length() > 0) {
                    for (int i = 0; i < urlHits.size(); i++) {
                        if (savedName.equals(urlHits.get(i).name)) return urlHits.get(i);
                    }
                }
                return urlHits.get(0);
            }
        }

        // 2. Fallback to exact episode name only when saved epUrl was not found in this line
        if (savedName.length() > 0) {
            List<EpisodeItem> nameHits = new ArrayList<EpisodeItem>();
            for (int i = 0; i < episodes.size(); i++) {
                EpisodeItem cand = episodes.get(i);
                if (savedName.equals(cand.name)) {
                    nameHits.add(cand);
                }
            }
            if (nameHits.size() == 1) return nameHits.get(0);
            if (nameHits.size() > 1) {
                for (int i = 0; i < nameHits.size(); i++) {
                    if (nameHits.get(i).originalIndex == savedEpIdx) return nameHits.get(i);
                }
            }
        }
        return null;
    }

    private static String serializeLineEpisodes(List<EpisodeItem> episodes) {
        if (episodes == null || episodes.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < episodes.size(); i++) {
            if (i > 0) sb.append('#');
            EpisodeItem ep = episodes.get(i);
            sb.append(ep.name).append('$').append(ep.url);
        }
        return sb.toString();
    }

    public static String[][] orderedPlayLines(JSONObject video, String preferredLine) {
        List<PlayLine> playLines = extractPlayLines(video, preferredLine);
        String[] lines = new String[playLines.size()];
        String[] names = new String[playLines.size()];
        for (int i = 0; i < playLines.size(); i++) {
            PlayLine pl = playLines.get(i);
            lines[i] = serializeLineEpisodes(pl.episodes);
            names[i] = pl.name;
        }
        return new String[][] {lines, names};
    }

    @SuppressWarnings("deprecation")
    void showDetail(final JSONObject video) {
        final String vodName = video.optString("vod_name", "影片详情");
        base(vodName);
        inDetail = true;
        currentPageKind = "detail";
        currentDetail = video;

        final String vodId = video.optString("vod_id", "");
        final String vodPic = video.optString("vod_pic", "");
        final String vodRemarks = video.optString("vod_remarks", "");
        final String siteKey = selected != null ? selected.key : "";
        final String siteName = selected != null ? selected.name : "";
        final String siteApi = selected != null ? selected.api : "";
        final String cleanDesc =
                android.text.Html.fromHtml(video.optString("vod_content", "暂无简介"))
                        .toString()
                        .trim();
        status.setText(cleanDesc.length() > 0 ? cleanDesc : "暂无简介");
        status.setMaxLines(3);
        status.setEllipsize(TextUtils.TruncateAt.END);

        String preferredLine = getPreferences(0).getString("preferred_line", "");
        final List<PlayLine> playLines = extractPlayLines(video, preferredLine);
        final String[] names = new String[playLines.size()];
        for (int i = 0; i < playLines.size(); i++) {
            names[i] = playLines.get(i).name;
        }

        final boolean uniqueSite = isUniqueSiteKey(siteKey);
        final LiteStore.HistoryEntry savedHist =
                LiteStore.findHistory(this, siteKey, siteApi, vodId, uniqueSite);
        if (activeDetailLine < 0) {
            activeDetailLine = LiteActivity.resolveSavedLineIndex(playLines, savedHist);
        }
        if (activeDetailLine < 0 || activeDetailLine >= playLines.size()) activeDetailLine = 0;

        currentLineEpisodes =
                playLines.isEmpty()
                        ? new ArrayList<EpisodeItem>()
                        : new ArrayList<EpisodeItem>(playLines.get(activeDetailLine).episodes);

        LinearLayout heroRow = new LinearLayout(this);
        heroRow.setOrientation(
                isTvOrLandscape() ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        heroRow.setPadding(0, dp(4), 0, dp(8));

        if (vodPic.length() > 0) {
            FrameLayout posterBox = new FrameLayout(this);
            GradientDrawable pBg = new GradientDrawable();
            pBg.setColor(COLOR_CARD);
            pBg.setCornerRadius(dp(10));
            pBg.setStroke(dp(1), COLOR_BORDER);
            posterBox.setBackgroundDrawable(pBg);
            ImageView posterImg = new ImageView(this);
            posterImg.setScaleType(ImageView.ScaleType.CENTER_CROP);
            posterBox.addView(posterImg, new FrameLayout.LayoutParams(-1, -1));
            int pw = dp(136), ph = dp(188);
            LiteImageLoader.load(
                    this,
                    posterImg,
                    vodPic,
                    selected != null ? selected.headers : Collections.<String, String>emptyMap(),
                    pw,
                    ph);
            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(pw, ph);
            plp.setMargins(0, 0, dp(16), dp(8));
            heroRow.addView(posterBox, plp);
        }

        LinearLayout metaCol = new LinearLayout(this);
        metaCol.setOrientation(LinearLayout.VERTICAL);
        StringBuilder metaLine = new StringBuilder();
        appendMeta(metaLine, video.optString("vod_year", ""));
        appendMeta(metaLine, video.optString("vod_area", ""));
        appendMeta(metaLine, video.optString("type_name", video.optString("vod_class", "")));
        appendMeta(metaLine, vodRemarks);
        String activeLineName =
                (activeDetailLine >= 0 && activeDetailLine < names.length)
                        ? names[activeDetailLine]
                        : "";
        EpisodeItem metaTargetEp =
                currentLineEpisodes.isEmpty() ? null : currentLineEpisodes.get(0);
        if (metaTargetEp != null && savedHist != null) {
            EpisodeItem matchedMetaEp = findSavedEpisodeInLine(currentLineEpisodes, savedHist);
            if (matchedMetaEp != null) {
                metaTargetEp = matchedMetaEp;
            }
        }
        String heroSpec =
                LiteBadges.formatFromSources(
                        4,
                        activeLineName,
                        metaTargetEp == null ? "" : metaTargetEp.name,
                        metaTargetEp == null ? "" : metaTargetEp.url);
        if (heroSpec.length() == 0) {
            heroSpec = LiteBadges.formatFromSources(4, vodRemarks);
        }
        appendMeta(metaLine, heroSpec);
        if (metaLine.length() > 0) {
            TextView metaView = text(metaLine.toString(), 14);
            metaView.setTextColor(0xff64d2ff);
            metaView.setPadding(dp(4), dp(2), dp(4), dp(2));
            metaCol.addView(metaView);
        }
        String actor = video.optString("vod_actor", "").trim();
        String director = video.optString("vod_director", "").trim();
        if (actor.length() > 0 || director.length() > 0) {
            String credits =
                    (director.length() > 0 ? "导演：" + director + "   " : "")
                            + (actor.length() > 0 ? "主演：" + actor : "");
            TextView creditView = text(credits, 13);
            creditView.setTextColor(COLOR_MUTED);
            creditView.setMaxLines(2);
            creditView.setEllipsize(TextUtils.TruncateAt.END);
            creditView.setPadding(dp(4), dp(2), dp(4), dp(4));
            metaCol.addView(creditView);
        }

        List<View> detailActions = new ArrayList<View>();
        if (!currentLineEpisodes.isEmpty()) {
            EpisodeItem targetEp = currentLineEpisodes.get(0);
            String playLabel = "▶ 立即播放 · " + targetEp.name;
            EpisodeItem matchedResumeEp =
                    LiteActivity.findSavedEpisodeInLine(currentLineEpisodes, savedHist);
            if (matchedResumeEp != null) {
                targetEp = matchedResumeEp;
                playLabel =
                        "▶ 续播 · "
                                + matchedResumeEp.name
                                + (savedHist.positionMs > 0
                                        ? " (" + formatTime(savedHist.positionMs) + ")"
                                        : "");
            }
            final EpisodeItem resumeEp = targetEp;
            detailActions.add(
                    makeActionButton(
                            playLabel,
                            true,
                            new Runnable() {
                                public void run() {
                                    playingEpisodeIndex = resumeEp.originalIndex;
                                    play(resumeEp.url, resumeEp.name);
                                }
                            }));
        }
        final boolean isFav =
                LiteStore.isFavorite(this, siteKey, siteApi, vodId, uniqueSite);
        detailActions.add(
                makeActionButton(
                        isFav ? "★ 已收藏" : "♡ 加入收藏",
                        isFav,
                        new Runnable() {
                            public void run() {
                                LiteStore.FavoriteEntry entry = new LiteStore.FavoriteEntry();
                                entry.siteKey = siteKey;
                                entry.siteName = siteName;
                                entry.siteApi = siteApi;
                                entry.vodId = vodId;
                                entry.vodName = vodName;
                                entry.vodPic = vodPic;
                                entry.vodRemarks = vodRemarks;
                                boolean nowFav =
                                        LiteStore.toggleFavorite(
                                                LiteActivity.this, entry, uniqueSite);
                                recordFavoriteToggleTombstone(
                                        siteKey, siteApi, vodId, nowFav, uniqueSite);
                                scheduleAutoPush(true);
                                showDetail(video);
                            }
                        }));
        detailActions.add(
                makeActionButton(
                        episodeReversed ? "⇅ 倒序排列" : "⇅ 正序排列",
                        false,
                        new Runnable() {
                            public void run() {
                                episodeReversed = !episodeReversed;
                                activeEpisodeGroup = 0;
                                showDetail(video);
                            }
                        }));
        detailActions.add(
                makeActionButton(
                        "默认播放线路",
                        false,
                        new Runnable() {
                            public void run() {
                                String[] options = new String[playLines.size() + 1];
                                options[0] = "自动选择";
                                for (int i = 0; i < playLines.size(); i++) {
                                    options[i + 1] = formatPlayLineLabel(playLines, i);
                                }
                                new AlertDialog.Builder(LiteActivity.this)
                                        .setTitle("默认播放线路")
                                        .setItems(
                                                options,
                                                new DialogInterface.OnClickListener() {
                                                    public void onClick(
                                                            DialogInterface d, int which) {
                                                        String prefVal = "";
                                                        if (which > 0
                                                                && which <= playLines.size()) {
                                                            PlayLine chosen =
                                                                    playLines.get(which - 1);
                                                            prefVal =
                                                                    chosen.rawFrom.length() > 0
                                                                            ? chosen.rawFrom
                                                                            : chosen.name;
                                                        }
                                                        getPreferences(0)
                                                                .edit()
                                                                .putString(
                                                                        "preferred_line", prefVal)
                                                                .commit();
                                                        activeDetailLine = -1;
                                                        showDetail(video);
                                                    }
                                                })
                                        .show();
                            }
                        }));
        detailActions.add(
                makeActionButton(
                        "跨源换源",
                        false,
                        new Runnable() {
                            public void run() {
                                globalSearch(vodName);
                            }
                        }));
        addGridViews(metaCol, detailActions, isTvOrLandscape() ? 3 : 2, 44);
        heroRow.addView(metaCol, new LinearLayout.LayoutParams(-1, -2));
        page.addView(heroRow, new LinearLayout.LayoutParams(-1, -2));

        if (playLines.size() > 1) {
            addSectionHeader("播放线路（共 " + playLines.size() + " 条）");
            HorizontalScrollView lineScroll = new HorizontalScrollView(this);
            lineScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout lineRow = new LinearLayout(this);
            lineRow.setOrientation(LinearLayout.HORIZONTAL);
            lineScroll.addView(lineRow);
            page.addView(lineScroll);
            for (int i = 0; i < playLines.size(); i++) {
                final int lineIdx = i;
                PlayLine pl = playLines.get(i);
                int epCount = pl.episodes.size();
                String lineEpName = epCount > 0 ? pl.episodes.get(0).name : "";
                String lineEpUrl = epCount > 0 ? pl.episodes.get(0).url : "";
                String lineSpec = LiteBadges.formatFromSources(3, pl.name, lineEpName, lineEpUrl);
                String chipLabel =
                        formatPlayLineLabel(playLines, i)
                                + " ("
                                + epCount
                                + ")"
                                + (lineSpec.length() > 0 ? " · " + lineSpec : "");
                addInteractiveChip(
                        lineRow,
                        chipLabel,
                        i == activeDetailLine,
                        new Runnable() {
                            public void run() {
                                activeDetailLine = lineIdx;
                                activeEpisodeGroup = 0;
                                showDetail(video);
                            }
                        });
            }
        } else if (playLines.size() == 1) {
            addSectionHeader(playLines.get(0).name + "（共 " + currentLineEpisodes.size() + " 集）");
        } else {
            addSectionHeader("暂无可播选集");
        }

        List<EpisodeItem> ordered = new ArrayList<EpisodeItem>(currentLineEpisodes);
        if (episodeReversed) {
            Collections.reverse(ordered);
        }

        int totalEps = ordered.size();
        int groupCount =
                totalEps == 0
                        ? 0
                        : (totalEps + EPISODE_GROUP_SIZE - 1) / EPISODE_GROUP_SIZE;
        if (activeEpisodeGroup < 0 || activeEpisodeGroup >= groupCount) activeEpisodeGroup = 0;

        if (groupCount > 1) {
            HorizontalScrollView grpScroll = new HorizontalScrollView(this);
            grpScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout grpRow = new LinearLayout(this);
            grpRow.setOrientation(LinearLayout.HORIZONTAL);
            grpScroll.addView(grpRow);
            page.addView(grpScroll);
            for (int g = 0; g < groupCount; g++) {
                final int grpIdx = g;
                int start = g * EPISODE_GROUP_SIZE + 1;
                int end = Math.min(totalEps, (g + 1) * EPISODE_GROUP_SIZE);
                String rangeLabel = start + "-" + end + "集";
                addInteractiveChip(
                        grpRow,
                        rangeLabel,
                        g == activeEpisodeGroup,
                        new Runnable() {
                            public void run() {
                                activeEpisodeGroup = grpIdx;
                                showDetail(video);
                            }
                        });
            }
        }

        int startIdx = activeEpisodeGroup * EPISODE_GROUP_SIZE;
        int endIdx = Math.min(totalEps, startIdx + EPISODE_GROUP_SIZE);
        List<EpisodeItem> visibleSlice =
                totalEps > 0 ? ordered.subList(startIdx, endIdx) : Collections.<EpisodeItem>emptyList();
        EpisodeItem watchedEp = findSavedEpisodeInLine(currentLineEpisodes, savedHist);
        List<View> epButtons = new ArrayList<View>();
        for (int i = 0; i < visibleSlice.size(); i++) {
            final EpisodeItem ep = visibleSlice.get(i);
            boolean watched = watchedEp != null && ep.originalIndex == watchedEp.originalIndex;
            String btnText = (watched ? "▶ " : "") + ep.name;
            epButtons.add(
                    makeActionButton(
                            btnText,
                            watched,
                            new Runnable() {
                                public void run() {
                                    playingEpisodeIndex = ep.originalIndex;
                                    play(ep.url, ep.name);
                                }
                            }));
        }
        addGridViews(page, epButtons, episodeColumns(visibleSlice), 46);
    }

    static void appendMeta(StringBuilder sb, String value) {
        if (value == null) return;
        String t = value.trim();
        if (t.length() == 0) return;
        if (sb.length() > 0) sb.append(" · ");
        sb.append(t);
    }

    static int countEpisodes(String rawLine) {
        if (rawLine == null || rawLine.length() == 0) return 0;
        int n = 0;
        for (String entry : rawLine.split("#")) {
            if (entry.indexOf('$') >= 0) n++;
        }
        return n;
    }

    public static List<EpisodeItem> parseLineEpisodes(String rawLine) {
        return parseLineEpisodes(rawLine, 1);
    }

    public static List<EpisodeItem> parseLineEpisodes(String rawLine, int startingEpisodeNumber) {
        List<EpisodeItem> out = new ArrayList<EpisodeItem>();
        if (rawLine == null || rawLine.length() == 0) return out;
        int baseNumber = Math.max(1, startingEpisodeNumber);
        String[] entries = rawLine.split("#");
        for (int i = 0; i < entries.length; i++) {
            String entry = entries[i].trim();
            if (entry.length() == 0) continue;
            int sep = entry.indexOf('$');
            if (sep < 0) {
                if (entry.startsWith("http://") || entry.startsWith("https://")) {
                    out.add(
                            new EpisodeItem(
                                    "第" + (baseNumber + out.size()) + "集", entry, out.size()));
                }
                continue;
            }
            String name = entry.substring(0, sep).trim();
            String url = entry.substring(sep + 1).trim();
            int trailingDollar = url.indexOf('$');
            if (trailingDollar > 0) url = url.substring(0, trailingDollar).trim();
            if (url.length() > 0) {
                out.add(
                        new EpisodeItem(
                                name.length() > 0 ? name : ("第" + (baseNumber + out.size()) + "集"),
                                url,
                                out.size()));
            }
        }
        return out;
    }

    String resolveCurrentLineName(JSONObject detailObj, int lineIdx) {
        if (detailObj == null) return "";
        List<PlayLine> playLines =
                extractPlayLines(detailObj, getPreferences(0).getString("preferred_line", ""));
        return lineIdx >= 0 && lineIdx < playLines.size() ? playLines.get(lineIdx).name : "";
    }

    String resolveCurrentLineFrom(JSONObject detailObj, int lineIdx) {
        if (detailObj == null) return "";
        List<PlayLine> playLines =
                extractPlayLines(detailObj, getPreferences(0).getString("preferred_line", ""));
        return lineIdx >= 0 && lineIdx < playLines.size() ? playLines.get(lineIdx).rawFrom : "";
    }

    String resolveCurrentLineRoutingKey(JSONObject detailObj, int lineIdx) {
        if (detailObj == null) return "";
        List<PlayLine> playLines =
                extractPlayLines(detailObj, getPreferences(0).getString("preferred_line", ""));
        if (lineIdx < 0 || lineIdx >= playLines.size()) return "";
        PlayLine pl = playLines.get(lineIdx);
        if (pl.rawFrom != null && pl.rawFrom.length() > 0) {
            return pl.rawFrom + "\n" + pl.name;
        }
        return pl.name;
    }

    static boolean needsAsyncPlayResolve(String address, LiteCatalog.Site source) {
        if (address == null || address.trim().length() == 0) return true;
        if (source != null) {
            int kind = LiteSourceEngine.engineKind(source);
            if (kind == LiteSourceEngine.ENGINE_EMBY
                    || kind == LiteSourceEngine.ENGINE_CSP
                    || kind == LiteSourceEngine.ENGINE_T4
                    || kind == LiteSourceEngine.ENGINE_DECLARATIVE) {
                return true;
            }
            if (!source.webParses.isEmpty() && !LiteCatalog.isDirectStreamUrl(address)) {
                return true;
            }
        }
        if (LiteCatalog.isDirectStreamUrl(address)) return false;
        if (source == null) return false;
        if (source.api != null && source.api.startsWith(com.pilipala.emby.EmbyLibrary.PREFIX)) {
            return true;
        }
        return source.requiresParser
                || (source.playUrl != null && source.playUrl.trim().length() > 0)
                || !source.jsonParses.isEmpty();
    }

    void play(final String address, final String name) {
        play(address, name, 0);
    }

    void play(final String address, final String name, final int carryResumeMs) {
        final LiteCatalog.Site source = selected;
        final JSONObject detailSnap = currentDetail;
        final int lineIdxSnap = activeDetailLine;
        final String lineNameSnap = resolveCurrentLineName(detailSnap, lineIdxSnap);
        final String lineFromSnap = resolveCurrentLineFrom(detailSnap, lineIdxSnap);
        final String lineRoutingKeySnap = resolveCurrentLineRoutingKey(detailSnap, lineIdxSnap);
        final int epIdxSnap = playingEpisodeIndex;
        final List<EpisodeItem> episodesSnap = new ArrayList<EpisodeItem>(currentLineEpisodes);
        final int initialCarryMs = Math.max(0, carryResumeMs);

        if (source != null
                && source.api != null
                && source.api.startsWith(com.pilipala.emby.EmbyLibrary.PREFIX)) {
            base(name);
            inDetail = true;
            final int ticket = epoch;
            work(
                    new Job() {
                        public void run() throws Exception {
                            final com.pilipala.emby.EmbyLibrary library =
                                    com.pilipala.emby.EmbyAccounts.open(
                                            LiteActivity.this, source.api);
                            final JSONObject resolved = library.resolve(address, true);
                            final com.pilipala.emby.EmbyLibrary.Reporter reporter =
                                    library.track(resolved.getJSONObject("embySession"));
                            final String stream = resolved.getString("url");
                            final Map<String, String> headers = library.headersFor(stream);
                            ui.post(
                                    new Runnable() {
                                        public void run() {
                                            if (dead || ticket != epoch || selected != source) {
                                                reporter.stop(0);
                                                return;
                                            }
                                            PlaybackSession session =
                                                    PlaybackSession.forVod(
                                                            ++playbackSessionSeq,
                                                            stream,
                                                            address,
                                                            name,
                                                            headers,
                                                            source,
                                                            detailSnap,
                                                            lineNameSnap,
                                                            lineFromSnap,
                                                            lineIdxSnap,
                                                            epIdxSnap,
                                                            episodesSnap);
                                            session.carryResumeMs = initialCarryMs;
                                            playResolved(session, reporter);
                                        }
                                    });
                        }
                    });
            return;
        }

        if (!needsAsyncPlayResolve(address, source)) {
            Map<String, String> safeHeaders = LiteCatalog.safeSiteMediaHeaders(source, address);
            PlaybackSession session =
                    PlaybackSession.forVod(
                            ++playbackSessionSeq,
                            address,
                            address,
                            name,
                            safeHeaders,
                            source,
                            detailSnap,
                            lineNameSnap,
                            lineFromSnap,
                            lineIdxSnap,
                            epIdxSnap,
                            episodesSnap);
            session.carryResumeMs = initialCarryMs;
            playResolved(session, null);
            return;
        }

        final PlaybackSession pendingSession =
                PlaybackSession.forVod(
                        ++playbackSessionSeq,
                        "",
                        address,
                        name,
                        Collections.<String, String>emptyMap(),
                        source,
                        detailSnap,
                        lineNameSnap,
                        lineFromSnap,
                        lineIdxSnap,
                        epIdxSnap,
                        episodesSnap);
        pendingSession.carryResumeMs = initialCarryMs;
        openPlaybackShell(pendingSession, null, null);
        final int ticket = epoch;
        if (status != null) {
            status.setText("正在解析播放地址… 可按方向键切换线路或按返回键退出");
        }
        enableToolbarFocusAndSelect(true);
        activeWork =
                io.submit(
                        new Runnable() {
                            public void run() {
                                if (dead || ticket != epoch || activeSession != pendingSession) {
                                    return;
                                }
                                try {
                                    final LiteSourceEngine.PlayResolution pr =
                                            LiteSourceEngine.resolvePlay(
                                                    LiteActivity.this,
                                                    source,
                                                    lineRoutingKeySnap,
                                                    lineFromSnap,
                                                    address);
                                    final LiteCatalog.ResolvedPlay resolved =
                                            new LiteCatalog.ResolvedPlay(
                                                    pr.url, pr.headers, pr.mode, pr.parseName);
                                    ui.post(
                                            new Runnable() {
                                                public void run() {
                                                    if (dead
                                                            || ticket != epoch
                                                            || activeSession != pendingSession) {
                                                        return;
                                                    }
                                                    pendingResolvedPlay = resolved;
                                                    pendingDanmakuUrl = pr.danmakuUrl;
                                                    pendingSubtitleUrl = pr.subtitleUrl;
                                                    if (status != null) {
                                                        status.setText("解析完成，正在准备播放…");
                                                    }
                                                    if (activeSurfaceHolder != null
                                                            && player == null) {
                                                        startPlayerOnSurface(
                                                                pendingSession,
                                                                resolved,
                                                                activeSurfaceHolder,
                                                                ticket);
                                                    }
                                                }
                                            });
                                } catch (final Throwable ex) {
                                    final String errMsg =
                                            ex.getMessage() != null && ex.getMessage().trim().length() > 0
                                                    ? ex.getMessage().trim()
                                                    : "解析接口请求超时或返回无效内容";
                                    ui.post(
                                            new Runnable() {
                                                public void run() {
                                                    if (dead
                                                            || ticket != epoch
                                                            || activeSession != pendingSession) {
                                                        return;
                                                    }
                                                    if (tryAutoRecoverPlayback(
                                                            pendingSession, errMsg)) {
                                                        return;
                                                    }
                                                    ready = false;
                                                    playbackFailed = true;
                                                    setOsdVisibility(View.VISIBLE);
                                                    enableToolbarFocusAndSelect(true);
                                                    if (status != null) {
                                                        status.setText(
                                                                errMsg + " · 可按方向键换线路/换源搜/重试或按返回键退出");
                                                    }
                                                }
                                            });
                                }
                            }
                        });
    }

    void rebuildPlaybackSession(PlaybackSession session) {
        if (session == null) return;
        if (session.kind == PlaybackSession.KIND_LIVE && session.liveGroup != null) {
            playLiveChannel(
                    session.liveGroup,
                    session.liveChannelIndex,
                    session.liveUrlIndex,
                    session.liveSourceHeaders);
            return;
        }
        if (session.kind == PlaybackSession.KIND_CAST) {
            playCastStream(session.streamUrl, session.displayTitle, session.headers);
            return;
        }
        if (session.embySource || session.streamUrl.length() == 0) {
            play(session.epUrl, session.epName, ready ? 0 : session.carryResumeMs);
            return;
        }
        if (pendingResolvedPlay != null && session == activeSession) {
            PlaybackSession rebuilt =
                    new PlaybackSession(
                            session.kind,
                            ++playbackSessionSeq,
                            pendingResolvedPlay.url,
                            session.playbackIdentity,
                            session.displayTitle,
                            pendingResolvedPlay.headers,
                            session.siteKey,
                            session.siteName,
                            session.siteApi,
                            session.vodId,
                            session.vodName,
                            session.vodPic,
                            session.lineName,
                            session.lineFrom,
                            session.lineIndex,
                            session.epName,
                            session.epUrl,
                            session.epIndex,
                            session.lineEpisodes,
                            session.embySource,
                            session.liveGroup,
                            session.liveSourceIndex,
                            session.liveGroupIndex,
                            session.liveChannelIndex,
                            session.liveUrlIndex,
                            session.liveSourceHeaders);
            rebuilt.carryResumeMs = ready ? 0 : session.carryResumeMs;
            playResolved(rebuilt, null);
            return;
        }
        PlaybackSession rebuilt =
                new PlaybackSession(
                        session.kind,
                        ++playbackSessionSeq,
                        session.streamUrl,
                        session.playbackIdentity,
                        session.displayTitle,
                        session.headers,
                        session.siteKey,
                        session.siteName,
                        session.siteApi,
                        session.vodId,
                        session.vodName,
                        session.vodPic,
                        session.lineName,
                        session.lineFrom,
                        session.lineIndex,
                        session.epName,
                        session.epUrl,
                        session.epIndex,
                        session.lineEpisodes,
                        session.embySource,
                        session.liveGroup,
                        session.liveSourceIndex,
                        session.liveGroupIndex,
                        session.liveChannelIndex,
                        session.liveUrlIndex,
                        session.liveSourceHeaders);
        rebuilt.carryResumeMs = ready ? 0 : session.carryResumeMs;
        playResolved(rebuilt, null);
    }

    void playResolved(
            final PlaybackSession session, com.pilipala.emby.EmbyLibrary.Reporter reporter) {
        if (session == null) return;
        LiteCatalog.ResolvedPlay immediate =
                new LiteCatalog.ResolvedPlay(
                        session.streamUrl, session.headers, "direct", "");
        openPlaybackShell(session, reporter, immediate);
    }

    void openPlaybackShell(
            final PlaybackSession session,
            com.pilipala.emby.EmbyLibrary.Reporter reporter,
            final LiteCatalog.ResolvedPlay initialPlay) {
        if (session == null) return;
        base(session.displayTitle);
        activeSession = session;
        lastSuspendedSession = null;
        pendingResolvedPlay = initialPlay;
        activeSurfaceHolder = null;
        embyReporter = reporter;
        playbackTitle = session.displayTitle;
        playbackAddress = session.playbackIdentity;
        inPlayback = true;
        inCastPlayback = session.kind == PlaybackSession.KIND_CAST;
        playbackFailed = false;
        if (session.kind == PlaybackSession.KIND_LIVE) {
            playingLiveGroup = session.liveGroup;
            lastLiveSourceIndex = session.liveSourceIndex;
            lastLiveGroupIndex = session.liveGroupIndex;
            playingLiveChannelIndex = session.liveChannelIndex;
            playingLiveUrlIndex = session.liveUrlIndex;
            playingLiveSourceHeaders = session.liveSourceHeaders;
        } else {
            playingLiveGroup = null;
            playingLiveChannelIndex = -1;
            playingLiveUrlIndex = 0;
            playingLiveSourceHeaders = Collections.emptyMap();
        }
        videoWidth = 0;
        videoHeight = 0;
        final int id = epoch;
        final String name = session.displayTitle;

        playback = new FrameLayout(this);
        playback.setBackgroundColor(0xff000000);
        setContentView(playback);

        activeSubtitleEngine = null;
        introSkippedForSession = false;
        outroSkippedForSession = false;
        autoProxyRetried = false;

        surface = new SurfaceView(this);
        surface.setFocusable(false);
        playback.addView(surface, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));

        // Lightweight Canvas Danmaku overlay
        playerDanmakuView = new LiteDanmakuView(this);
        playerDanmakuView.setFocusable(false);
        playerDanmakuView.setDanmakuEnabled(danmakuEnabled);
        playback.addView(playerDanmakuView, new FrameLayout.LayoutParams(-1, -1));

        // Pure-Java Subtitle overlay
        playerSubtitleView = new TextView(this);
        playerSubtitleView.setGravity(Gravity.CENTER_HORIZONTAL);
        playerSubtitleView.setTextColor(0xFFFDFEFE);
        playerSubtitleView.setTextSize(20f);
        playerSubtitleView.setTypeface(Typeface.DEFAULT_BOLD);
        playerSubtitleView.setShadowLayer(dp(4), 0f, dp(2), 0xEE000000);
        playerSubtitleView.setPadding(dp(32), dp(4), dp(32), dp(4));
        playerSubtitleView.setVisibility(View.GONE);
        FrameLayout.LayoutParams subLp =
                new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        subLp.bottomMargin = dp(hudStyle == 0 ? 226 : 138);
        playback.addView(playerSubtitleView, subLp);

        String primaryTitle =
                session.kind == PlaybackSession.KIND_VOD && session.vodName.length() > 0
                        ? session.vodName
                        : name;
        String detailRouteSubline = "";
        if (session.kind == PlaybackSession.KIND_VOD) {
            StringBuilder sb = new StringBuilder();
            if (session.lineName.length() > 0) sb.append(session.lineName);
            if (name.length() > 0 && !name.equals(primaryTitle)) {
                if (sb.length() > 0) sb.append(" · ");
                sb.append(name);
            }
            detailRouteSubline = sb.toString();
        } else if (session.kind == PlaybackSession.KIND_LIVE && session.liveGroup != null) {
            LiteCatalog.LiveChannel liveCh =
                    session.liveChannelIndex >= 0
                                    && session.liveChannelIndex < session.liveGroup.channels.size()
                            ? session.liveGroup.channels.get(session.liveChannelIndex)
                            : null;
            if (liveCh != null) {
                detailRouteSubline =
                        liveEpg.formatCurrentAndNext(
                                liveCh.name, liveCh.tvgId, System.currentTimeMillis());
            }
        }

        playerBadgeView = new LiteSpecBadgeView(this);
        playerBadgeView.updateFromMedia(
                0,
                0,
                primaryTitle + " " + detailRouteSubline,
                session.lineName,
                session.streamUrl,
                getPreferences(0).getBoolean("experimental_decoder", false) ? "IJK 软解" : "系统硬解",
                session.kind == PlaybackSession.KIND_LIVE);

        // Top Bar
        playerTopBar = new LinearLayout(this);
        playerTopBar.setOrientation(LinearLayout.HORIZONTAL);
        playerTopBar.setGravity(Gravity.CENTER_VERTICAL);
        playerTopBar.setPadding(dp(18), dp(10), dp(22), dp(14));
        GradientDrawable topScrim =
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {0xD8060A12, 0x88060A12, 0x00060A12});
        playerTopBar.setBackgroundDrawable(topScrim);

        TextView backBtn = text("← 返回", 15);
        backBtn.setTextColor(0xE8F1F5F9);
        backBtn.setShadowLayer(dp(3), 0f, dp(1), 0xCC000000);
        backBtn.setClickable(true);
        backBtn.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        onBackPressed();
                    }
                });
        playerTopBar.addView(backBtn, new LinearLayout.LayoutParams(-2, -2));

        if (hudStyle == 1) {
            // Style 1: Clean Title + Resolution Subline + Frameless Cinema Badges at Top-Left
            LinearLayout topTitleCol = new LinearLayout(this);
            topTitleCol.setOrientation(LinearLayout.VERTICAL);
            topTitleCol.setPadding(dp(14), 0, dp(12), 0);

            playerTitleView = text(primaryTitle, 22);
            playerTitleView.setTypeface(Typeface.create(Typeface.SERIF, Typeface.BOLD));
            playerTitleView.setTextColor(0xFFFFFFFF);
            playerTitleView.setSingleLine(true);
            playerTitleView.setEllipsize(TextUtils.TruncateAt.END);
            playerTitleView.setShadowLayer(dp(5), 0f, dp(2), 0xDD000000);
            topTitleCol.addView(playerTitleView);

            playerSublineView =
                    text(
                            detailRouteSubline.length() > 0 ? detailRouteSubline : "正在探测视频规格…",
                            12);
            playerSublineView.setTextColor(0xC8CBD5E1);
            playerSublineView.setSingleLine(true);
            playerSublineView.setEllipsize(TextUtils.TruncateAt.END);
            playerSublineView.setPadding(0, dp(1), 0, dp(2));
            topTitleCol.addView(playerSublineView);

            topTitleCol.addView(playerBadgeView, new LinearLayout.LayoutParams(-1, dp(26)));
            playerTopBar.addView(topTitleCol, new LinearLayout.LayoutParams(0, -2, 1));
            playback.addView(playerTopBar, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));
        } else {
            // Style 0: Minimal Top Bar + Stacked Lifted Artistic Title & Full-Width Route Name in Bottom Cinema Scrim
            playerEpgView =
                    text(
                            session.kind == PlaybackSession.KIND_LIVE
                                    ? "按菜单 / 左键呼出透明频道栏 · 上下键换台"
                                    : (session.siteName.length() > 0 ? session.siteName : ""),
                            13);
            playerEpgView.setTextColor(0xC8CBD5E1);
            playerEpgView.setGravity(Gravity.RIGHT);
            playerEpgView.setSingleLine(true);
            playerEpgView.setEllipsize(TextUtils.TruncateAt.END);
            playerTopBar.addView(playerEpgView, new LinearLayout.LayoutParams(0, -2, 1));
            playback.addView(playerTopBar, new FrameLayout.LayoutParams(-1, dp(52), Gravity.TOP));
        }

        // Bottom Panel
        playerBottomPanel = new LinearLayout(this);
        playerBottomPanel.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable botScrim =
                new GradientDrawable(
                        GradientDrawable.Orientation.BOTTOM_TOP,
                        new int[] {0xE8060A12, 0xCC060A12, 0x80060A12, 0x00060A12});
        playerBottomPanel.setBackgroundDrawable(botScrim);
        playerBottomPanel.setPadding(dp(22), dp(26), dp(22), dp(14));

        if (hudStyle == 0) {
            // Lifted Artistic Title stacked above full-width multi-line route filename + cinema badges
            playerTitleView = text(primaryTitle, 25);
            playerTitleView.setTypeface(Typeface.create(Typeface.SERIF, Typeface.BOLD));
            playerTitleView.setTextColor(0xFFFFFFFF);
            playerTitleView.setSingleLine(true);
            playerTitleView.setEllipsize(TextUtils.TruncateAt.END);
            playerTitleView.setShadowLayer(dp(6), 0f, dp(2), 0xEE000000);
            playerTitleView.setPadding(0, 0, 0, dp(4));
            playerBottomPanel.addView(playerTitleView, new LinearLayout.LayoutParams(-1, -2));

            playerSublineView = text(detailRouteSubline, 13);
            playerSublineView.setTextColor(0xD8CBD5E1);
            playerSublineView.setSingleLine(false);
            playerSublineView.setMaxLines(2);
            playerSublineView.setEllipsize(TextUtils.TruncateAt.END);
            playerSublineView.setShadowLayer(dp(3), 0f, dp(1), 0xCC000000);
            playerSublineView.setPadding(0, 0, 0, dp(4));
            playerSublineView.setVisibility(
                    detailRouteSubline.length() > 0 ? View.VISIBLE : View.GONE);
            playerBottomPanel.addView(playerSublineView, new LinearLayout.LayoutParams(-1, -2));

            LinearLayout.LayoutParams badgeLp = new LinearLayout.LayoutParams(-1, dp(26));
            badgeLp.bottomMargin = dp(4);
            playerBottomPanel.addView(playerBadgeView, badgeLp);
        }

        LinearLayout progressRow = new LinearLayout(this);
        progressRow.setOrientation(LinearLayout.HORIZONTAL);
        progressRow.setGravity(Gravity.CENTER_VERTICAL);
        timeline = new SeekBar(this);
        timeline.setFocusable(false);
        clockView = text("00:00 / 00:00", 13);
        progressRow.addView(timeline, new LinearLayout.LayoutParams(0, -2, 1));
        progressRow.addView(clockView, new LinearLayout.LayoutParams(-2, -2));
        playerBottomPanel.addView(progressRow, new LinearLayout.LayoutParams(-1, -2));

        timeline.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                        if (fromUser && clockView != null && player != null)
                            clockView.setText(
                                    formatTime(progress)
                                            + " / "
                                            + formatTime(player.getDuration()));
                    }

                    public void onStartTrackingTouch(SeekBar s) {
                        sliderSeeking = true;
                        scheduleOsdHide();
                    }

                    public void onStopTrackingTouch(SeekBar s) {
                        int target = s.getProgress();
                        sliderSeeking = false;
                        scheduleOsdHide();
                        if (player != null && ready) {
                            lastUserSeekMs = target;
                            lastUserSeekAt = SystemClock.uptimeMillis();
                            try {
                                player.seekTo(target);
                            } catch (Exception ignored) {
                            }
                        }
                    }
                });

        HorizontalScrollView controlScroll = new HorizontalScrollView(this);
        controlScroll.setHorizontalScrollBarEnabled(false);
        controlScroll.setFocusable(false);
        playerControlRow = new LinearLayout(this);
        playerControlRow.setOrientation(LinearLayout.HORIZONTAL);
        playerControlRow.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
        playerControlRow.setPadding(0, dp(4), 0, dp(2));
        buildPlayerControlButtons(session);
        controlScroll.addView(playerControlRow, new FrameLayout.LayoutParams(-2, -2));
        playerBottomPanel.addView(controlScroll, new LinearLayout.LayoutParams(-1, -2));

        status = text("正在准备播放… 可按上下/菜单键打开工具栏换线，或按返回键退出", 13);
        status.setTextColor(COLOR_MUTED);
        playerBottomPanel.addView(status, new LinearLayout.LayoutParams(-1, -2));
        playback.addView(playerBottomPanel, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));

        // Zero-Box Transparent Left Live Channel Drawer (for Live TV playback)
        liveDrawer =
                new LiteLiveDrawer(
                        this,
                        new LiteLiveDrawer.Listener() {
                            @Override
                            public void onChannelPicked(
                                    int groupIndex,
                                    int channelIndex,
                                    LiteCatalog.LiveChannel channel) {
                                if (groupIndex >= 0 && groupIndex < lastLoadedLiveGroups.size()) {
                                    lastLiveGroupIndex = groupIndex;
                                    lastLiveFocusChannelIndex = channelIndex;
                                    playLiveChannel(
                                            lastLoadedLiveGroups.get(groupIndex),
                                            channelIndex,
                                            0,
                                            playingLiveSourceHeaders);
                                }
                            }

                            @Override
                            public void onDismiss() {
                                scheduleOsdHide();
                            }
                        });
        playback.addView(liveDrawer, new FrameLayout.LayoutParams(-1, -1));

        bindTouchSeekGesture(playerTopBar, playerBottomPanel);
        surface.getHolder()
                .addCallback(
                        new SurfaceHolder.Callback() {
                            public void surfaceCreated(SurfaceHolder holder) {
                                if (id != epoch || dead || session != activeSession) return;
                                activeSurfaceHolder = holder;
                                if (pendingResolvedPlay != null && player == null) {
                                    startPlayerOnSurface(session, pendingResolvedPlay, holder, id);
                                }
                            }

                            public void surfaceChanged(
                                    SurfaceHolder h, int f, int w, int height) {}

                            public void surfaceDestroyed(SurfaceHolder h) {
                                if (activeSurfaceHolder == h) activeSurfaceHolder = null;
                                if (id == epoch && session == activeSession) release();
                            }
                        });
    }

    void startPlayerOnSurface(
            final PlaybackSession session,
            final LiteCatalog.ResolvedPlay resolved,
            final SurfaceHolder holder,
            final int id) {
        if (dead || id != epoch || session != activeSession || resolved == null || holder == null) {
            return;
        }
        final String address = resolved.url;
        final String identity = session.playbackIdentity;
        final Map<String, String> headers = resolved.headers;
        cancelSlowPrepareTimer();
        try {
            if (!LiteSourceEngine.isNonHttpMediaScheme(address)) {
                LiteCatalog.http(address);
            }
            boolean useCandidate = getPreferences(0).getBoolean("experimental_decoder", false);
            int proxyMode = getPreferences(0).getInt("proxy_mode", LiteMediaProxy.MODE_AUTO);
            if (autoProxyRetried) {
                proxyMode = LiteMediaProxy.MODE_ALWAYS;
            }
            player = PlayerFactory.create(useCandidate);
            final LitePlayer expected = player;
            boolean isIjk = expected.name().contains("IJK");
            final String streamUrl =
                    LiteMediaProxy.wrapIfNeeded(address, headers, proxyMode, isIjk);
            Map<String, String> openHeaders =
                    streamUrl.startsWith("http://127.0.0.1:")
                            ? Collections.<String, String>emptyMap()
                            : headers;
            player.open(
                    LiteActivity.this,
                    streamUrl,
                    openHeaders,
                    holder,
                    new LitePlayer.Listener() {
                        public void prepared() {
                            if (dead
                                    || id != epoch
                                    || session != activeSession
                                    || expected != player) {
                                return;
                            }
                            cancelSlowPrepareTimer();
                            ready = true;
                            playbackFailed = false;
                            autoRecoveryHops = 0;
                            if (session.kind == PlaybackSession.KIND_VOD) {
                                int resumeMs =
                                        session.carryResumeMs > 0
                                                ? session.carryResumeMs
                                                : findSavedResumeMs(session, identity);
                                int duration = expected.getDuration();
                                LiteSkipStore.Rule skipRule =
                                        LiteSkipStore.getRule(
                                                LiteActivity.this,
                                                session.siteKey,
                                                session.vodId);
                                if (!introSkippedForSession
                                        && LiteSkipStore.shouldSkipIntro(
                                                skipRule, resumeMs, duration)) {
                                    resumeMs = skipRule.introMs;
                                    introSkippedForSession = true;
                                }
                                if (resumeMs > 0
                                        && duration > 0
                                        && resumeMs < duration - 2000) {
                                    expected.seekTo(resumeMs);
                                }
                            }
                            if (playbackSpeed != 1.0f && expected.supportsSpeed()) {
                                expected.setSpeed(playbackSpeed);
                            }
                            if (pendingDanmakuUrl != null && pendingDanmakuUrl.length() > 0) {
                                String dm = pendingDanmakuUrl;
                                pendingDanmakuUrl = "";
                                loadDanmakuAsync(dm, headers);
                            }
                            if (pendingSubtitleUrl != null && pendingSubtitleUrl.length() > 0) {
                                String sub = pendingSubtitleUrl;
                                pendingSubtitleUrl = "";
                                loadSubtitleAsync(sub, headers);
                            }
                            refreshPlayerBadges(expected.name());
                            expected.start();
                            updateKeepScreenOn(true);
                            updatePauseResumeLabel();
                            status.setText(
                                    expected.name()
                                            + (autoProxyRetried ? " (代理兜底)" : "")
                                            + " · 确认键暂停/播放 · 左右键快进快退 · 上下/菜单键呼出工具栏");
                            ui.removeCallbacks(clockTick);
                            ui.post(clockTick);
                            scheduleOsdHide();
                        }

                        public void error(int what, int extra) {
                            if (dead
                                    || id != epoch
                                    || session != activeSession
                                    || expected != player) {
                                return;
                            }
                            cancelSlowPrepareTimer();
                            ready = false;
                            updateKeepScreenOn(false);
                            stopEmbySession();
                            // Recovery Step 1: auto-retry once through LiteMediaProxy MODE_ALWAYS if direct failed
                            if (!autoProxyRetried
                                    && !streamUrl.startsWith("http://127.0.0.1:")
                                    && !LiteSourceEngine.isNonHttpMediaScheme(address)) {
                                autoProxyRetried = true;
                                releasePlayerInstanceOnly(false);
                                if (status != null) {
                                    status.setText("直连播放失败，正在自动切换本地代理重试…");
                                }
                                if (activeSurfaceHolder != null) {
                                    startPlayerOnSurface(session, resolved, activeSurfaceHolder, id);
                                    return;
                                }
                            }
                            // Recovery Step 2: smart 3-hop sibling line / multi-source auto-hop
                            if (tryAutoRecoverPlayback(
                                    session,
                                    expected.name() + "播放失败(" + what + "/" + extra + ")")) {
                                return;
                            }
                            playbackFailed = true;
                            setOsdVisibility(View.VISIBLE);
                            enableToolbarFocusAndSelect(true);
                            status.setText(
                                    expected.name()
                                            + "无法播放（"
                                            + what
                                            + "/"
                                            + extra
                                            + "），可按方向键切换线路/全站换源/重试或按返回键退出。");
                        }

                        public void size(final int w, final int h) {
                            ui.post(
                                    new Runnable() {
                                        public void run() {
                                            if (dead
                                                    || id != epoch
                                                    || session != activeSession
                                                    || expected != player
                                                    || w <= 0
                                                    || h <= 0) return;
                                            videoWidth = w;
                                            videoHeight = h;
                                            applyVideoSize();
                                            refreshPlayerBadges(expected.name());
                                            if (hudStyle == 1 && playerSublineView != null) {
                                                String resTag =
                                                        w >= 3600 || h >= 2000
                                                                ? " · 4K"
                                                                : (w >= 1800 || h >= 1000
                                                                        ? " · 1080P"
                                                                        : (w >= 1200 || h >= 700
                                                                                ? " · 720P"
                                                                                : ""));
                                                playerSublineView.setText(w + "×" + h + resTag);
                                            }
                                        }
                                    });
                        }

                        public void completed() {
                            if (dead
                                    || id != epoch
                                    || session != activeSession
                                    || expected != player) {
                                return;
                            }
                            cancelSlowPrepareTimer();
                            updateKeepScreenOn(false);
                            stopEmbySession();
                            if (shouldAutoAdvanceNextEpisode(session)) {
                                if (playNextEpisodeFromSession(session)) {
                                    return;
                                }
                            }
                            setOsdVisibility(View.VISIBLE);
                            enableToolbarFocusAndSelect(session.kind != PlaybackSession.KIND_VOD);
                            if (session.kind == PlaybackSession.KIND_LIVE) {
                                status.setText("当前直播流已结束，可切换线路/频道或按返回键回到频道列表。");
                            } else if (session.kind == PlaybackSession.KIND_CAST) {
                                status.setText("投屏播放结束 · 按返回键回到投屏页");
                            } else {
                                status.setText("播放结束 · 返回选集");
                            }
                        }
                    });
            final Runnable slowPrepareTask =
                    new Runnable() {
                        public void run() {
                            if (pendingSlowPrepareTask == this) {
                                pendingSlowPrepareTask = null;
                            } else {
                                return;
                            }
                            if (!dead
                                    && id == epoch
                                    && session == activeSession
                                    && player == expected
                                    && !ready
                                    && !playbackFailed) {
                                setOsdVisibility(View.VISIBLE);
                                enableToolbarFocusAndSelect(true);
                                status.setText(
                                        "播放准备较慢，可按方向键与确认键切换线路/重试，或按返回选择其他资源。");
                            }
                        }
                    };
            pendingSlowPrepareTask = slowPrepareTask;
            ui.postDelayed(slowPrepareTask, 15000);
        } catch (Exception failure) {
            cancelSlowPrepareTimer();
            ready = false;
            playbackFailed = true;
            stopEmbySession();
            releasePlayerInstanceOnly(false);
            setOsdVisibility(View.VISIBLE);
            enableToolbarFocusAndSelect(true);
            status.setText("无法打开播放地址，可切换线路/重试或按返回选择其他资源。");
        } catch (LinkageError unavailable) {
            cancelSlowPrepareTimer();
            ready = false;
            playbackFailed = true;
            stopEmbySession();
            releasePlayerInstanceOnly(false);
            setOsdVisibility(View.VISIBLE);
            enableToolbarFocusAndSelect(true);
            status.setText("此设备无法加载实验解码器，请使用系统解码。");
        }
    }

    void buildPlayerControlButtons(final PlaybackSession session) {
        playerControlRow.removeAllViews();
        switchLineBtnView = null;
        retryBtnView = null;
        pauseResumeBtnView =
                addPlayerToolbarButton(
                        "暂停/播放",
                        new Runnable() {
                            public void run() {
                                togglePlayPause();
                            }
                        });
        if (session.kind == PlaybackSession.KIND_LIVE
                && session.liveGroup != null
                && !session.liveGroup.channels.isEmpty()) {
            addPlayerToolbarButton(
                    "频道列表",
                    new Runnable() {
                        public void run() {
                            openLiveQuickDrawer();
                        }
                    });
            addPlayerToolbarButton(
                    "上一台",
                    new Runnable() {
                        public void run() {
                            playLiveChannel(
                                    session.liveGroup,
                                    session.liveChannelIndex - 1,
                                    0,
                                    session.liveSourceHeaders);
                        }
                    });
            addPlayerToolbarButton(
                    "下一台",
                    new Runnable() {
                        public void run() {
                            playLiveChannel(
                                    session.liveGroup,
                                    session.liveChannelIndex + 1,
                                    0,
                                    session.liveSourceHeaders);
                        }
                    });
            final LiteCatalog.LiveChannel ch =
                    session.liveGroup.channels.get(session.liveChannelIndex);
            if (ch.urls.size() > 1) {
                switchLineBtnView =
                        addPlayerToolbarButton(
                                "换源 (" + (session.liveUrlIndex + 1) + "/" + ch.urls.size() + ")",
                                new Runnable() {
                                    public void run() {
                                        playLiveChannel(
                                                session.liveGroup,
                                                session.liveChannelIndex,
                                                session.liveUrlIndex + 1,
                                                session.liveSourceHeaders);
                                    }
                                });
            }
        } else if (session.kind == PlaybackSession.KIND_VOD
                && currentDetail != null
                && !currentLineEpisodes.isEmpty()) {
            if (shouldAutoAdvanceNextEpisode(session)) {
                addPlayerToolbarButton(
                        "下一集",
                        new Runnable() {
                            public void run() {
                                playNextEpisodeFromSession(session);
                            }
                        });
            }
            addPlayerToolbarButton(
                    "选集",
                    new Runnable() {
                        public void run() {
                            showInPlayerEpisodeDialog();
                        }
                    });
            final List<PlayLine> playLines =
                    extractPlayLines(
                            currentDetail, getPreferences(0).getString("preferred_line", ""));
            if (playLines.size() > 1) {
                switchLineBtnView =
                        addPlayerToolbarButton(
                                "换线路",
                                new Runnable() {
                                    public void run() {
                                        showInPlayerLineDialog(playLines);
                                    }
                                });
            }
            if (session.vodName.length() > 0) {
                addPlayerToolbarButton(
                        "换源搜",
                        new Runnable() {
                            public void run() {
                                saveResume();
                                release();
                                inPlayback = false;
                                globalSearch(session.vodName);
                            }
                        });
            }
        }
        speedBtnView =
                addPlayerToolbarButton(
                        "倍速：" + String.format(Locale.US, "%.2gx", playbackSpeed),
                        new Runnable() {
                            public void run() {
                                cyclePlaybackSpeed();
                            }
                        });
        if (session.kind == PlaybackSession.KIND_VOD) {
            LiteSkipStore.Rule r =
                    LiteSkipStore.getRule(this, session.siteKey, session.vodId);
            skipBtnView =
                    addPlayerToolbarButton(
                            "片头/尾"
                                    + (r.introMs > 0 || r.outroMs > 0 ? "✓" : ""),
                            new Runnable() {
                                public void run() {
                                    showSkipSettingsDialog(session);
                                }
                            });
            subtitleBtnView =
                    addPlayerToolbarButton(
                            "字幕：" + (subtitleEnabled ? "开" : "关"),
                            new Runnable() {
                                public void run() {
                                    subtitleEnabled = !subtitleEnabled;
                                    getPreferences(0)
                                            .edit()
                                            .putBoolean("subtitle_enabled", subtitleEnabled)
                                            .commit();
                                    if (subtitleBtnView != null) {
                                        subtitleBtnView.setText(
                                                "字幕：" + (subtitleEnabled ? "开" : "关"));
                                    }
                                    if (!subtitleEnabled && playerSubtitleView != null) {
                                        playerSubtitleView.setVisibility(View.GONE);
                                    }
                                }
                            });
            danmakuBtnView =
                    addPlayerToolbarButton(
                            "弹幕：" + (danmakuEnabled ? "开" : "关"),
                            new Runnable() {
                                public void run() {
                                    danmakuEnabled = !danmakuEnabled;
                                    getPreferences(0)
                                            .edit()
                                            .putBoolean("danmaku_enabled", danmakuEnabled)
                                            .commit();
                                    if (danmakuBtnView != null) {
                                        danmakuBtnView.setText(
                                                "弹幕：" + (danmakuEnabled ? "开" : "关"));
                                    }
                                    if (playerDanmakuView != null) {
                                        playerDanmakuView.setDanmakuEnabled(danmakuEnabled);
                                    }
                                }
                            });
        }
        addPlayerToolbarButton(
                hudStyle == 0 ? "HUD:影院" : "HUD:经典",
                new Runnable() {
                    public void run() {
                        hudStyle = (hudStyle + 1) % 2;
                        getPreferences(0).edit().putInt("hud_style", hudStyle).commit();
                        int curPos = 0;
                        try {
                            if (player != null && ready) curPos = player.getCurrentPosition();
                        } catch (Exception ignored) {
                        }
                        if (curPos > 0) session.carryResumeMs = curPos;
                        rebuildPlaybackSession(session);
                    }
                });
        retryBtnView =
                addPlayerToolbarButton(
                        "重试",
                        new Runnable() {
                            public void run() {
                                autoRecoveryHops = 0;
                                autoProxyRetried = false;
                                rebuildPlaybackSession(session);
                            }
                        });
        aspectBtnView =
                addPlayerToolbarButton(
                        "比例：" + aspectLabel(aspectMode),
                        new Runnable() {
                            public void run() {
                                aspectMode = (aspectMode + 1) % 4;
                                getPreferences(0).edit().putInt("aspect_mode", aspectMode).commit();
                                if (aspectBtnView != null) {
                                    aspectBtnView.setText("比例：" + aspectLabel(aspectMode));
                                }
                                applyVideoSize();
                                scheduleOsdHide();
                            }
                        });
        int proxyMode = getPreferences(0).getInt("proxy_mode", LiteMediaProxy.MODE_AUTO);
        proxyBtnView =
                addPlayerToolbarButton(
                        "代理：" + proxyModeLabel(proxyMode),
                        new Runnable() {
                            public void run() {
                                int next =
                                        (getPreferences(0)
                                                        .getInt(
                                                                "proxy_mode",
                                                                LiteMediaProxy.MODE_AUTO)
                                                + 1)
                                                % 3;
                                getPreferences(0).edit().putInt("proxy_mode", next).commit();
                                rebuildPlaybackSession(session);
                            }
                        });
        addPlayerToolbarButton(
                "返回",
                new Runnable() {
                    public void run() {
                        onBackPressed();
                    }
                });
    }

    void refreshPlayerBadges(String decoderName) {
        if (playerBadgeView == null || activeSession == null) return;
        String dec =
                decoderName != null && decoderName.contains("IJK") ? "IJK 软解" : "系统硬解";
        playerBadgeView.updateFromMedia(
                videoWidth,
                videoHeight,
                activeSession.vodName + " " + activeSession.epName + " " + activeSession.displayTitle,
                activeSession.lineName,
                activeSession.streamUrl,
                dec,
                activeSession.kind == PlaybackSession.KIND_LIVE);
    }

    boolean tryAutoRecoverPlayback(PlaybackSession session, String reason) {
        if (session == null) return false;
        // Live multi-URL auto-hop
        if (session.kind == PlaybackSession.KIND_LIVE && session.liveGroup != null) {
            if (session.liveChannelIndex >= 0
                    && session.liveChannelIndex < session.liveGroup.channels.size()) {
                LiteCatalog.LiveChannel ch =
                        session.liveGroup.channels.get(session.liveChannelIndex);
                if (ch.urls.size() > 1 && autoRecoveryHops < Math.min(3, ch.urls.size() - 1)) {
                    autoRecoveryHops++;
                    int nextUrlIdx = (session.liveUrlIndex + 1) % ch.urls.size();
                    if (status != null) {
                        status.setText(
                                reason
                                        + "，正在自动切换备用直播源 ("
                                        + (nextUrlIdx + 1)
                                        + "/"
                                        + ch.urls.size()
                                        + ")…");
                    }
                    playLiveChannel(
                            session.liveGroup,
                            session.liveChannelIndex,
                            nextUrlIdx,
                            session.liveSourceHeaders);
                    return true;
                }
            }
            return false;
        }
        // VOD 3-hop sibling line auto-hop (skipping dead GO原画 / 10078 lines, preserving resumePos)
        if (session.kind == PlaybackSession.KIND_VOD
                && currentDetail != null
                && autoRecoveryHops < 3) {
            List<PlayLine> playLines =
                    extractPlayLines(
                            currentDetail, getPreferences(0).getString("preferred_line", ""));
            if (playLines.size() > 1) {
                for (int step = 1; step < playLines.size(); step++) {
                    int candidateIdx = (activeDetailLine + step) % playLines.size();
                    PlayLine cand = playLines.get(candidateIdx);
                    if (cand.episodes.isEmpty()) continue;
                    if (LiteCspEngine.isDeadGoProxyLine(cand.name)
                            || LiteCspEngine.isDeadGoProxyLine(cand.rawFrom)) {
                        continue;
                    }
                    autoRecoveryHops++;
                    if (status != null) {
                        status.setText(
                                reason
                                        + "，正在自动切换线路「"
                                        + cand.name
                                        + "」("
                                        + autoRecoveryHops
                                        + "/3)…");
                    }
                    switchToPlayLineInPlayer(playLines, candidateIdx);
                    return true;
                }
            }
        }
        return false;
    }

    void cyclePlaybackSpeed() {
        float[] speeds = new float[] {0.75f, 1.0f, 1.25f, 1.5f, 2.0f};
        float next = 1.0f;
        for (int i = 0; i < speeds.length; i++) {
            if (Math.abs(speeds[i] - playbackSpeed) < 0.05f) {
                next = speeds[(i + 1) % speeds.length];
                break;
            }
        }
        playbackSpeed = next;
        boolean applied = player != null && player.supportsSpeed() && player.setSpeed(next);
        if (speedBtnView != null) {
            speedBtnView.setText("倍速：" + String.format(Locale.US, "%.2gx", playbackSpeed));
        }
        if (status != null) {
            status.setText(
                    applied
                            ? ("已切换播放倍速：" + String.format(Locale.US, "%.2gx", playbackSpeed))
                            : "当前系统解码版本低于 Android 6.0，需切换 IJK 解码或升级系统以支持倍速");
        }
        scheduleOsdHide();
    }

    void showSkipSettingsDialog(final PlaybackSession session) {
        if (session == null) return;
        dismissActiveInPlayerDialog();
        final LiteSkipStore.Rule cur =
                LiteSkipStore.getRule(this, session.siteKey, session.vodId);
        int curPos = 0;
        int curDur = 0;
        try {
            if (player != null && ready) {
                curPos = Math.max(0, player.getCurrentPosition());
                curDur = Math.max(0, player.getDuration());
            }
        } catch (Exception ignored) {
        }
        final int snapPos = curPos;
        final int snapDur = curDur;
        String[] items =
                new String[] {
                    "将当前时间 (" + formatTime(snapPos) + ") 设为片头跳过",
                    "片头跳过：90 秒",
                    "将当前剩余 ("
                            + (snapDur > snapPos ? formatTime(snapDur - snapPos) : "90秒")
                            + ") 设为片尾跳过",
                    "片尾跳过：90 秒",
                    "清除本片片头/片尾跳过"
                };
        activeInPlayerDialog =
                new AlertDialog.Builder(this)
                        .setTitle(
                                "片头/片尾跳过（当前：片头 "
                                        + LiteSkipStore.formatDurationShort(cur.introMs)
                                        + " · 片尾 "
                                        + LiteSkipStore.formatDurationShort(cur.outroMs)
                                        + "）")
                        .setItems(
                                items,
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        int nextIntro = cur.introMs;
                                        int nextOutro = cur.outroMs;
                                        if (which == 0 && snapPos > 0) nextIntro = snapPos;
                                        else if (which == 1) nextIntro = 90000;
                                        else if (which == 2) {
                                            nextOutro =
                                                    snapDur > snapPos
                                                            ? (snapDur - snapPos)
                                                            : 90000;
                                        } else if (which == 3) nextOutro = 90000;
                                        else if (which == 4) {
                                            nextIntro = 0;
                                            nextOutro = 0;
                                        }
                                        LiteSkipStore.saveRule(
                                                LiteActivity.this,
                                                session.siteKey,
                                                session.vodId,
                                                nextIntro,
                                                nextOutro);
                                        if (skipBtnView != null) {
                                            skipBtnView.setText(
                                                    "片头/尾"
                                                            + (nextIntro > 0 || nextOutro > 0
                                                                    ? "✓"
                                                                    : ""));
                                        }
                                        if (status != null) {
                                            status.setText(
                                                    "已保存跳过设置：片头 "
                                                            + LiteSkipStore.formatDurationShort(
                                                                    nextIntro)
                                                            + " · 片尾 "
                                                            + LiteSkipStore.formatDurationShort(
                                                                    nextOutro));
                                        }
                                    }
                                })
                        .setNegativeButton("关闭", null)
                        .show();
    }

    void openLiveQuickDrawer() {
        if (liveDrawer == null || lastLoadedLiveGroups.isEmpty()) return;
        setOsdVisibility(View.GONE);
        disableToolbarFocus();
        liveDrawer.show(
                lastLoadedLiveGroups,
                liveEpg,
                lastLiveGroupIndex,
                Math.max(0, playingLiveChannelIndex));
    }

    TextView addPlayerToolbarButton(String label, final Runnable action) {
        final TextView b = text(label, 14);
        b.setPadding(dp(12), dp(6), dp(12), dp(6));
        b.setGravity(Gravity.CENTER);
        b.setSingleLine(true);
        b.setFocusable(false);
        b.setClickable(true);
        styleChip(b, false, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(36));
        lp.setMargins(dp(4), dp(2), dp(4), dp(2));
        b.setOnFocusChangeListener(
                new View.OnFocusChangeListener() {
                    public void onFocusChange(View v, boolean focus) {
                        styleChip(b, false, focus);
                        if (focus) scheduleOsdHide();
                    }
                });
        b.setOnClickListener(
                new View.OnClickListener() {
                    public void onClick(View v) {
                        scheduleOsdHide();
                        action.run();
                    }
                });
        b.setOnTouchListener(
                new View.OnTouchListener() {
                    public boolean onTouch(View v, MotionEvent ev) {
                        if (ev.getActionMasked() == MotionEvent.ACTION_UP
                                && v.isFocusableInTouchMode()
                                && !v.hasFocus()) {
                            float x = ev.getX();
                            float y = ev.getY();
                            if (x >= 0 && y >= 0 && x <= v.getWidth() && y <= v.getHeight()) {
                                v.requestFocus();
                                v.performClick();
                                return true;
                            }
                        }
                        return false;
                    }
                });
        playerControlRow.addView(b, lp);
        return b;
    }

    void enableToolbarFocusAndSelectFirst() {
        enableToolbarFocusAndSelect(false);
    }

    void enableToolbarFocusAndSelect(boolean preferRecovery) {
        if (playerControlRow == null || playerControlRow.getChildCount() == 0) return;
        for (int i = 0; i < playerControlRow.getChildCount(); i++) {
            View child = playerControlRow.getChildAt(i);
            child.setFocusable(true);
            child.setFocusableInTouchMode(true);
        }
        View target = playerControlRow.getChildAt(0);
        if (preferRecovery) {
            if (switchLineBtnView != null) target = switchLineBtnView;
            else if (retryBtnView != null) target = retryBtnView;
        }
        if (!target.requestFocus()) {
            target.requestFocusFromTouch();
        }
        final View finalTarget = target;
        final int targetEpoch = epoch;
        playerControlRow.post(
                new Runnable() {
                    public void run() {
                        if (!dead
                                && inPlayback
                                && epoch == targetEpoch
                                && finalTarget.isFocusable()
                                && !isToolbarButtonFocused()) {
                            if (!finalTarget.requestFocus()) {
                                finalTarget.requestFocusFromTouch();
                            }
                        }
                    }
                });
    }

    void disableToolbarFocus() {
        if (playerControlRow == null) return;
        for (int i = 0; i < playerControlRow.getChildCount(); i++) {
            View child = playerControlRow.getChildAt(i);
            child.clearFocus();
            child.setFocusable(false);
            child.setFocusableInTouchMode(false);
        }
    }

    boolean isToolbarButtonFocused() {
        if (playerControlRow == null) return false;
        for (int i = 0; i < playerControlRow.getChildCount(); i++) {
            if (playerControlRow.getChildAt(i).hasFocus()) return true;
        }
        return false;
    }

    void setOsdVisibility(int visibility) {
        if (playerTopBar != null) playerTopBar.setVisibility(visibility);
        if (playerBottomPanel != null) playerBottomPanel.setVisibility(visibility);
        if (playerSubtitleView != null
                && playerSubtitleView.getLayoutParams() instanceof FrameLayout.LayoutParams) {
            FrameLayout.LayoutParams lp =
                    (FrameLayout.LayoutParams) playerSubtitleView.getLayoutParams();
            int targetMargin =
                    visibility == View.VISIBLE ? dp(hudStyle == 0 ? 226 : 138) : dp(44);
            if (lp.bottomMargin != targetMargin) {
                lp.bottomMargin = targetMargin;
                playerSubtitleView.setLayoutParams(lp);
            }
        }
        if (visibility != View.VISIBLE) {
            disableToolbarFocus();
        }
    }

    void scheduleOsdHide() {
        ui.removeCallbacks(hideOsdTask);
        if (inPlayback && ready) {
            ui.postDelayed(hideOsdTask, OSD_AUTO_HIDE_MS);
        }
    }

    void applyVideoSize() {
        if (playback == null || surface == null) return;
        int width = playback.getWidth(), height = playback.getHeight();
        if (width <= 0 || height <= 0) return;
        int[] dims =
                computeAspectDimensions(width, height, videoWidth, videoHeight, aspectMode);
        surface.setLayoutParams(new FrameLayout.LayoutParams(dims[0], dims[1], Gravity.CENTER));
    }

    void togglePlayPause() {
        if (player == null || !ready) return;
        try {
            if (player.isPlaying()) {
                player.pause();
                saveResume();
                scheduleAutoPush(true);
            } else if (embyReporter == null
                    && activeSession != null
                    && activeSession.kind == PlaybackSession.KIND_VOD
                    && activeSession.embySource) {
                play(activeSession.epUrl, activeSession.epName);
                return;
            } else player.start();
            updateKeepScreenOn(player.isPlaying());
            updatePauseResumeLabel();
            if (embyReporter != null && player != null) {
                embyReporter.update(player.getCurrentPosition(), !player.isPlaying());
            }
            setOsdVisibility(View.VISIBLE);
            scheduleOsdHide();
        } catch (IllegalStateException ignored) {
        }
    }

    void updatePauseResumeLabel() {
        if (pauseResumeBtnView == null || player == null) return;
        try {
            pauseResumeBtnView.setText(player.isPlaying() ? "⏸ 暂停" : "▶ 继续");
        } catch (Exception ignored) {
        }
    }

    static int resolveSavedResumeMsForEntries(
            PlaybackSession session,
            String identity,
            String siteApi,
            String vodId,
            String fallbackTitle,
            LiteStore.HistoryEntry h,
            String savedResumeAddr,
            String savedResumeApi,
            String savedResumeVodId,
            String savedResumeEpName,
            String savedResumeLineFrom,
            int savedResumeMs) {
        if (session != null && session.kind != PlaybackSession.KIND_VOD) return 0;
        String sa = siteApi == null ? "" : siteApi;
        String vId = vodId == null ? "" : vodId;
        String epTitle = session != null ? session.epName : fallbackTitle;
        boolean isHttpIdentity =
                identity != null
                        && (identity.regionMatches(true, 0, "http://", 0, 7)
                                || identity.regionMatches(true, 0, "https://", 0, 8));
        if (h != null) {
            if (identity != null
                    && identity.length() > 0
                    && identity.equals(h.epUrl)
                    && !hasExplicitEpisodeConflict(epTitle, h.epName)
                    && (isHttpIdentity
                            || canonicalSeasonNumber(epTitle)
                                    == canonicalSeasonNumber(h.epName))) {
                return Math.max(0, h.positionMs);
            }
            boolean exactNameMatch =
                    epTitle != null && epTitle.length() > 0 && epTitle.equals(h.epName);
            boolean canonicalMatch =
                    !exactNameMatch
                            && epTitle != null
                            && epTitle.length() > 0
                            && sameCanonicalEpisode(epTitle, h.epName);
            if (exactNameMatch || canonicalMatch) {
                boolean safeNameResume = true;
                if (session != null && !session.lineEpisodes.isEmpty()) {
                    int sameMatchCount = 0;
                    boolean historyUrlInSameLine = false;
                    for (int i = 0; i < session.lineEpisodes.size(); i++) {
                        EpisodeItem item = session.lineEpisodes.get(i);
                        if (exactNameMatch
                                ? epTitle.equals(item.name)
                                : sameCanonicalEpisode(epTitle, item.name)) {
                            sameMatchCount++;
                        }
                        if (h.epUrl != null
                                && h.epUrl.length() > 0
                                && h.epUrl.equals(item.url)) {
                            historyUrlInSameLine = true;
                        }
                    }
                    if (sameMatchCount > 1 || historyUrlInSameLine) {
                        safeNameResume = false;
                    }
                }
                if (safeNameResume) {
                    return Math.max(0, h.positionMs);
                }
            }
            // Authoritative per-video history exists for a different or conflicting episode:
            // never fall through to the legacy global resume pref and leak another episode's clock.
            return 0;
        }
        String rAddr = savedResumeAddr == null ? "" : savedResumeAddr;
        String rApi = savedResumeApi == null ? "" : savedResumeApi;
        String rVodId = savedResumeVodId == null ? "" : savedResumeVodId;
        String rEpName = savedResumeEpName == null ? "" : savedResumeEpName;
        String rLineFrom = savedResumeLineFrom == null ? "" : savedResumeLineFrom;
        boolean apiCompatible =
                rApi.length() == 0 || sa.length() == 0 || rApi.equals(sa);
        boolean vodCompatible =
                rVodId.length() == 0 || vId.length() == 0 || rVodId.equals(vId);
        boolean epCompatible =
                !hasExplicitEpisodeConflict(epTitle, rEpName)
                        && (isHttpIdentity
                                || rEpName.length() == 0
                                || canonicalSeasonNumber(epTitle)
                                        == canonicalSeasonNumber(rEpName));
        boolean tokenReliable =
                isHttpIdentity
                        || (rEpName.length() > 0
                                && (rLineFrom.length() == 0
                                        || session == null
                                        || session.lineFrom.length() == 0
                                        || rLineFrom.equals(session.lineFrom)));
        if (apiCompatible
                && vodCompatible
                && epCompatible
                && tokenReliable
                && identity != null
                && identity.length() > 0
                && identity.equals(rAddr)) {
            if (savedResumeMs > 0) return savedResumeMs;
        }
        return 0;
    }

    int findSavedResumeMs(PlaybackSession session, String identity) {
        if (session != null && session.kind != PlaybackSession.KIND_VOD) return 0;
        String sk = session != null && session.siteKey.length() > 0
                ? session.siteKey
                : (selected != null ? selected.key : "");
        String sa = session != null && session.siteApi.length() > 0
                ? session.siteApi
                : (selected != null ? selected.api : "");
        String vId = session != null && session.vodId.length() > 0
                ? session.vodId
                : (currentDetail != null ? currentDetail.optString("vod_id", "") : "");
        LiteStore.HistoryEntry h =
                (sk.length() > 0 && vId.length() > 0)
                        ? LiteStore.findHistory(this, sk, sa, vId, isUniqueSiteKey(sk))
                        : null;
        android.content.SharedPreferences p = getPreferences(0);
        return resolveSavedResumeMsForEntries(
                session,
                identity,
                sa,
                vId,
                playbackTitle,
                h,
                p.getString("resume_address", ""),
                p.getString("resume_site_api", ""),
                p.getString("resume_vod_id", ""),
                p.getString("resume_ep_name", ""),
                p.getString("resume_line_from", ""),
                p.getInt("resume_ms", 0));
    }

    boolean playNextEpisodeFromSession(PlaybackSession session) {
        if (!shouldAutoAdvanceNextEpisode(session)) return false;
        int nextIdx = session.epIndex + 1;
        EpisodeItem nextEp = session.lineEpisodes.get(nextIdx);
        playingEpisodeIndex = nextEp.originalIndex;
        play(nextEp.url, nextEp.name);
        return true;
    }

    boolean playNextEpisodeIfAvailable() {
        if (activeSession != null) {
            return playNextEpisodeFromSession(activeSession);
        }
        if (currentDetail == null || currentLineEpisodes.isEmpty()) return false;
        int nextIdx = playingEpisodeIndex + 1;
        if (nextIdx >= 0 && nextIdx < currentLineEpisodes.size()) {
            EpisodeItem nextEp = currentLineEpisodes.get(nextIdx);
            playingEpisodeIndex = nextEp.originalIndex;
            play(nextEp.url, nextEp.name);
            return true;
        }
        return false;
    }

    void showInPlayerEpisodeDialog() {
        if (currentLineEpisodes.isEmpty()) return;
        dismissActiveInPlayerDialog();
        String[] labels = new String[currentLineEpisodes.size()];
        for (int i = 0; i < currentLineEpisodes.size(); i++) {
            EpisodeItem ep = currentLineEpisodes.get(i);
            labels[i] = (i == playingEpisodeIndex ? "▶ " : "") + ep.name;
        }
        activeInPlayerDialog =
                new AlertDialog.Builder(this)
                        .setTitle("选择剧集")
                        .setItems(
                                labels,
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (which >= 0 && which < currentLineEpisodes.size()) {
                                            EpisodeItem ep = currentLineEpisodes.get(which);
                                            playingEpisodeIndex = ep.originalIndex;
                                            play(ep.url, ep.name);
                                        }
                                    }
                                })
                        .show();
    }

    void showInPlayerEpisodeDialogForLine(
            final List<PlayLine> playLines,
            final int targetLineIndex,
            final List<EpisodeItem> targetEpisodes) {
        if (targetEpisodes == null || targetEpisodes.isEmpty()) return;
        dismissActiveInPlayerDialog();
        String[] labels = new String[targetEpisodes.size()];
        for (int i = 0; i < targetEpisodes.size(); i++) {
            labels[i] = targetEpisodes.get(i).name;
        }
        String lineTitle =
                playLines != null && targetLineIndex >= 0 && targetLineIndex < playLines.size()
                        ? formatPlayLineLabel(playLines, targetLineIndex)
                        : "";
        activeInPlayerDialog =
                new AlertDialog.Builder(this)
                        .setTitle(
                                lineTitle != null && lineTitle.length() > 0
                                        ? ("选择剧集 · " + lineTitle)
                                        : "选择剧集")
                        .setItems(
                                labels,
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (which >= 0 && which < targetEpisodes.size()) {
                                            activeDetailLine = targetLineIndex;
                                            currentLineEpisodes =
                                                    new ArrayList<EpisodeItem>(targetEpisodes);
                                            EpisodeItem ep = currentLineEpisodes.get(which);
                                            playingEpisodeIndex = ep.originalIndex;
                                            play(ep.url, ep.name);
                                        }
                                    }
                                })
                        .setNegativeButton("取消", null)
                        .show();
    }

    void showInPlayerLineDialog(final List<PlayLine> playLines) {
        if (playLines == null || playLines.isEmpty()) return;
        dismissActiveInPlayerDialog();
        String[] labels = new String[playLines.size()];
        for (int i = 0; i < playLines.size(); i++) {
            String n = formatPlayLineLabel(playLines, i);
            if (n == null || n.trim().length() == 0) n = "线路 " + (i + 1);
            labels[i] = (i == activeDetailLine ? "★ " : "") + n;
        }
        activeInPlayerDialog =
                new AlertDialog.Builder(this)
                        .setTitle("切换播放线路")
                        .setItems(
                                labels,
                                new DialogInterface.OnClickListener() {
                                    public void onClick(DialogInterface dialog, int which) {
                                        if (which >= 0 && which < playLines.size()) {
                                            switchToPlayLineInPlayer(playLines, which);
                                        }
                                    }
                                })
                        .show();
    }

    void switchToPlayLineInPlayer(List<PlayLine> playLines, int which) {
        if (playLines == null || which < 0 || which >= playLines.size()) return;
        String curEpUrl =
                (activeSession != null && activeSession.kind == PlaybackSession.KIND_VOD)
                        ? activeSession.epUrl
                        : (playingEpisodeIndex >= 0
                                        && playingEpisodeIndex < currentLineEpisodes.size()
                                ? currentLineEpisodes.get(playingEpisodeIndex).url
                                : "");
        String curEpName =
                (activeSession != null && activeSession.kind == PlaybackSession.KIND_VOD)
                        ? activeSession.epName
                        : (playingEpisodeIndex >= 0
                                        && playingEpisodeIndex < currentLineEpisodes.size()
                                ? currentLineEpisodes.get(playingEpisodeIndex).name
                                : "");
        int sourceLineSize =
                (activeSession != null && activeSession.kind == PlaybackSession.KIND_VOD)
                        ? activeSession.lineEpisodes.size()
                        : currentLineEpisodes.size();
        int carryResumeMs = 0;
        if (player != null
                && ready
                && activeSession != null
                && activeSession.kind == PlaybackSession.KIND_VOD) {
            try {
                int pos = Math.max(0, player.getCurrentPosition());
                int dur = player.getDuration();
                if (pos > 0 && (dur <= 0 || pos < dur * 0.95)) {
                    carryResumeMs = pos;
                }
            } catch (Exception ignored) {
            }
        }
        List<EpisodeItem> nextEpisodes = new ArrayList<EpisodeItem>(playLines.get(which).episodes);
        if (nextEpisodes.isEmpty()) return;
        int targetIdx =
                matchEpisodeIndexForLineSwitch(
                        nextEpisodes, curEpUrl, curEpName, playingEpisodeIndex, sourceLineSize);
        if (targetIdx >= 0 && targetIdx < nextEpisodes.size()) {
            activeDetailLine = which;
            currentLineEpisodes = nextEpisodes;
            EpisodeItem ep = currentLineEpisodes.get(targetIdx);
            playingEpisodeIndex = ep.originalIndex;
            play(ep.url, ep.name, carryResumeMs);
        } else {
            setOsdVisibility(View.VISIBLE);
            if (status != null) {
                status.setText(
                        "线路「"
                                + formatPlayLineLabel(playLines, which)
                                + "」未能自动匹配当前剧集，已保持当前播放，请手动选集。");
            }
            showInPlayerEpisodeDialogForLine(playLines, which, nextEpisodes);
        }
    }

    void bindTouchSeekGesture(final View topBar, final View bottomPanel) {
        final float[] downXY = new float[2];
        final int[] startPos = new int[1], targetPos = new int[1];
        final boolean[] dragging = new boolean[1];
        final int slop = ViewConfiguration.get(this).getScaledTouchSlop();
        playback.setOnTouchListener(
                new View.OnTouchListener() {
                    public boolean onTouch(View v, MotionEvent ev) {
                        int act = ev.getActionMasked();
                        if (act == MotionEvent.ACTION_DOWN) {
                            downXY[0] = ev.getRawX();
                            downXY[1] = ev.getRawY();
                            dragging[0] = false;
                            startPos[0] =
                                    player != null && ready
                                            ? Math.max(0, player.getCurrentPosition())
                                            : 0;
                            targetPos[0] = startPos[0];
                            return true;
                        }
                        if (act == MotionEvent.ACTION_MOVE) {
                            float dx = ev.getRawX() - downXY[0], dy = ev.getRawY() - downXY[1];
                            if (!dragging[0]
                                    && Math.abs(dx) > slop
                                    && Math.abs(dx) > Math.abs(dy) * 1.2f
                                    && player != null
                                    && ready
                                    && player.getDuration() > 0) {
                                dragging[0] = true;
                                touchSeeking = true;
                                setOsdVisibility(View.VISIBLE);
                            }
                            if (dragging[0] && player != null && ready) {
                                int dur = player.getDuration();
                                int width = Math.max(1, playback.getWidth());
                                int delta = (int) ((dx / width) * Math.min(dur, 180000));
                                targetPos[0] = Math.max(0, Math.min(dur, startPos[0] + delta));
                                if (timeline != null) {
                                    timeline.setMax(dur);
                                    timeline.setProgress(targetPos[0]);
                                }
                                if (clockView != null)
                                    clockView.setText(
                                            formatTime(targetPos[0]) + " / " + formatTime(dur));
                                status.setText(
                                        (delta >= 0 ? "快进至 " : "快退至 ") + formatTime(targetPos[0]));
                            }
                            return true;
                        }
                        if (act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL) {
                            if (dragging[0]) {
                                dragging[0] = false;
                                touchSeeking = false;
                                if (player != null && ready && player.getDuration() > 0) {
                                    lastUserSeekMs = targetPos[0];
                                    lastUserSeekAt = SystemClock.uptimeMillis();
                                    try {
                                        player.seekTo(targetPos[0]);
                                        status.setText("已跳转至 " + formatTime(targetPos[0]));
                                    } catch (Exception ignored) {
                                    }
                                }
                                scheduleOsdHide();
                            } else if (act == MotionEvent.ACTION_UP) {
                                int vis =
                                        topBar.getVisibility() == View.VISIBLE
                                                ? View.GONE
                                                : View.VISIBLE;
                                setOsdVisibility(vis);
                                if (vis == View.VISIBLE) scheduleOsdHide();
                            }
                            return true;
                        }
                        return false;
                    }
                });
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        int k = e.getKeyCode();
        if (inPlayback) {
            if (liveDrawer != null && liveDrawer.isShowing()) {
                if ((k == KeyEvent.KEYCODE_BACK || k == KeyEvent.KEYCODE_MENU)
                        && e.getAction() == KeyEvent.ACTION_DOWN
                        && e.getRepeatCount() == 0) {
                    liveDrawer.hide();
                    return true;
                }
                return super.dispatchKeyEvent(e);
            }
            if (isToolbarButtonFocused()) {
                if (ready) {
                    scheduleOsdHide();
                    if (k == KeyEvent.KEYCODE_DPAD_UP && e.getAction() == KeyEvent.ACTION_DOWN) {
                        disableToolbarFocus();
                        return true;
                    }
                } else if ((k == KeyEvent.KEYCODE_DPAD_UP || k == KeyEvent.KEYCODE_DPAD_DOWN)
                        && e.getAction() == KeyEvent.ACTION_DOWN) {
                    setOsdVisibility(View.VISIBLE);
                    return true;
                }
                return super.dispatchKeyEvent(e);
            }
            if (playingLiveGroup != null
                    && !lastLoadedLiveGroups.isEmpty()
                    && e.getAction() == KeyEvent.ACTION_DOWN
                    && e.getRepeatCount() == 0
                    && (k == KeyEvent.KEYCODE_MENU
                            || (k == KeyEvent.KEYCODE_DPAD_LEFT
                                    && (playerTopBar == null
                                            || playerTopBar.getVisibility() != View.VISIBLE)))) {
                openLiveQuickDrawer();
                return true;
            }
            if (k == KeyEvent.KEYCODE_DPAD_UP
                    || k == KeyEvent.KEYCODE_DPAD_DOWN
                    || k == KeyEvent.KEYCODE_MENU) {
                if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) {
                    if (ready
                            && player != null
                            && playingLiveGroup != null
                            && playerTopBar != null
                            && playerTopBar.getVisibility() != View.VISIBLE
                            && (k == KeyEvent.KEYCODE_DPAD_UP
                                    || k == KeyEvent.KEYCODE_DPAD_DOWN)) {
                        int delta = k == KeyEvent.KEYCODE_DPAD_UP ? -1 : 1;
                        playLiveChannel(
                                playingLiveGroup,
                                playingLiveChannelIndex + delta,
                                0,
                                playingLiveSourceHeaders);
                        return true;
                    }
                    setOsdVisibility(View.VISIBLE);
                    enableToolbarFocusAndSelect(!ready);
                    scheduleOsdHide();
                }
                return true;
            }
            if (k == KeyEvent.KEYCODE_DPAD_CENTER
                    || k == KeyEvent.KEYCODE_ENTER
                    || k == KeyEvent.KEYCODE_DPAD_LEFT
                    || k == KeyEvent.KEYCODE_DPAD_RIGHT) {
                if (!ready || player == null) {
                    if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) {
                        setOsdVisibility(View.VISIBLE);
                        enableToolbarFocusAndSelect(true);
                    }
                    return true;
                }
                if (e.getAction() == KeyEvent.ACTION_DOWN) {
                    try {
                        if (k == KeyEvent.KEYCODE_DPAD_LEFT || k == KeyEvent.KEYCODE_DPAD_RIGHT) {
                            int dur = player.getDuration();
                            if (dur > 0) {
                                int step = computeLongPressSeekStepMs(e.getRepeatCount());
                                int basePos =
                                        lastUserSeekMs >= 0
                                                        && SystemClock.uptimeMillis()
                                                                        - lastUserSeekAt
                                                                < 1200
                                                ? lastUserSeekMs
                                                : player.getCurrentPosition();
                                int target =
                                        Math.max(
                                                0,
                                                Math.min(
                                                        dur,
                                                        basePos
                                                                + (k == KeyEvent.KEYCODE_DPAD_LEFT
                                                                        ? -step
                                                                        : step)));
                                lastUserSeekMs = target;
                                lastUserSeekAt = SystemClock.uptimeMillis();
                                if (timeline != null) {
                                    timeline.setMax(dur);
                                    timeline.setProgress(target);
                                }
                                if (clockView != null) {
                                    clockView.setText(formatTime(target) + " / " + formatTime(dur));
                                }
                                setOsdVisibility(View.VISIBLE);
                                scheduleOsdHide();
                                player.seekTo(target);
                            }
                        } else if (e.getRepeatCount() == 0) {
                            togglePlayPause();
                        }
                    } catch (IllegalStateException ignored) {
                    }
                }
                return true;
            }
        } else if (!inPlayback && e.getAction() == KeyEvent.ACTION_DOWN) {
            if (k == KeyEvent.KEYCODE_MENU && e.getRepeatCount() == 0) {
                home();
                return true;
            }
            if (k == KeyEvent.KEYCODE_SEARCH && e.getRepeatCount() == 0) {
                search();
                return true;
            }
            if (k == KeyEvent.KEYCODE_DPAD_UP && e.getRepeatCount() == 0) {
                long now = SystemClock.uptimeMillis();
                if (now - lastUpKeyAt < 500) {
                    upKeyStreak++;
                    if (upKeyStreak >= 2 && mainScroll != null) {
                        mainScroll.fullScroll(View.FOCUS_UP);
                        upKeyStreak = 0;
                    }
                } else {
                    upKeyStreak = 0;
                }
                lastUpKeyAt = now;
            }
        }
        return super.dispatchKeyEvent(e);
    }

    void saveResume() {
        PlaybackSession session = activeSession;
        if (player == null
                || !ready
                || session == null
                || session.kind != PlaybackSession.KIND_VOD) {
            return;
        }
        try {
            int pos = player.getCurrentPosition(), dur = player.getDuration();
            LiteStore.HistoryEntry entry =
                    buildHistoryEntryForSession(session, pos, dur, System.currentTimeMillis());
            if (entry != null) {
                getPreferences(0)
                        .edit()
                        .putString("resume_address", entry.epUrl)
                        .putString("resume_site_api", entry.siteApi)
                        .putString("resume_vod_id", entry.vodId)
                        .putString("resume_ep_name", entry.epName)
                        .putString("resume_line_from", entry.lineFrom)
                        .putInt("resume_ms", entry.positionMs)
                        .apply();
                LiteStore.saveHistory(this, entry, isUniqueSiteKey(entry.siteKey));
                scheduleAutoPush(true);
            } else if (session.playbackIdentity.length() > 0) {
                int adjustedPos = pos;
                if (dur > 0 && adjustedPos >= dur * 0.95) adjustedPos = 0;
                getPreferences(0)
                        .edit()
                        .putString("resume_address", session.playbackIdentity)
                        .putString("resume_site_api", session.siteApi)
                        .putString("resume_vod_id", session.vodId)
                        .putString("resume_ep_name", session.epName)
                        .putString("resume_line_from", session.lineFrom)
                        .putInt("resume_ms", Math.max(0, adjustedPos))
                        .apply();
            }
        } catch (Exception ignored) {
        }
    }

    void stopEmbySession() {
        if (embyReporter == null) return;
        int position = 0;
        try {
            if (player != null) position = player.getCurrentPosition();
        } catch (Exception ignored) {
        }
        embyReporter.stop(position);
        embyReporter = null;
    }

    void updateKeepScreenOn(boolean keepOn) {
        try {
            if (keepOn) {
                getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            } else {
                getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
        } catch (Throwable ignored) {
        }
    }

    void releasePlayerInstanceOnly(boolean wasReady) {
        final LitePlayer oldPlayer = player;
        player = null;
        if (oldPlayer == null) return;
        if (wasReady) {
            try {
                oldPlayer.release();
            } catch (Throwable ignored) {
            }
            return;
        }
        Thread releaser =
                new Thread(
                        new Runnable() {
                            public void run() {
                                try {
                                    oldPlayer.release();
                                } catch (Throwable ignored) {
                                }
                            }
                        },
                        "lite-player-release");
        releaser.setDaemon(true);
        releaser.start();
        try {
            releaser.join(250);
        } catch (InterruptedException ignored) {
        }
    }

    void release() {
        boolean wasReady = ready;
        cancelSlowPrepareTimer();
        updateKeepScreenOn(false);
        saveResume();
        stopEmbySession();
        ready = false;
        activeSession = null;
        touchSeeking = false;
        sliderSeeking = false;
        ui.removeCallbacks(clockTick);
        ui.removeCallbacks(hideOsdTask);
        releasePlayerInstanceOnly(wasReady);
    }

    void closePairing() {
        synchronized (importLock) {
            if (pairing != null) {
                pairing.close();
                pairing = null;
            }
        }
    }

    String detectLanHost() {
        String host = "";
        try {
            Enumeration<NetworkInterface> nets = NetworkInterface.getNetworkInterfaces();
            while (nets != null && nets.hasMoreElements()) {
                NetworkInterface nif = nets.nextElement();
                if (!nif.isUp() || nif.isLoopback()) continue;
                Enumeration<InetAddress> addresses = nif.getInetAddresses();
                while (addresses.hasMoreElements()) {
                    InetAddress a = addresses.nextElement();
                    if (a instanceof Inet4Address
                            && !a.isLoopbackAddress()
                            && a.isSiteLocalAddress()) {
                        host = a.getHostAddress();
                        if (nif.getName() != null
                                && (nif.getName().startsWith("wlan")
                                        || nif.getName().startsWith("eth"))) {
                            return host;
                        }
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return host == null ? "" : host;
    }

    Bitmap buildQrBitmap(String content, int sizePx) {
        try {
            BitMatrix matrix =
                    new MultiFormatWriter()
                            .encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx);
            Bitmap bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.RGB_565);
            for (int y = 0; y < sizePx; y++) {
                for (int x = 0; x < sizePx; x++) {
                    bitmap.setPixel(x, y, matrix.get(x, y) ? 0xff000000 : 0xffffffff);
                }
            }
            return bitmap;
        } catch (Throwable ignored) {
            return null;
        }
    }

    void syncCastServer() {
        boolean enabled = getPreferences(0).getBoolean("cast_enabled", true);
        if (!enabled || dead) {
            stopCastServer();
            return;
        }
        String uuid = getPreferences(0).getString("cast_device_uuid", "").trim();
        if (uuid.length() == 0) {
            uuid = UUID.randomUUID().toString();
            getPreferences(0).edit().putString("cast_device_uuid", uuid).commit();
        }
        String friendlyName =
                getPreferences(0).getString("cast_device_name", "Marco Movie Lite 电视端").trim();
        if (friendlyName.length() == 0) friendlyName = "Marco Movie Lite 电视端";
        String lanHost = detectLanHost();

        if (castServer != null && !castServer.closed) {
            if (lanHost.equals(castServer.lanIp)) {
                castServer.updateFriendlyName(friendlyName);
                return;
            }
            stopCastServer();
        }

        try {
            Context appCtx = getApplicationContext() != null ? getApplicationContext() : this;
            WifiManager wm = (WifiManager) appCtx.getSystemService(Context.WIFI_SERVICE);
            if (wm != null) {
                castMulticastLock = wm.createMulticastLock("marcomovie-lite-cast");
                castMulticastLock.setReferenceCounted(false);
                castMulticastLock.acquire();
            }
        } catch (Throwable ignored) {
        }

        try {
            castServer =
                    new LiteCast(
                            uuid,
                            friendlyName,
                            lanHost,
                            createCastBridge(),
                            lanHost.length() > 0,
                            new InetSocketAddress(0));
        } catch (Throwable ignored) {
            stopCastServer();
        }
    }

    void stopCastServer() {
        if (castServer != null) {
            try {
                castServer.close();
            } catch (Throwable ignored) {
            }
            castServer = null;
        }
        if (castMulticastLock != null) {
            try {
                if (castMulticastLock.isHeld()) castMulticastLock.release();
            } catch (Throwable ignored) {
            }
            castMulticastLock = null;
        }
    }

    boolean isActiveCastSession() {
        PlaybackSession session = activeSession;
        return inPlayback
                && inCastPlayback
                && session != null
                && session.kind == PlaybackSession.KIND_CAST;
    }

    LiteCast.Bridge createCastBridge() {
        return new LiteCast.Bridge() {
            public void openMedia(
                    final String url,
                    final String title,
                    final Map<String, String> headers) {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (dead) return;
                                playCastStream(url, title, headers);
                            }
                        });
            }

            public void resume() {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (isActiveCastSession()
                                        && player != null
                                        && ready
                                        && !player.isPlaying()) {
                                    togglePlayPause();
                                }
                            }
                        });
            }

            public void pause() {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (isActiveCastSession()
                                        && player != null
                                        && ready
                                        && player.isPlaying()) {
                                    togglePlayPause();
                                }
                            }
                        });
            }

            public void stop() {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (isActiveCastSession()) {
                                    inCastPlayback = false;
                                    castPage();
                                }
                            }
                        });
            }

            public void seekTo(final int posMs) {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (isActiveCastSession() && player != null && ready) {
                                    try {
                                        lastUserSeekMs = posMs;
                                        lastUserSeekAt = SystemClock.uptimeMillis();
                                        player.seekTo(posMs);
                                    } catch (Exception ignored) {
                                    }
                                }
                            }
                        });
            }

            public int positionMs() {
                try {
                    if (isActiveCastSession() && player != null && ready) {
                        return Math.max(0, player.getCurrentPosition());
                    }
                } catch (Exception ignored) {
                }
                return 0;
            }

            public int durationMs() {
                try {
                    if (isActiveCastSession() && player != null && ready) {
                        return Math.max(0, player.getDuration());
                    }
                } catch (Exception ignored) {
                }
                return 0;
            }

            public String transportState() {
                try {
                    if (isActiveCastSession() && player != null) {
                        if (!ready) return "TRANSITIONING";
                        return player.isPlaying() ? "PLAYING" : "PAUSED_PLAYBACK";
                    }
                } catch (Exception ignored) {
                }
                return "STOPPED";
            }

            public int getVolumePercent() {
                try {
                    AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                    if (am != null) {
                        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
                        int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                        if (max > 0) return Math.max(0, Math.min(100, (cur * 100) / max));
                    }
                } catch (Throwable ignored) {
                }
                return 80;
            }

            public void setVolumePercent(int percent) {
                try {
                    AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                    if (am != null) {
                        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
                        if (max > 0) {
                            int target =
                                    Math.round(
                                            (Math.max(0, Math.min(100, percent)) * (float) max)
                                                    / 100f);
                            am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0);
                            if (target > 0) castMuted = false;
                        }
                    }
                } catch (Throwable ignored) {
                }
            }

            public boolean isMuted() {
                return castMuted;
            }

            public void setMuted(boolean muted) {
                try {
                    AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                    if (am == null) return;
                    if (muted && !castMuted) {
                        castSavedVolume = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                        am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0);
                        castMuted = true;
                    } else if (!muted && castMuted) {
                        int restore =
                                castSavedVolume > 0
                                        ? castSavedVolume
                                        : Math.max(
                                                1,
                                                am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                                                        / 2);
                        am.setStreamVolume(AudioManager.STREAM_MUSIC, restore, 0);
                        castMuted = false;
                    }
                } catch (Throwable ignored) {
                }
            }

            public void onStatusChanged(final String statusText) {
                ui.post(
                        new Runnable() {
                            public void run() {
                                if (!dead && castStatusView != null) {
                                    castStatusView.setText(statusText);
                                }
                            }
                        });
            }

            public void onClosed() {}
        };
    }

    void playCastStream(String url, String title, Map<String, String> headers) {
        try {
            String normalized = LiteCatalog.http(url);
            String displayTitle =
                    title != null && title.trim().length() > 0 ? title.trim() : "无线投屏播放";
            Map<String, String> safeHeaders =
                    headers != null ? headers : Collections.<String, String>emptyMap();
            PlaybackSession session =
                    PlaybackSession.forCast(
                            ++playbackSessionSeq, normalized, displayTitle, safeHeaders);
            playResolved(session, null);
        } catch (Exception e) {
            if (status != null) status.setText("投屏地址无效或不受支持");
        }
    }

    void castPage() {
        base("无线投屏接收");
        syncCastServer();
        final boolean enabled = getPreferences(0).getBoolean("cast_enabled", true);
        final String devName =
                getPreferences(0).getString("cast_device_name", "Marco Movie Lite 电视端");

        if (!enabled) {
            status.setText("无线投屏接收已关闭，开启后可接收手机视频 App (DLNA) 与扫码网页直链投屏。");
        } else if (castServer != null && castServer.webCastUrl().length() > 0) {
            status.setText(
                    "已在局域网广播 DLNA 投屏设备「"
                            + devName
                            + "」· 同一 Wi-Fi 下可直接从手机视频 App 选择投屏，或扫码打开网页直投遥控器。");
        } else {
            status.setText("未检测到局域网 IPv4 连接，请先将电视连接至路由器 Wi-Fi 或有线网络后刷新。");
        }

        if (enabled && castServer != null && castServer.webCastUrl().length() > 0) {
            String webUrl = castServer.webCastUrl();
            Bitmap qrBmp = buildQrBitmap(webUrl, 280);
            if (qrBmp != null) {
                LinearLayout card = new LinearLayout(this);
                card.setOrientation(LinearLayout.HORIZONTAL);
                card.setGravity(Gravity.CENTER_VERTICAL);
                card.setPadding(dp(14), dp(12), dp(14), dp(12));
                styleCard(card, false);

                ImageView qrImg = new ImageView(this);
                qrImg.setImageBitmap(qrBmp);
                card.addView(qrImg, new LinearLayout.LayoutParams(dp(150), dp(150)));

                LinearLayout info = new LinearLayout(this);
                info.setOrientation(LinearLayout.VERTICAL);
                info.setPadding(dp(14), 0, 0, 0);
                TextView nameTv = text("设备名称：" + devName, 17);
                nameTv.setTypeface(null, Typeface.BOLD);
                nameTv.setPadding(0, 0, 0, dp(4));
                info.addView(nameTv);
                TextView modeTv =
                        text(
                                "支持协议：① UPnP / DLNA 标准投屏（爱优腾哔哩等手机视频 App 点击 TV 投屏即可发现）\n"
                                        + "② 扫码网页直投（支持粘贴 m3u8 / mp4 直链及手机端进度/音量遥控）",
                                13);
                modeTv.setTextColor(COLOR_MUTED);
                modeTv.setPadding(0, 0, 0, dp(4));
                info.addView(modeTv);
                TextView urlTv = text("扫码或浏览器访问：" + webUrl, 13);
                urlTv.setTextColor(COLOR_ACCENT);
                urlTv.setPadding(0, 0, 0, dp(4));
                info.addView(urlTv);
                castStatusView = text("状态：" + castServer.lastClientInfo, 13);
                castStatusView.setPadding(0, 0, 0, 0);
                info.addView(castStatusView);
                card.addView(info, new LinearLayout.LayoutParams(0, -2, 1f));

                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
                lp.setMargins(0, dp(6), 0, dp(10));
                page.addView(card, lp);
            }
        }

        List<View> ops = new ArrayList<View>();
        ops.add(
                makeActionButton(
                        enabled ? "投屏服务：已开启（点击关闭）" : "投屏服务：已关闭（点击开启）",
                        enabled,
                        new Runnable() {
                            public void run() {
                                getPreferences(0)
                                        .edit()
                                        .putBoolean("cast_enabled", !enabled)
                                        .commit();
                                syncCastServer();
                                castPage();
                            }
                        }));
        ops.add(
                makeActionButton(
                        "修改设备名称",
                        false,
                        new Runnable() {
                            public void run() {
                                renameCastDevicePage();
                            }
                        }));
        ops.add(
                makeActionButton(
                        "刷新局域网状态",
                        false,
                        new Runnable() {
                            public void run() {
                                stopCastServer();
                                syncCastServer();
                                castPage();
                            }
                        }));
        ops.add(
                makeActionButton(
                        "手动输入直链播放",
                        false,
                        new Runnable() {
                            public void run() {
                                manualCastUrlPage();
                            }
                        }));
        addGridViews(page, ops, isTvOrLandscape() ? 4 : 2, 46);

        button(
                "返回首页",
                new Runnable() {
                    public void run() {
                        home();
                    }
                });
    }

    void renameCastDevicePage() {
        base("修改投屏设备名称");
        status.setText("修改后同一局域网手机视频 App 搜索投屏设备时将显示此名称：");
        final EditText nameInput = new EditText(this);
        nameInput.setSingleLine();
        nameInput.setTextColor(0xffffffff);
        nameInput.setText(
                getPreferences(0).getString("cast_device_name", "Marco Movie Lite 电视端"));
        page.addView(nameInput);
        button(
                "保存设备名称",
                new Runnable() {
                    public void run() {
                        String n = nameInput.getText().toString().trim();
                        if (n.length() == 0) n = "Marco Movie Lite 电视端";
                        if (n.length() > 40) n = n.substring(0, 40);
                        getPreferences(0).edit().putString("cast_device_name", n).commit();
                        syncCastServer();
                        castPage();
                    }
                });
        button(
                "取消",
                new Runnable() {
                    public void run() {
                        castPage();
                    }
                });
    }

    void manualCastUrlPage() {
        base("手动输入直链播放");
        status.setText("输入合法的 HTTP(S) m3u8 / mp4 视频流直链地址直接在大屏播放：");
        final EditText urlInput = new EditText(this);
        urlInput.setSingleLine();
        urlInput.setTextColor(0xffffffff);
        urlInput.setHint("https://media.example/video.m3u8");
        page.addView(urlInput);
        button(
                "立即播放",
                new Runnable() {
                    public void run() {
                        String u = urlInput.getText().toString().trim();
                        if (u.length() == 0) {
                            status.setText("请输入有效的 HTTP(S) 视频直链");
                            return;
                        }
                        playCastStream(
                                u, "直链播放", Collections.<String, String>emptyMap());
                    }
                });
        button(
                "返回无线投屏",
                new Runnable() {
                    public void run() {
                        castPage();
                    }
                });
    }

    void restoreFromDetailOrigin(DetailOrigin origin) {
        if (origin == null) {
            if (selected != null) catalog(lastQuery, lastCategory, lastPage);
            else home();
            return;
        }
        switch (origin.kind) {
            case DetailOrigin.KIND_GLOBAL_SEARCH:
                renderGlobalSearchResults(
                        origin.searchKeyword,
                        origin.searchItems,
                        origin.searchSites,
                        origin.searchSummary,
                        origin.scrollY,
                        origin.focusIndex,
                        true);
                return;
            case DetailOrigin.KIND_HISTORY:
                historyPage(
                        origin.scrollY,
                        origin.focusIndex,
                        origin.focusSiteKey,
                        origin.focusSiteApi,
                        origin.focusVodId);
                return;
            case DetailOrigin.KIND_FAVORITES:
                favoritesPage(
                        origin.scrollY,
                        origin.focusIndex,
                        origin.focusSiteKey,
                        origin.focusSiteApi,
                        origin.focusVodId);
                return;
            case DetailOrigin.KIND_CATALOG:
                restoreCatalog(origin);
                return;
            case DetailOrigin.KIND_HOME:
                home(
                        origin.scrollY,
                        origin.focusIndex,
                        origin.focusSiteKey,
                        origin.focusSiteApi,
                        origin.focusVodId);
                return;
            default:
                home();
        }
    }

    @Override
    public void onBackPressed() {
        if (homeVisible) {
            finish();
            return;
        }
        if (inPlayback && liveDrawer != null && liveDrawer.isShowing()) {
            liveDrawer.hide();
            return;
        }
        if (inPlayback && inCastPlayback) {
            inCastPlayback = false;
            castPage();
            return;
        }
        if (inPlayback && playingLiveGroup != null) {
            livePage(lastLiveSourceIndex, lastLiveGroupIndex, lastLiveFocusChannelIndex);
            return;
        }
        if (inPlayback && currentDetail != null) {
            showDetail(currentDetail);
            return;
        }
        if (inDetail) {
            if (detailOrigin != null) {
                restoreFromDetailOrigin(detailOrigin);
                return;
            }
            if (selected != null) {
                catalog(lastQuery, lastCategory, lastPage);
                return;
            }
        }
        home();
    }

    void submitExitWebdavPushIfNeeded() {
        if (exitPushSubmitted) return;
        if (!isWebdavConfigured() || !getPreferences(0).getBoolean("webdav_auto", true)) {
            return;
        }
        String url = getPreferences(0).getString("webdav_url", "").trim();
        if (url.length() == 0) return;
        String user = getPreferences(0).getString("webdav_user", "").trim();
        boolean syncSubs = getPreferences(0).getBoolean("webdav_sync_subs", true);
        LiteSync.LocalSubscription subSnap = syncSubs ? readLocalSubscriptionForSync() : null;
        android.content.Context appCtx =
                getApplicationContext() != null ? getApplicationContext() : this;
        exitPushSubmitted = true;
        LiteSync.submitExitPush(appCtx, url, user, syncSubs, subSnap, getPreferences(0));
    }

    @Override
    protected void onStart() {
        super.onStart();
        LiteCspEngine.attachActivity(this);
        exitPushSubmitted = false;
        syncCastServer();
        if (backgrounded) {
            backgrounded = false;
            PlaybackSession suspended = lastSuspendedSession;
            lastSuspendedSession = null;
            if (inPlayback && (inCastPlayback || (suspended != null && suspended.kind == PlaybackSession.KIND_CAST))) {
                inCastPlayback = false;
                castPage();
            } else if (inPlayback && (playingLiveGroup != null || (suspended != null && suspended.kind == PlaybackSession.KIND_LIVE))) {
                int sIdx = suspended != null ? suspended.liveSourceIndex : lastLiveSourceIndex;
                int gIdx = suspended != null ? suspended.liveGroupIndex : lastLiveGroupIndex;
                livePage(sIdx, gIdx, lastLiveFocusChannelIndex);
            } else if (inPlayback && currentDetail != null) {
                showDetail(currentDetail);
            } else {
                home();
            }
        }
    }

    @Override
    protected void onStop() {
        super.onStop();
        backgrounded = true;
        lastSuspendedSession = activeSession;
        epoch++;
        cancelWork();
        closePairing();
        stopCastServer();
        release();
        if (isFinishing()) {
            submitExitWebdavPushIfNeeded();
        }
    }

    @Override
    protected void onDestroy() {
        dead = true;
        epoch++;
        ui.removeCallbacks(autoPushTask);
        cancelSlowPrepareTimer();
        dismissActiveInPlayerDialog();
        dismissActiveRecordSourceDialog();
        dismissActiveOfficialNoticeDialog();
        cancelWork();
        closePairing();
        stopCastServer();
        release();
        submitExitWebdavPushIfNeeded();
        io.shutdownNow();
        super.onDestroy();
    }
}
