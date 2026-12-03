// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — 20 Native CoreGraphics Vector Resource Library & Netdisk Brand Icons

import MarcoIOSCore
import UIKit

/// The 20 distinct resource library, personal netdisk (all 11 mainstream drives), and transfer tile
/// pictograms rendered natively via CoreGraphics / `UIBezierPath` on a 100x100 resolution-independent grid.
public enum MarcoResourceBrandIcon: String, CaseIterable, Hashable, Sendable {
    case emby
    case jellyfin
    case plex
    case webdav
    case smb
    case alist
    case quark
    case uc
    case ali
    case baidu
    case drive115
    case xunlei
    case guangya
    case tianyi
    case yidong
    case pan123
    case pikpak
    case localDevice
    case addSubscription
    case lanQrTransfer

    public var colorStart: UIColor {
        switch self {
        case .emby: return UIColor(red: 0.384, green: 0.867, blue: 0.463, alpha: 1.0)       // #62DD76
        case .jellyfin: return UIColor(red: 0.765, green: 0.514, blue: 1.000, alpha: 1.0)   // #C383FF
        case .plex: return UIColor(red: 0.302, green: 0.302, blue: 0.325, alpha: 1.0)       // #4D4D53
        case .webdav: return UIColor(red: 0.373, green: 0.796, blue: 1.000, alpha: 1.0)     // #5FCBFF
        case .smb: return UIColor(red: 0.545, green: 0.537, blue: 1.000, alpha: 1.0)        // #8B89FF
        case .alist: return UIColor(red: 0.310, green: 0.878, blue: 0.812, alpha: 1.0)      // #4FE0CF
        case .quark: return UIColor(red: 0.416, green: 0.651, blue: 1.000, alpha: 1.0)      // #6AA6FF
        case .uc: return UIColor(red: 1.000, green: 0.722, blue: 0.302, alpha: 1.0)         // #FFB84D
        case .ali: return UIColor(red: 1.000, green: 0.510, blue: 0.729, alpha: 1.0)        // #FF82BA
        case .baidu: return UIColor(red: 1.000, green: 0.451, blue: 0.451, alpha: 1.0)      // #FF7373
        case .drive115: return UIColor(red: 0.165, green: 0.831, blue: 0.745, alpha: 1.0)   // #2AD4BE
        case .xunlei: return UIColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 1.0)     // #38BDF8
        case .guangya: return UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1.0)    // #FBBF24
        case .tianyi: return UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0)     // #60A5FA
        case .yidong: return UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)     // #34D399
        case .pan123: return UIColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 1.0)     // #6366F1
        case .pikpak: return UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1.0)     // #7C3AED
        case .localDevice: return UIColor(red: 0.420, green: 0.898, blue: 0.745, alpha: 1.0) // #6BE5BE
        case .addSubscription: return UIColor(red: 0.957, green: 0.447, blue: 0.714, alpha: 1.0) // #F472B6
        case .lanQrTransfer: return UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)   // #34D399
        }
    }

    public var colorEnd: UIColor {
        switch self {
        case .emby: return UIColor(red: 0.122, green: 0.663, blue: 0.294, alpha: 1.0)       // #1FA94B
        case .jellyfin: return UIColor(red: 0.498, green: 0.235, blue: 0.878, alpha: 1.0)   // #7F3CE0
        case .plex: return UIColor(red: 0.110, green: 0.110, blue: 0.122, alpha: 1.0)       // #1C1C1F
        case .webdav: return UIColor(red: 0.043, green: 0.561, blue: 0.902, alpha: 1.0)     // #0B8FE6
        case .smb: return UIColor(red: 0.290, green: 0.271, blue: 0.847, alpha: 1.0)        // #4A45D8
        case .alist: return UIColor(red: 0.039, green: 0.635, blue: 0.580, alpha: 1.0)      // #0AA294
        case .quark: return UIColor(red: 0.129, green: 0.380, blue: 0.925, alpha: 1.0)      // #2161EC
        case .uc: return UIColor(red: 1.000, green: 0.478, blue: 0.000, alpha: 1.0)         // #FF7A00
        case .ali: return UIColor(red: 0.898, green: 0.212, blue: 0.486, alpha: 1.0)        // #E5367C
        case .baidu: return UIColor(red: 0.878, green: 0.161, blue: 0.235, alpha: 1.0)      // #E0293C
        case .drive115: return UIColor(red: 0.039, green: 0.549, blue: 0.510, alpha: 1.0)   // #0A8C82
        case .xunlei: return UIColor(red: 0.008, green: 0.518, blue: 0.780, alpha: 1.0)     // #0284C7
        case .guangya: return UIColor(red: 0.918, green: 0.345, blue: 0.047, alpha: 1.0)    // #EA580C
        case .tianyi: return UIColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)     // #1D4ED8
        case .yidong: return UIColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1.0)     // #0EA5E9
        case .pan123: return UIColor(red: 0.263, green: 0.220, blue: 0.792, alpha: 1.0)     // #4338CA
        case .pikpak: return UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0)     // #2563EB
        case .localDevice: return UIColor(red: 0.059, green: 0.690, blue: 0.482, alpha: 1.0) // #0FB07B
        case .addSubscription: return UIColor(red: 0.745, green: 0.094, blue: 0.365, alpha: 1.0) // #BE185D
        case .lanQrTransfer: return UIColor(red: 0.020, green: 0.588, blue: 0.412, alpha: 1.0)   // #059669
        }
    }

    public static func from(provider: NetdiskProvider) -> MarcoResourceBrandIcon {
        switch provider {
        case .quark: return .quark
        case .uc: return .uc
        case .ali: return .ali
        case .baidu: return .baidu
        case .drive115: return .drive115
        case .xunlei: return .xunlei
        case .guangya: return .guangya
        case .tianyi: return .tianyi
        case .yidong: return .yidong
        case .pan123: return .pan123
        case .pikpak: return .pikpak
        }
    }

    public static func from(mediaKind: MediaLibraryKind) -> MarcoResourceBrandIcon {
        switch mediaKind {
        case .emby: return .emby
        case .jellyfin: return .jellyfin
        case .plex: return .plex
        case .webdav: return .webdav
        case .smb2: return .smb
        case .alist: return .alist
        case .local: return .localDevice
        case .personalCloud: return .quark
        }
    }
}

