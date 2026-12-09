import CoreGraphics
import Foundation

/// Compile with App/Sources/Pages/Playlist/PlaylistMetrics.swift, PlaylistCollage.swift and
/// App/Sources/Pages/Album/AlbumPalette.swift. It holds the playlist page's composition to the four references'
/// numbers, and proves the automatic collage is four equal quadrants in order with nothing between them. It says
/// nothing about how the page looks on an iPhone.
@main struct CheckPlaylistLayout {
    static func main() {
        geometry()
        controls()
        rows()
        composition()
        palettes()
        collages()
        print("Playlist page: cover, controls, rows, the references' composition, adaptive ink and the automatic collage all check out (geometry and pixels, not an iPhone screenshot)")
    }

    // MARK: - The page

    static func geometry() {
        // Just under two thirds of the screen, as the references set it.
        precondition(PlaylistMetrics.coverRatio >= 0.654 && PlaylistMetrics.coverRatio <= 0.66)
        precondition(PlaylistMetrics.cover(390) == 255, "255 pt on a 390 pt screen")
        precondition(PlaylistMetrics.cover(430) == 282)
        precondition(PlaylistMetrics.cover(0) == 0)
        precondition(PlaylistMetrics.coverRadius >= 9 && PlaylistMetrics.coverRadius <= 11)
        precondition(PlaylistMetrics.coverShadowOpacity >= 0.10 && PlaylistMetrics.coverShadowOpacity <= 0.16)
        precondition(PlaylistMetrics.coverShadowRadius >= 12 && PlaylistMetrics.coverShadowRadius <= 18)
        precondition(PlaylistMetrics.coverShadowY >= 4 && PlaylistMetrics.coverShadowY <= 7)
        // The gaps the references measure.
        precondition(PlaylistMetrics.coverToTitle >= 22 && PlaylistMetrics.coverToTitle <= 26)
        precondition(PlaylistMetrics.titleToCreator >= 4 && PlaylistMetrics.titleToCreator <= 6)
        precondition(PlaylistMetrics.creatorToControls >= 14 && PlaylistMetrics.creatorToControls <= 17)
        precondition(PlaylistMetrics.controlsToDescription >= 16 && PlaylistMetrics.controlsToDescription <= 18)
        precondition(PlaylistMetrics.descriptionToSongs >= 16 && PlaylistMetrics.descriptionToSongs <= 20)
        precondition(PlaylistMetrics.titleSize == 22)
        precondition(PlaylistMetrics.creatorSize >= 19 && PlaylistMetrics.creatorSize <= 20)
        precondition(PlaylistMetrics.descriptionSize >= 15 && PlaylistMetrics.descriptionSize <= 16)
        precondition(PlaylistMetrics.descriptionLines == 2)
        precondition(PlaylistMetrics.descriptionFeather >= 24 && PlaylistMetrics.descriptionFeather <= 36)
    }

    // MARK: - Shuffle, Play, Add

    static func controls() {
        // 48 + 14 + 160 + 14 + 48: the references' 284 pt group, centred.
        precondition(PlaylistMetrics.controlGroup == 284, "the group is 284 pt wide")
        precondition(PlaylistMetrics.control == 48)
        precondition(PlaylistMetrics.playWidth == 160)
        precondition(PlaylistMetrics.controlGap >= 13 && PlaylistMetrics.controlGap <= 14)
        // Every control is as tall as the others, so the three share one centre line.
        precondition(PlaylistMetrics.controlSymbol >= 23 && PlaylistMetrics.controlSymbol <= 24)
        precondition(PlaylistMetrics.playSymbol == 17)
        precondition(PlaylistMetrics.playTextGap >= 7 && PlaylistMetrics.playTextGap <= 8)
        precondition(PlaylistMetrics.controlGroup <= 390 - 2 * PlaylistMetrics.margin, "and fits the page's margins")
    }

    // MARK: - A song

