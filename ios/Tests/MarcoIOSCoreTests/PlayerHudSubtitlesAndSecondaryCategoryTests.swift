// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Regression Core Tests:
// 1. libmpv CJK Subtitle Performance Policy (bitmap vs text sub-visibility, font provider disabled)
// 2. SubtitleDocumentCodec.stripMarkup fast-path & ASS/HTML tag stripping
// 3. CmsParser two-level categories (JSON type_pid, nested children, XML pid) & multi-format filters
// 4. CatalogCategoryHierarchy (topLevelCategories, childCategories, activeTopLevelCategoryId,
//    flexible filter resolution, and primary inline sub-filter selection)

import Foundation
import XCTest
@testable import MarcoIOSCore

final class PlayerHudSubtitlesAndSecondaryCategoryTests: XCTestCase {

    // MARK: - 1. libmpv CJK Subtitle & Font Policy

    func testBitmapSubtitleCodecClassification() {
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("hdmv_pgs_subtitle"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("PGS"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("dvd_subtitle"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("dvdsub"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("dvb_subtitle"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("vobsub"))
        XCTAssertTrue(IosMpvProfile.isBitmapSubtitleCodec("xsub"))

        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec(""))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("ass"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("ssa"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("subrip"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("srt"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("webvtt"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("mov_text"))
        XCTAssertFalse(IosMpvProfile.isBitmapSubtitleCodec("hdmv_text_subtitle"))
    }

    func testMpvSubVisibilityOnlyEnabledForVisibleBitmapTracks() {
        // Text subtitles (including CJK ASS/SRT) render via UIKit `sub-text`, so mpv `sub-visibility` stays OFF.
        XCTAssertFalse(
            IosMpvProfile.shouldEnableMpvSubVisibility(overlayEnabled: true, selectedTrackIsBitmap: false)
        )
        XCTAssertFalse(
            IosMpvProfile.shouldEnableMpvSubVisibility(overlayEnabled: false, selectedTrackIsBitmap: false)
        )
        // Graphic/bitmap subtitles (PGS/VOBSUB/DVB) enable mpv `sub-visibility` ONLY when overlay is visible.
        XCTAssertTrue(
            IosMpvProfile.shouldEnableMpvSubVisibility(overlayEnabled: true, selectedTrackIsBitmap: true)
        )
        XCTAssertFalse(
            IosMpvProfile.shouldEnableMpvSubVisibility(overlayEnabled: false, selectedTrackIsBitmap: true)
        )
    }

    func testMpvProfileDisablesLibassFontScanningAndEmbeddedFonts() {
        let props = IosMpvProfile.buildMpvProperties()
        XCTAssertEqual(props["sub-font-provider"], "none")
        XCTAssertEqual(props["embeddedfonts"], "no")
        XCTAssertEqual(props["sub-ass-override"], "strip")
    }

    // MARK: - 2. SubtitleDocumentCodec.stripMarkup Fast-Path & Tag Stripping

    func testStripMarkupFastPathAndMarkupRemoval() {
        XCTAssertEqual(SubtitleDocumentCodec.stripMarkup(""), "")
        XCTAssertEqual(SubtitleDocumentCodec.stripMarkup("  今天天气真好  "), "今天天气真好")
        XCTAssertEqual(SubtitleDocumentCodec.stripMarkup("Hello world"), "Hello world")
        XCTAssertEqual(
            SubtitleDocumentCodec.stripMarkup(#"{\an8\fnPingFang SC}第一行\N<i>第二行</i>\h结束"#),
            "第一行\n第二行 结束"
        )
        XCTAssertEqual(
            SubtitleDocumentCodec.stripMarkup(#"Line 1\nLine 2"#),
            "Line 1\nLine 2"
        )
    }

    // MARK: - 3. CmsParser Secondary Categories & Flexible Filters (Issue #279)

    func testParseCategoriesSupportsFlatParentIdNestedChildrenAndXmlPid() {
        let flatJson = """
        {
          "class": [
            {"type_id": 1, "type_pid": 0, "type_name": "电影"},
            {"type_id": 2, "type_pid": 0, "type_name": "电视剧"},
            {"type_id": 6, "type_pid": 1, "type_name": "动作片"},
            {"type_id": 7, "type_pid": 1, "type_name": "喜剧片"},
            {"type_id": 13, "type_pid": 2, "type_name": "国产剧"}
          ]
        }
        """
        let flatCats = CmsParser.parseCategories(flatJson)
        XCTAssertEqual(flatCats.count, 5)
        XCTAssertTrue(CatalogCategoryHierarchy.hasHierarchy(in: flatCats))
        XCTAssertEqual(CatalogCategoryHierarchy.topLevelCategories(from: flatCats).map(\.id), ["1", "2"])
        XCTAssertEqual(CatalogCategoryHierarchy.childCategories(of: "1", in: flatCats).map(\.name), ["动作片", "喜剧片"])
        XCTAssertEqual(CatalogCategoryHierarchy.childCategories(of: "2", in: flatCats).map(\.name), ["国产剧"])
        XCTAssertEqual(CatalogCategoryHierarchy.activeTopLevelCategoryId(for: "6", in: flatCats), "1")
        XCTAssertEqual(CatalogCategoryHierarchy.activeTopLevelCategoryId(for: "1", in: flatCats), "1")

        let nestedJson = """
        {
          "class": [
            {
              "type_id": "movie",
              "type_name": "电影",
              "children": [
                {"id": "movie_action", "name": "动作"},
                {"id": "movie_scifi", "name": "科幻"}
              ]
            }
          ]
        }
        """
        let nestedCats = CmsParser.parseCategories(nestedJson)
        XCTAssertEqual(CatalogCategoryHierarchy.topLevelCategories(from: nestedCats).map(\.id), ["movie"])
        XCTAssertEqual(
            CatalogCategoryHierarchy.childCategories(of: "movie", in: nestedCats).map(\.id),
            ["movie_action", "movie_scifi"]
        )

        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="5.1">
          <class>
            <ty id="1" pid="0">电影</ty>
            <ty id="6" pid="1">动作片</ty>
            <ty id="7" type_pid="1">喜剧片</ty>
          </class>
        </rss>
        """
        let xmlCats = CmsParser.parseCategories(xml)
        XCTAssertEqual(CatalogCategoryHierarchy.topLevelCategories(from: xmlCats).map(\.id), ["1"])
        XCTAssertEqual(CatalogCategoryHierarchy.childCategories(of: "1", in: xmlCats).map(\.id), ["6", "7"])
    }

    func testParseCategoriesPreservesOrphanParentIdsAtTopLevel() {
        let categories = [
            CmsCategory(id: "10", name: "电影", parentId: "99"),
            CmsCategory(id: "20", name: "剧集", parentId: "0"),
        ]
        XCTAssertFalse(CatalogCategoryHierarchy.hasHierarchy(in: categories))
        XCTAssertEqual(CatalogCategoryHierarchy.topLevelCategories(from: categories).map(\.id), ["10", "20"])
    }

    func testParseFiltersSupportsAlternativeSchemasAndStringifiedPayloads() {
        let singularFilterJson = """
        {
          "filter": {
            "电影": [
              {"key": "area", "name": "地区", "options": [{"title": "全部", "id": ""}, {"title": "大陆", "id": "CN"}]},
              {"key": "class", "name": "剧情", "values": ["动作", "喜剧", "科幻"]}
            ],
            "*": {
              "id": "year",
              "label": "年份",
              "value": "2026,2025,2024"
            }
          }
        }
        """
        let parsed = CmsParser.parseFilters(singularFilterJson)
        XCTAssertEqual(parsed["电影"]?.count, 2)
        XCTAssertEqual(parsed["电影"]?[1].options.map(\.name), ["动作", "喜剧", "科幻"])
        XCTAssertEqual(parsed["*"]?.first?.key, "year")
        XCTAssertEqual(parsed["*"]?.first?.options.map(\.value), ["2026", "2025", "2024"])

        let nestedDataJson = """
        {
          "data": {
            "filters": "{\\"1\\":[{\\"key\\":\\"type\\",\\"name\\":\\"类型\\",\\"value\\":[{\\"n\\":\\"悬疑\\",\\"v\\":\\"mystery\\"}]}]}"
          }
        }
        """
        let nestedParsed = CmsParser.parseFilters(nestedDataJson)
        XCTAssertEqual(nestedParsed["1"]?.first?.key, "type")
        XCTAssertEqual(nestedParsed["1"]?.first?.options.first?.value, "mystery")
    }

    func testResolveFilterGroupsAndPrimaryInlineSubFilterPriority() {
        let categories = [
            CmsCategory(id: "1", name: "电影", parentId: "0"),
            CmsCategory(id: "6", name: "动作片", parentId: "1"),
            CmsCategory(id: "2", name: "动漫", parentId: "0"),
        ]
        let filtersByCategory: [String: [CmsFilterGroup]] = [
            "电影": [
                CmsFilterGroup(key: "year", name: "年份", options: [CmsFilterOption(name: "2026", value: "2026")]),
                CmsFilterGroup(
                    key: "class",
                    name: "剧情",
                    options: [
                        CmsFilterOption(name: "全部", value: ""),
                        CmsFilterOption(name: "科幻", value: "scifi"),
                        CmsFilterOption(name: "悬疑", value: "suspense"),
                    ]
                ),
            ],
            "*": [
                CmsFilterGroup(key: "area", name: "地区", options: [CmsFilterOption(name: "日本", value: "JP")]),
            ],
        ]

        // Matches by category display name
        let movieGroups = CatalogCategoryHierarchy.resolveFilterGroups(
            forCategoryId: "1",
            categories: categories,
            filtersByCategory: filtersByCategory
        )
        XCTAssertEqual(movieGroups.map(\.key), ["year", "class"])

        // Child category inherits parent filters when no child-specific map exists
        let actionGroups = CatalogCategoryHierarchy.resolveFilterGroups(
            forCategoryId: "6",
            categories: categories,
            filtersByCategory: filtersByCategory
        )
        XCTAssertEqual(actionGroups.map(\.key), ["year", "class"])

        // Unmatched category falls back to wildcard "*"
        let animeGroups = CatalogCategoryHierarchy.resolveFilterGroups(
            forCategoryId: "2",
            categories: categories,
            filtersByCategory: filtersByCategory
        )
        XCTAssertEqual(animeGroups.map(\.key), ["area"])

        // Primary inline sub-filter prioritizes `class`/`剧情` ahead of `year`
        let primary = CatalogCategoryHierarchy.primaryInlineSubFilterGroup(from: movieGroups)
        XCTAssertEqual(primary?.key, "class")
    }
}
