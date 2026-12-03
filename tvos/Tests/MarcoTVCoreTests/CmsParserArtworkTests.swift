// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import XCTest
@testable import MarcoTVCore

final class CmsParserArtworkTests: XCTestCase {
    func testOnlyDeclaredFilmArtworkBecomesHeroArt() throws {
        let listing = try CmsParser.parseListing(#"{"list":[{"vod_id":"1","vod_name":"影片","vod_pic":"https://a.example/p.jpg","vod_backdrop":"/still.jpg","vod_clearlogo":"//a.example/title.png","tmdb_media_type":"movie","tmdb_id":42},{"vod_id":"2","vod_name":"第二部","vod_pic":"https://a.example/other.jpg"}]}"#)
        let first = try XCTUnwrap(listing.videos.first)
        XCTAssertEqual(first.tmdb, TmdbReference(kind: "movie", id: 42))
        XCTAssertEqual(MovieArtwork.sourceURL(first.backdrop, base: "https://a.example/api"), URL(string: "https://a.example/still.jpg"))
        XCTAssertEqual(MovieArtwork.sourceURL(first.clearLogo, base: "https://a.example/api"), URL(string: "https://a.example/title.png"))
        XCTAssertNil(listing.videos.last?.backdrop)
        XCTAssertNil(listing.videos.last?.clearLogo)
        let xml = "<rss><list><video><id>2</id><name>二</name><backdrop>/still.jpg</backdrop><clearlogo>/logo.png</clearlogo></video></list></rss>"
        let xmlVideo = try XCTUnwrap(CmsParser.parseListing(xml).videos.first)
        XCTAssertEqual(xmlVideo.backdrop, "/still.jpg")
        XCTAssertEqual(xmlVideo.clearLogo, "/logo.png")
    }

}