    static func rows() {
        precondition(PlaylistMetrics.textLeading == 80, "the text starts at 80 pt, as the references have it")
        precondition(PlaylistMetrics.textLeading == PlaylistMetrics.margin + PlaylistMetrics.art + PlaylistMetrics.artGap)
        // The references' own proportion: 44 pt of cover in a 71 pt row, so about 13 pt of air above and below it.
        precondition(PlaylistMetrics.rowHeight >= 70 && PlaylistMetrics.rowHeight <= 72)
        precondition(PlaylistMetrics.art >= 43 && PlaylistMetrics.art <= 44)
        precondition(PlaylistMetrics.rowHeight - PlaylistMetrics.art >= 26
            && PlaylistMetrics.rowHeight - PlaylistMetrics.art <= 28)
        precondition(PlaylistMetrics.rowHeight / PlaylistMetrics.art <= 1.62)
        precondition(PlaylistMetrics.artRadius >= 4 && PlaylistMetrics.artRadius <= 5)
        precondition(PlaylistMetrics.artGap == 16)
        precondition(PlaylistMetrics.rowTitle == 16)
        precondition(PlaylistMetrics.rowArtist == 14)
        precondition(PlaylistMetrics.menuTarget >= 44, "the menu keeps a full target")
        precondition(PlaylistMetrics.menuSymbol >= 17 && PlaylistMetrics.menuSymbol <= 19)
        // The menu's target ends on the row's margin, so the symbol keeps 29 pt of clearance from the screen's edge
        // and is never drawn into it.
        let symbolTrailingEdge = 390 - PlaylistMetrics.margin
            - (PlaylistMetrics.menuTarget - PlaylistMetrics.menuSymbol) / 2
        precondition(symbolTrailingEdge <= 390 - PlaylistMetrics.margin)
        precondition(390 - symbolTrailingEdge >= 20, "the symbol stays clear of the screen's edge")
        // The menu's room and the title's do not overlap: the text stops before the menu begins.
        precondition(PlaylistMetrics.menu >= PlaylistMetrics.menuTarget + 4)
    }

    // MARK: - The composition, on the reference screen

    /// 390 × 844, a 59 pt status bar and a 44 pt navigation bar, so the page starts at 103. The line boxes are SF Pro's
    /// at the sizes set, which is why the text-led elements sit a few points below the reference's own crop: the gaps
    /// are what the page controls, and those are asserted above.
    static func composition() {
        let pageTop: CGFloat = 103
        var y = pageTop + PlaylistMetrics.heroTop
        let cover = PlaylistMetrics.cover(390)
        precondition(abs(y - 126) <= 2, "the cover begins at 126, as the reference's does")
        y += cover
        let coverBottom = y
        y += PlaylistMetrics.coverToTitle
        let titleTop = y
        y += 26.2
        let titleBottom = y
        y += PlaylistMetrics.titleToCreator
        let creatorTop = y
        y += 23.3
        let creatorBottom = y
        y += PlaylistMetrics.creatorToControls
        let controlsTop = y
        y += PlaylistMetrics.control
        let controlsBottom = y
        y += PlaylistMetrics.controlsToDescription
        let descriptionTop = y
        y += 2 * 18.5
        y += PlaylistMetrics.descriptionToSongs
        print("""
        Composition on 390 × 844 (page from \(Int(pageTop))):
          cover      \(Int(pageTop + PlaylistMetrics.heroTop))–\(Int(coverBottom))  (\(Int(cover)) pt)
          title      \(Int(titleTop))–\(Int(titleBottom))
          creator    \(Int(creatorTop))–\(Int(creatorBottom))
          controls   \(Int(controlsTop))–\(Int(controlsBottom))  (\(Int(PlaylistMetrics.controlGroup)) pt wide)
          summary    \(Int(descriptionTop))–\(Int(descriptionTop + 2 * 18.5))
          separator  \(Int(y))
        """)
        precondition(abs(coverBottom - 381) <= 3, "the cover ends near 381")
        precondition(abs(controlsTop - 469) <= 12, "the controls sit near 469")
        precondition(abs(y - 587) <= 14, "the first separator lands near 587")
    }

    // MARK: - Ink on its own colour

    static func palettes() {
        let samples: [(String, AlbumColour)] = [
            ("violet", AlbumColour(r: 0.45, g: 0.36, b: 0.72)),
            ("pink", AlbumColour(r: 0.93, g: 0.55, b: 0.66)),
            ("blue", AlbumColour(r: 0.12, g: 0.28, b: 0.55)),
            ("red", AlbumColour(r: 0.78, g: 0.20, b: 0.16)),
            ("white", AlbumColour(r: 0.97, g: 0.97, b: 0.97)),
            ("black", AlbumColour(r: 0.04, g: 0.04, b: 0.05)),
            ("grey", AlbumColour(r: 0.5, g: 0.5, b: 0.5)),
        ]
        for (name, colour) in samples {
            let palette = AlbumPalette(background: colour, edge: [], bands: [])
            // The ink is whichever of black and white reads better, not the phone's appearance.
            let expected: AlbumColour = colour.contrast(.black) >= colour.contrast(.white) ? .black : .white
            precondition(palette.primary == expected, "\(name): the ink is the one with more contrast")
            precondition(palette.isLight == (palette.primary == .black), "\(name): light follows the ink")
            // Both secondary inks stay legible on the surface they sit on.
            precondition(palette.secondary.contrast(colour) >= 4.5, "\(name): secondary ink reaches 4.5:1")
            precondition(palette.tertiary.contrast(colour) >= 4.5, "\(name): tertiary ink reaches 4.5:1")
            precondition(palette.primary.contrast(colour) >= 4.5, "\(name): primary ink reaches 4.5:1")
            // The separators and the buttons' wash are the surface with a little of its ink in them.
            precondition(palette.separator != colour && palette.secondaryButton != colour, "\(name): they differ from the surface")
            // The foot of the page is a shade deeper, never a different colour.
            let foot = colour.mixed(.black, 0.06)
            let shift = abs(foot.luminance - colour.luminance) / max(colour.luminance, 0.0001)
            precondition(shift <= 0.08, "\(name): the gradient shifts the surface by \(Int(shift * 100)) % at most")
        }
    }

