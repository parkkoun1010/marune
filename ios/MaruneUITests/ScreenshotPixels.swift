import XCTest

/// Reads the colors a screenshot shows, for what accessibility cannot see: a drawn line, a fill.
extension XCUIScreenshot {
    /// The pixels inside `rect`, given in points of the app's frame, for which `matches` holds.
    func pixelCount(in rect: CGRect, where matches: (_ red: Int, _ green: Int, _ blue: Int) -> Bool) -> Int {
        let image = self.image
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width
        let height = cgImage.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = CGFloat(width) / image.size.width
        let minX = max(Int(rect.minX * scale), 0)
        let maxX = min(Int(rect.maxX * scale), width)
        let minY = max(Int(rect.minY * scale), 0)
        let maxY = min(Int(rect.maxY * scale), height)
        guard minX < maxX, minY < maxY else { return 0 }
        var count = 0
        for y in minY..<maxY {
            for x in minX..<maxX {
                let offset = (y * width + x) * 4
                if matches(Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2])) {
                    count += 1
                }
            }
        }
        return count
    }

    /// The mean color inside `rect`, in points, as 0–255 components.
    func meanColor(in rect: CGRect) -> (red: Double, green: Double, blue: Double) {
        var total = (red: 0.0, green: 0.0, blue: 0.0)
        let count = pixelCount(in: rect) { red, green, blue in
            total.red += Double(red)
            total.green += Double(green)
            total.blue += Double(blue)
            return true
        }
        guard count > 0 else { return (0, 0, 0) }
        return (total.red / Double(count), total.green / Double(count), total.blue / Double(count))
    }

    /// Whether the text inside `rect` is drawn in `secondary` (#9E9EC2) and not in the text color
    /// (#F2F0FD): some of it shows, and no pixel is as bright as the text color. A footer or a note
    /// that is not styled is drawn in the text color, since `maruneListCanvas()` sets it for the list.
    func isSecondaryText(in rect: CGRect) -> Bool {
        let shown = pixelCount(in: rect) { red, _, blue in red > 100 && blue > 130 }
        let bright = pixelCount(in: rect) { red, green, _ in red > 215 && green > 215 }
        return shown > 0 && bright == 0
    }

    /// Pixels of the current-time amber, #FFB24C, inside `rect`.
    func amberPixelCount(in rect: CGRect) -> Int {
        pixelCount(in: rect) { red, green, blue in
            red > 225 && (145...215).contains(green) && (40...120).contains(blue)
        }
    }
}

/// How 관리 draws a 카테고리's icon tile: its color as a 프로젝트 할 일 block fills it, at 0.80 over midnight
/// (#05081A). `overMidnight` gives such a color in 0–255 components, to look for in a screenshot.
func overMidnight(_ color: (Double, Double, Double), _ alpha: Double = 0.80) -> (Double, Double, Double) {
    (alpha * color.0 + (1 - alpha) * 5.1, alpha * color.1 + (1 - alpha) * 7.65, alpha * color.2 + (1 - alpha) * 25.5)
}

/// The colors a 카테고리 can have in the UI fixtures, in 0–255: the first four presets, and the gray
/// (#636366) that 관리 draws for no color.
enum CategoryColors {
    static let blue = (27.0, 118.0, 231.0)
    static let orange = (199.0, 64.0, 7.0)
    static let green = (6.0, 125.0, 77.0)
    static let orchid = (173.0, 81.0, 167.0)
    static let noColor = (99.0, 99.0, 102.0)
}

extension XCUIScreenshot {
    /// The pixels inside `rect`, in points, that are within `tolerance` of `color` in every channel.
    func pixelCount(near color: (Double, Double, Double), in rect: CGRect, tolerance: Double = 12) -> Int {
        pixelCount(in: rect) { red, green, blue in
            abs(Double(red) - color.0) <= tolerance
                && abs(Double(green) - color.1) <= tolerance
                && abs(Double(blue) - color.2) <= tolerance
        }
    }
}

extension XCUIElement {
    /// The color of the 40pt icon tile at the top left of this button (`LifeAreaIconField`), read on the
    /// screen from a 4pt patch near the tile's corner, clear of its glyph and the chevron badge.
    var tileFill: (red: Double, green: Double, blue: Double) {
        let patch = CGRect(x: frame.minX + 5, y: frame.minY + 5, width: 4, height: 4)
        return XCUIScreen.main.screenshot().meanColor(in: patch)
    }

    /// Whether `tileFill` is `color`, a 카테고리's color at 0.80 over midnight (`overMidnight`), give or
    /// take `tolerance` in each channel.
    func hasTileFill(_ color: (Double, Double, Double), tolerance: Double = 14) -> Bool {
        let fill = tileFill
        return abs(fill.red - color.0) <= tolerance
            && abs(fill.green - color.1) <= tolerance
            && abs(fill.blue - color.2) <= tolerance
    }
}