public enum MarcoResourceBrandIcons {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 96
        return c
    }()

    /// Renders a crisp, cached `.alwaysOriginal` vector pictogram (white glyph; warm amber gradient for Plex).
    public static func glyphImage(
        for brand: MarcoResourceBrandIcon,
        size: CGSize = CGSize(width: 40, height: 40)
    ) -> UIImage {
        let w = max(Int(round(size.width)), 16)
        let h = max(Int(round(size.height)), 16)
        let key = "\(brand.rawValue)|\(w)x\(h)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false

        let targetSize = CGSize(width: w, height: h)
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)
            cg.saveGState()
            // Scale into 100x100 design grid (centered inside 16..84 core glyph region).
            let scaleX = targetSize.width / 72.0
            let scaleY = targetSize.height / 72.0
            cg.scaleBy(x: scaleX, y: scaleY)
            cg.translateBy(x: -14.0, y: -14.0)

            // Transparency layer ensures CGBlendMode.clear knockouts punch cleanly to transparent alpha.
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            drawGlyph(brand, in: cg)

            if brand == .plex {
                // Warm amber cinema gradient tint on Plex glyph (matching reference design).
                cg.saveGState()
                cg.setBlendMode(.sourceIn)
                let space = CGColorSpaceCreateDeviceRGB()
                let colors = [
                    UIColor(red: 1.000, green: 0.796, blue: 0.271, alpha: 1.0).cgColor, // #FFCB45
                    UIColor(red: 1.000, green: 0.624, blue: 0.039, alpha: 1.0).cgColor, // #FF9F0A
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 50, y: 20),
                        end: CGPoint(x: 50, y: 80),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                }
                cg.restoreGState()
            }

            cg.endTransparencyLayer()
            cg.restoreGState()
        }.withRenderingMode(.alwaysOriginal)

        cache.setObject(rendered, forKey: key)
        return rendered
    }

    // MARK: - CoreGraphics 100x100 Pictogram Drawing Helpers

    private static func rr(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat, _ radius: CGFloat) -> UIBezierPath {
        UIBezierPath(roundedRect: CGRect(x: l, y: t, width: r - l, height: b - t), cornerRadius: radius)
    }

    private static func fill(_ path: UIBezierPath, alpha: CGFloat = 1.0, in cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(.normal)
        cg.setFillColor(UIColor.white.withAlphaComponent(alpha).cgColor)
        cg.addPath(path.cgPath)
        cg.fillPath()
        cg.restoreGState()
    }

    private static func stroke(_ path: UIBezierPath, width: CGFloat, alpha: CGFloat = 1.0, in cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(.normal)
        cg.setStrokeColor(UIColor.white.withAlphaComponent(alpha).cgColor)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.addPath(path.cgPath)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func clearFill(_ path: UIBezierPath, in cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(.clear)
        cg.setFillColor(UIColor.clear.cgColor)
        cg.addPath(path.cgPath)
        cg.fillPath()
        cg.restoreGState()
    }

    private static func clearStroke(_ path: UIBezierPath, width: CGFloat, in cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(.clear)
        cg.setStrokeColor(UIColor.clear.cgColor)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.addPath(path.cgPath)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func knockTriangle(_ pts: [CGPoint], round: CGFloat = 3.4, in cg: CGContext) {
        guard pts.count == 3 else { return }
        let p = UIBezierPath()
        p.move(to: pts[0])
        p.addLine(to: pts[1])
        p.addLine(to: pts[2])
        p.close()
        clearFill(p, in: cg)
        clearStroke(p, width: round, in: cg)
    }

    private static func line(_ a: CGPoint, _ b: CGPoint) -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private static func circle(center: CGPoint, radius: CGFloat) -> UIBezierPath {
        UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func drawGlyph(_ brand: MarcoResourceBrandIcon, in cg: CGContext) {
        switch brand {
        case .emby:
            drawEmby(cg)
        case .jellyfin:
            drawJellyfin(cg)
        case .plex:
            drawPlex(cg)
        case .webdav:
            drawWebDav(cg)
        case .smb:
            drawSmb(cg)
        case .alist:
            drawAlist(cg)
        case .quark:
            drawQuark(cg)
        case .uc:
            drawUc(cg)
        case .ali:
            drawAli(cg)
        case .baidu:
            drawBaidu(cg)
        case .drive115:
            drawDrive115(cg)
        case .xunlei:
            drawXunlei(cg)
        case .guangya:
            drawGuangya(cg)
        case .tianyi:
            drawTianyi(cg)
        case .yidong:
            drawYidong(cg)
        case .pan123:
            drawPan123(cg)
        case .pikpak:
            drawPikpak(cg)
        case .localDevice:
            drawLocalDevice(cg)
        case .addSubscription:
            drawSubscriptionLink(cg)
        case .lanQrTransfer:
            drawLanQrTransfer(cg)
        }
    }

    // 1. Emby: cinema display with play triangle knock-out
    private static func drawEmby(_ cg: CGContext) {
        fill(rr(21, 25, 79, 65, 9), in: cg)
        fill(rr(37, 70, 63, 75, 2.5), in: cg)
        knockTriangle([CGPoint(x: 45, y: 36.5), CGPoint(x: 58.5, y: 45), CGPoint(x: 45, y: 53.5)], in: cg)
    }

    // 2. Jellyfin: cinema clapperboard with slanted slate stripes
    private static func drawJellyfin(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 50, y: 52)
        cg.scaleBy(x: 0.94, y: 0.94)
        cg.translateBy(x: -50, y: -50)

        fill(rr(22, 45, 78, 75, 6.5), in: cg)
        for x in [31.0, 45.0, 59.0] as [CGFloat] {
            let stripe = UIBezierPath()
            stripe.move(to: CGPoint(x: x, y: 44))
            stripe.addLine(to: CGPoint(x: x + 7, y: 44))
            stripe.addLine(to: CGPoint(x: x + 2, y: 53.5))
            stripe.addLine(to: CGPoint(x: x - 5, y: 53.5))
            stripe.close()
            clearFill(stripe, in: cg)
        }

        cg.saveGState()
        cg.translateBy(x: 22, y: 41)
        cg.rotate(by: -0.24)
        fill(rr(0, -10.5, 57, 0, 3), in: cg)
        for x in [13.0, 27.0, 41.0] as [CGFloat] {
            let stripe = UIBezierPath()
            stripe.move(to: CGPoint(x: x, y: -11))
            stripe.addLine(to: CGPoint(x: x + 7, y: -11))
            stripe.addLine(to: CGPoint(x: x + 2, y: 0.5))
            stripe.addLine(to: CGPoint(x: x - 5, y: 0.5))
            stripe.close()
            clearFill(stripe, in: cg)
        }
        cg.restoreGState()
        cg.restoreGState()
    }

    // 3. Plex: stacked theater frames with play knock-out (tinted amber in caller)
    private static func drawPlex(_ cg: CGContext) {
        fill(rr(34, 23, 66, 27, 2), alpha: 0.62, in: cg)
        fill(rr(28, 29.5, 72, 34, 2.25), alpha: 0.86, in: cg)
        fill(rr(22, 37, 78, 75, 8), in: cg)
        knockTriangle([CGPoint(x: 45, y: 47), CGPoint(x: 58.5, y: 56), CGPoint(x: 45, y: 65)], in: cg)
    }

    // 4. WebDAV: network globe with latitude & meridian arcs
    private static func drawWebDav(_ cg: CGContext) {
        let center = CGPoint(x: 50, y: 50)
        let r: CGFloat = 26
        let outer = circle(center: center, radius: r)
        stroke(outer, width: 5.2, in: cg)

        cg.saveGState()
        cg.addPath(outer.cgPath)
        cg.clip()
        let meridian = UIBezierPath(ovalIn: CGRect(x: center.x - 12, y: center.y - r, width: 24, height: r * 2))
        stroke(meridian, width: 5.2, in: cg)
        stroke(line(CGPoint(x: 22, y: 50), CGPoint(x: 78, y: 50)), width: 5.2, in: cg)

        let upperLat = UIBezierPath()
        upperLat.move(to: CGPoint(x: 26, y: 35))
        upperLat.addQuadCurve(to: CGPoint(x: 74, y: 35), controlPoint: CGPoint(x: 50, y: 41))
        stroke(upperLat, width: 5.2, in: cg)

        let lowerLat = UIBezierPath()
        lowerLat.move(to: CGPoint(x: 26, y: 65))
        lowerLat.addQuadCurve(to: CGPoint(x: 74, y: 65), controlPoint: CGPoint(x: 50, y: 59))
        stroke(lowerLat, width: 5.2, in: cg)
        cg.restoreGState()
    }

    // 5. SMB: network hard drive connected to a LAN bus
    private static func drawSmb(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 1.5)
        fill(rr(20, 24, 80, 50, 9), in: cg)
        clearStroke(line(CGPoint(x: 30, y: 37), CGPoint(x: 47, y: 37)), width: 4.4, in: cg)
        clearFill(circle(center: CGPoint(x: 69, y: 37), radius: 3.5), in: cg)
        fill(UIBezierPath(rect: CGRect(x: 47.5, y: 49, width: 5, height: 15)), in: cg)
        fill(rr(18, 63.5, 82, 68.5, 2.5), in: cg)
        fill(UIBezierPath(roundedRect: CGRect(x: 42.5, y: 58.5, width: 15, height: 15), cornerRadius: 4.5), in: cg)
        cg.restoreGState()
    }

    // 6. AList / OpenList: 3-tier server rack with indicator lights & slots
    private static func drawAlist(_ cg: CGContext) {
        for top in [25.0, 43.0, 61.0] as [CGFloat] {
            fill(rr(21, top, 79, top + 14, 4.5), in: cg)
            let cy = top + 7
            clearFill(circle(center: CGPoint(x: 30.5, y: cy), radius: 2.6), in: cg)
            clearFill(circle(center: CGPoint(x: 38.5, y: cy), radius: 2.6), in: cg)
            clearStroke(line(CGPoint(x: 52, y: cy), CGPoint(x: 70, y: cy)), width: 3.2, in: cg)
        }
    }

    // 7. Quark Drive: 3 intersecting orbital ellipses + nucleus
    private static func drawQuark(_ cg: CGContext) {
        let orbit = UIBezierPath(ovalIn: CGRect(x: -29, y: -11.5, width: 58, height: 23))
        for angle in [0.0, CGFloat.pi / 3.0, 2.0 * CGFloat.pi / 3.0] {
            cg.saveGState()
            cg.translateBy(x: 50, y: 50)
            cg.rotate(by: angle)
            stroke(orbit, width: 4.4, in: cg)
            cg.restoreGState()
        }
        fill(circle(center: CGPoint(x: 50, y: 50), radius: 5.6), in: cg)
    }

    private static func cloudPath() -> UIBezierPath {
        let path = UIBezierPath()
        path.append(circle(center: CGPoint(x: 37, y: 52), radius: 13))
        path.append(circle(center: CGPoint(x: 56, y: 44), radius: 17))
        path.append(rr(22, 50, 79, 71, 10.5))
        return path
    }

    // 8. UC Drive: sculpted cloud with crisp download arrow knock-out
    private static func drawUc(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 1)
        fill(cloudPath(), in: cg)
        clearStroke(line(CGPoint(x: 50, y: 44), CGPoint(x: 50, y: 61)), width: 5.2, in: cg)
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 42.5, y: 54))
        arrow.addLine(to: CGPoint(x: 50, y: 61.5))
        arrow.addLine(to: CGPoint(x: 57.5, y: 54))
        clearStroke(arrow, width: 5.2, in: cg)
        cg.restoreGState()
    }

    // 9. Ali Drive: isometric stacked cloud storage layers
    private static func drawAli(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 2)
        let top = UIBezierPath()
        top.move(to: CGPoint(x: 50, y: 21))
        top.addLine(to: CGPoint(x: 78, y: 35))
        top.addLine(to: CGPoint(x: 50, y: 49))
        top.addLine(to: CGPoint(x: 22, y: 35))
        top.close()
        fill(top, in: cg)
        stroke(top, width: 4.5, in: cg)

        let mid = UIBezierPath()
        mid.move(to: CGPoint(x: 23, y: 47.5))
        mid.addLine(to: CGPoint(x: 50, y: 61))
        mid.addLine(to: CGPoint(x: 77, y: 47.5))
        stroke(mid, width: 6.2, in: cg)

        let low = UIBezierPath()
        low.move(to: CGPoint(x: 23, y: 59.5))
        low.addLine(to: CGPoint(x: 50, y: 73))
        low.addLine(to: CGPoint(x: 77, y: 59.5))
        stroke(low, width: 6.2, in: cg)
        cg.restoreGState()
    }

    // 10. Baidu Drive: folder with cloud knock-out
    private static func drawBaidu(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 1)
        fill(rr(21, 25, 47, 38, 5), in: cg)
        fill(rr(21, 31, 79, 73, 7.5), in: cg)
        clearStroke(line(CGPoint(x: 19, y: 38.5), CGPoint(x: 81, y: 38.5)), width: 2.6, in: cg)
        clearFill(circle(center: CGPoint(x: 44.5, y: 58), radius: 6.2), in: cg)
        clearFill(circle(center: CGPoint(x: 52.5, y: 54), radius: 8.0), in: cg)
        clearFill(rr(37, 56, 63, 64.5, 4.25), in: cg)
        cg.restoreGState()
    }

    // 11. 115 Drive: sleek rounded cloud-vault badge with crisp geometric "115" knock-out
    private static func drawDrive115(_ cg: CGContext) {
        fill(rr(18, 28, 82, 72, 14), in: cg)
        let w: CGFloat = 5.4
        // First "1"
        clearStroke(line(CGPoint(x: 31, y: 40), CGPoint(x: 31, y: 61)), width: w, in: cg)
        // Second "1"
        clearStroke(line(CGPoint(x: 44, y: 40), CGPoint(x: 44, y: 61)), width: w, in: cg)
        // Stylized "5"
        let five = UIBezierPath()
        five.move(to: CGPoint(x: 69, y: 40))
        five.addLine(to: CGPoint(x: 57, y: 40))
        five.addLine(to: CGPoint(x: 57, y: 49.5))
        five.addLine(to: CGPoint(x: 64.5, y: 49.5))
        five.addQuadCurve(to: CGPoint(x: 69.5, y: 55.2), controlPoint: CGPoint(x: 69.5, y: 49.5))
        five.addQuadCurve(to: CGPoint(x: 64.0, y: 61), controlPoint: CGPoint(x: 69.5, y: 61))
        five.addLine(to: CGPoint(x: 56.5, y: 61))
        clearStroke(five, width: w, in: cg)
    }

    // 12. Xunlei Cloud: sculpted cloud with soaring speed wing and crisp lightning-bolt knock-out
    private static func drawXunlei(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 2)
        // Upper-left soaring speed wing accent
        let wing = UIBezierPath()
        wing.move(to: CGPoint(x: 22, y: 36))
        wing.addQuadCurve(to: CGPoint(x: 41, y: 26), controlPoint: CGPoint(x: 30, y: 27))
        stroke(wing, width: 4.2, alpha: 0.82, in: cg)

        fill(cloudPath(), in: cg)

        // Crisp centered lightning bolt knock-out
        let bolt = UIBezierPath()
        bolt.move(to: CGPoint(x: 54.5, y: 36))
        bolt.addLine(to: CGPoint(x: 41.5, y: 53.5))
        bolt.addLine(to: CGPoint(x: 50.0, y: 53.5))
        bolt.addLine(to: CGPoint(x: 45.5, y: 67.5))
        bolt.addLine(to: CGPoint(x: 60.5, y: 49.0))
        bolt.addLine(to: CGPoint(x: 51.5, y: 49.0))
        bolt.close()
        clearFill(bolt, in: cg)
        clearStroke(bolt, width: 1.4, in: cg)
        cg.restoreGState()
    }

    // 13. Guangya Drive: radiant starlight cloud with stylized duck-crest & 4-point sparkle burst
    private static func drawGuangya(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 3)
        // Upper-left 4-point starlight sparkle
        let star = UIBezierPath()
        star.move(to: CGPoint(x: 30, y: 20))
        star.addQuadCurve(to: CGPoint(x: 39, y: 29), controlPoint: CGPoint(x: 31.5, y: 27.5))
        star.addQuadCurve(to: CGPoint(x: 30, y: 38), controlPoint: CGPoint(x: 31.5, y: 30.5))
        star.addQuadCurve(to: CGPoint(x: 21, y: 29), controlPoint: CGPoint(x: 28.5, y: 30.5))
        star.addQuadCurve(to: CGPoint(x: 30, y: 20), controlPoint: CGPoint(x: 28.5, y: 27.5))
        star.close()
        fill(star, alpha: 0.90, in: cg)

        // Sculpted cloud body
        fill(cloudPath(), in: cg)

        // Stylized radiant duck/wing silhouette knock-out inside cloud
        let crest = UIBezierPath()
        crest.move(to: CGPoint(x: 54, y: 43))
        crest.addQuadCurve(to: CGPoint(x: 64.5, y: 52.5), controlPoint: CGPoint(x: 56.5, y: 50.5))
        crest.addQuadCurve(to: CGPoint(x: 54, y: 62.5), controlPoint: CGPoint(x: 56.5, y: 54.5))
        crest.addQuadCurve(to: CGPoint(x: 43.5, y: 52.5), controlPoint: CGPoint(x: 51.5, y: 54.5))
        crest.addQuadCurve(to: CGPoint(x: 54, y: 43), controlPoint: CGPoint(x: 51.5, y: 50.5))
        crest.close()
        clearFill(crest, in: cg)

        let glideArc = UIBezierPath()
        glideArc.move(to: CGPoint(x: 32, y: 60))
        glideArc.addQuadCurve(to: CGPoint(x: 46, y: 63), controlPoint: CGPoint(x: 38.5, y: 65.5))
        clearStroke(glideArc, width: 3.4, in: cg)
        cg.restoreGState()
    }

    // 14. Tianyi Cloud (189): winged cloud vault with soaring sweep & geometric "189" knock-out
    private static func drawTianyi(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 1)
        // Winged cloud dome + vault base
        fill(circle(center: CGPoint(x: 37, y: 40), radius: 13.5), in: cg)
        fill(circle(center: CGPoint(x: 57, y: 35), radius: 16.5), in: cg)
        fill(rr(18, 40, 82, 74, 14), in: cg)

        // Soaring wing curve accent across upper cloud crest
        let wing = UIBezierPath()
        wing.move(to: CGPoint(x: 52, y: 29))
        wing.addQuadCurve(to: CGPoint(x: 70, y: 34.5), controlPoint: CGPoint(x: 62, y: 27.5))
        clearStroke(wing, width: 3.0, in: cg)

        // Geometric "189" knock-out
        let w: CGFloat = 3.9
        // "1"
        let one = UIBezierPath()
        one.move(to: CGPoint(x: 26.5, y: 50))
        one.addLine(to: CGPoint(x: 30, y: 47.5))
        one.addLine(to: CGPoint(x: 30, y: 64.5))
        clearStroke(one, width: w, in: cg)
        // "8"
        clearStroke(circle(center: CGPoint(x: 46.5, y: 51.5), radius: 3.9), width: w, in: cg)
        clearStroke(circle(center: CGPoint(x: 46.5, y: 60.2), radius: 4.4), width: w, in: cg)
        // "9"
        clearStroke(circle(center: CGPoint(x: 65.5, y: 52.0), radius: 4.3), width: w, in: cg)
        let nineTail = UIBezierPath()
        nineTail.move(to: CGPoint(x: 69.8, y: 52.0))
        nineTail.addQuadCurve(to: CGPoint(x: 62.5, y: 64.5), controlPoint: CGPoint(x: 69.8, y: 62.5))
        clearStroke(nineTail, width: w, in: cg)
        cg.restoreGState()
    }

    // 15. Yidong Cloud (139): mobile cloud wave with signal arc & geometric "M" knock-out
    private static func drawYidong(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 0, y: 2)
        // Mobile cloud signal wave arcs above upper-left
        let waveInner = UIBezierPath()
        waveInner.move(to: CGPoint(x: 25, y: 35))
        waveInner.addQuadCurve(to: CGPoint(x: 40, y: 25), controlPoint: CGPoint(x: 30, y: 26))
        stroke(waveInner, width: 3.8, alpha: 0.88, in: cg)

        let waveOuter = UIBezierPath()
        waveOuter.move(to: CGPoint(x: 20, y: 28))
        waveOuter.addQuadCurve(to: CGPoint(x: 38, y: 18), controlPoint: CGPoint(x: 26, y: 19))
        stroke(waveOuter, width: 3.2, alpha: 0.56, in: cg)

        fill(cloudPath(), in: cg)

        // Geometric "M" wave monogram knock-out inside cloud
        let monogram = UIBezierPath()
        monogram.move(to: CGPoint(x: 34, y: 62))
        monogram.addLine(to: CGPoint(x: 34, y: 46.5))
        monogram.addLine(to: CGPoint(x: 50, y: 57))
        monogram.addLine(to: CGPoint(x: 66, y: 46.5))
        monogram.addLine(to: CGPoint(x: 66, y: 62))
        clearStroke(monogram, width: 4.8, in: cg)
        cg.restoreGState()
    }

    // 16. 123 Pan: sleek cloud-crowned badge with crisp geometric "123" knock-out
    private static func drawPan123(_ cg: CGContext) {
        fill(circle(center: CGPoint(x: 50, y: 31), radius: 12), in: cg)
        fill(rr(17, 29, 83, 73, 15), in: cg)

        let w: CGFloat = 4.5
        // "1"
        clearStroke(line(CGPoint(x: 28.5, y: 42), CGPoint(x: 28.5, y: 61.5)), width: w, in: cg)
        // "2"
        let two = UIBezierPath()
        two.move(to: CGPoint(x: 39.5, y: 46.5))
        two.addQuadCurve(to: CGPoint(x: 45.5, y: 41.5), controlPoint: CGPoint(x: 40.5, y: 41.5))
        two.addQuadCurve(to: CGPoint(x: 51.0, y: 46.5), controlPoint: CGPoint(x: 51.0, y: 41.5))
        two.addLine(to: CGPoint(x: 39.5, y: 61.5))
        two.addLine(to: CGPoint(x: 51.5, y: 61.5))
        clearStroke(two, width: w, in: cg)
        // "3"
        let three = UIBezierPath()
        three.move(to: CGPoint(x: 60.5, y: 42.0))
        three.addLine(to: CGPoint(x: 69.0, y: 42.0))
        three.addQuadCurve(to: CGPoint(x: 69.0, y: 51.2), controlPoint: CGPoint(x: 73.2, y: 46.6))
        three.addLine(to: CGPoint(x: 63.5, y: 51.2))
        three.move(to: CGPoint(x: 68.5, y: 51.2))
        three.addQuadCurve(to: CGPoint(x: 68.5, y: 61.5), controlPoint: CGPoint(x: 73.8, y: 56.4))
        three.addLine(to: CGPoint(x: 60.0, y: 61.5))
        clearStroke(three, width: w, in: cg)
    }

    // 17. PikPak: twin-wing "P" / forward arrow cloud emblem
    private static func drawPikpak(_ cg: CGContext) {
        // Left vertical pillar of "P"
        fill(rr(25, 24, 37.5, 76, 6.2), in: cg)

        // Upper swept wing / loop of "P"
        let upperWing = UIBezierPath()
        upperWing.move(to: CGPoint(x: 33, y: 24))
        upperWing.addLine(to: CGPoint(x: 61, y: 24))
        upperWing.addQuadCurve(to: CGPoint(x: 76.5, y: 39.5), controlPoint: CGPoint(x: 76.5, y: 24))
        upperWing.addQuadCurve(to: CGPoint(x: 60, y: 55), controlPoint: CGPoint(x: 76.5, y: 55))
        upperWing.addLine(to: CGPoint(x: 33, y: 55))
        upperWing.close()
        fill(upperWing, in: cg)

        // Crisp forward arrow aperture inside upper loop
        knockTriangle(
            [CGPoint(x: 44.5, y: 33.5), CGPoint(x: 59.5, y: 39.5), CGPoint(x: 44.5, y: 45.5)],
            round: 2.6,
            in: cg
        )

        // Lower twin-wing flight arrow chevron
        let lowerWing = UIBezierPath()
        lowerWing.move(to: CGPoint(x: 43, y: 61))
        lowerWing.addLine(to: CGPoint(x: 74, y: 61))
        lowerWing.addLine(to: CGPoint(x: 63.5, y: 74.5))
        lowerWing.addLine(to: CGPoint(x: 43, y: 74.5))
        lowerWing.close()
        fill(lowerWing, alpha: 0.88, in: cg)
    }

    // 18. Local Device / Folder: handheld frame with dynamic island notch & play knock-out
    private static func drawLocalDevice(_ cg: CGContext) {
        fill(rr(32, 20, 68, 80, 9.5), in: cg)
        clearFill(rr(44, 25.5, 56, 29.5, 2), in: cg)
        knockTriangle([CGPoint(x: 45.5, y: 42.5), CGPoint(x: 57.5, y: 50.5), CGPoint(x: 45.5, y: 58.5)], in: cg)
    }

    // 13. Add Subscription: bold tilted chain link
    private static func drawSubscriptionLink(_ cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: 50, y: 50)
        cg.rotate(by: -CGFloat.pi / 4.0)
        stroke(rr(-27, -9.5, 3, 9.5, 9.5), width: 6.4, in: cg)
        stroke(rr(-3, -9.5, 27, 9.5, 9.5), width: 6.4, in: cg)
        cg.restoreGState()
    }

    // 14. LAN QR Transfer: rounded scanner viewfinder corners + QR finder squares
    private static func drawLanQrTransfer(_ cg: CGContext) {
        let cornerW: CGFloat = 5.4
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: 22, y: 35), CGPoint(x: 22, y: 22), CGPoint(x: 35, y: 22)),
            (CGPoint(x: 65, y: 22), CGPoint(x: 78, y: 22), CGPoint(x: 78, y: 35)),
            (CGPoint(x: 22, y: 65), CGPoint(x: 22, y: 78), CGPoint(x: 35, y: 78)),
            (CGPoint(x: 65, y: 78), CGPoint(x: 78, y: 78), CGPoint(x: 78, y: 65)),
        ]
        for (a, b, c) in corners {
            let p = UIBezierPath()
            p.move(to: a)
            p.addLine(to: b)
            p.addLine(to: c)
            stroke(p, width: cornerW, in: cg)
        }
        fill(rr(33, 33, 47, 47, 3), in: cg)
        clearFill(rr(37.5, 37.5, 42.5, 42.5, 1.2), in: cg)
        fill(rr(53, 33, 67, 47, 3), in: cg)
        clearFill(rr(57.5, 37.5, 62.5, 42.5, 1.2), in: cg)
        fill(rr(33, 53, 47, 67, 3), in: cg)
        clearFill(rr(37.5, 57.5, 42.5, 62.5, 1.2), in: cg)
        fill(rr(53, 53, 60, 60, 2), in: cg)
        fill(rr(61, 61, 67, 67, 2), in: cg)
    }
}