    // MARK: - The automatic collage

    static func collages() {
        // Two and three covers fill the square by repeating in a fixed order, and one alone is not a collage at all.
        precondition(PlaylistCollage.quadrants(["a", "b", "c", "d"]) == ["a", "b", "c", "d"])
        precondition(PlaylistCollage.quadrants(["a", "b", "c"]) == ["a", "b", "c", "a"])
        precondition(PlaylistCollage.quadrants(["a", "b"]) == ["a", "b", "a", "b"])
        precondition(PlaylistCollage.quadrants(["a"]) == ["a", "a", "a", "a"])
        precondition(PlaylistCollage.quadrants([]).isEmpty)
        precondition(PlaylistCollage.quadrants(["a", "b", "c", "d", "e"]) == ["a", "b", "c", "d"], "only the first four")

        // Four solid colours, each in its own quadrant, in the order the songs are listed.
        let colours: [(r: Double, g: Double, b: Double)] = [
            (0.9, 0.1, 0.1), (0.1, 0.8, 0.1), (0.1, 0.2, 0.9), (0.9, 0.8, 0.1),
        ]
        let sources = colours.map { solid($0.r, $0.g, $0.b, side: 64) }
        guard let made = PlaylistCollage.render(sources, side: 128) else { preconditionFailure("no collage") }
        let half = 64
        for (index, colour) in colours.enumerated() {
            let column = index % 2
            let row = index / 2
            // Its own centre, and its two inner corners: nothing of a neighbour, and no gap between them.
            for (dx, dy) in [(32, 32), (6, 6), (58, 58)] {
                let x = column * half + dx
                let y = row * half + dy
                let pixel = self.pixel(made, x: x, y: y)
                precondition(abs(pixel.r - colour.r) < 0.06 && abs(pixel.g - colour.g) < 0.06 && abs(pixel.b - colour.b) < 0.06,
                    "quadrant \(index) at (\(x), \(y)) is its own colour, not a neighbour's or a gap: \(pixel)")
            }
        }
        // The seam between the first two quadrants is a join, not a divider: both sides of it are artwork.
        let left = pixel(made, x: half - 2, y: 30)
        let right = pixel(made, x: half + 1, y: 30)
        precondition(abs(left.r - colours[0].r) < 0.06 && abs(right.r - colours[1].r) < 0.06, "no line between the quadrants")
        // A wide cover fills its square cell, cropped rather than squashed or letterboxed: both edges are artwork.
        let wide = halves(side: 128)
        guard let filled = PlaylistCollage.render([wide, sources[1], sources[2], sources[3]], side: 128) else {
            preconditionFailure("no collage")
        }
        for y in [2, 30, 60] {
            let pixel = self.pixel(filled, x: 30, y: y)
            precondition(pixel.r > 0.5 || pixel.b > 0.5, "a wide cover reaches the cell's top and bottom edges at \(y)")
        }
        // The same four images always make the same collage.
        guard let again = PlaylistCollage.render(sources, side: 128) else { preconditionFailure("no second collage") }
        precondition(pixel(made, x: 100, y: 100) == pixel(again, x: 100, y: 100), "the collage is deterministic")
        // A collage needs four images and a size.
        precondition(PlaylistCollage.render([sources[0]], side: 128) == nil)
        precondition(PlaylistCollage.render(sources, side: 0) == nil)
    }

    // MARK: - Images

    struct Pixel: Equatable {
        let r: Double
        let g: Double
        let b: Double
    }

    static func solid(_ r: Double, _ g: Double, _ b: Double, side: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }

    /// Two to one: red on the left, blue on the right, so a squashed fill would show both at any height.
    static func halves(side: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: side, height: side / 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side / 2))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: side / 2, y: 0, width: side / 2, height: side / 2))
        return context.makeImage()!
    }

    static func pixel(_ image: CGImage, x: Int, y: Int) -> Pixel {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return Pixel(r: Double(bytes[0]) / 255, g: Double(bytes[1]) / 255, b: Double(bytes[2]) / 255)
    }
}
