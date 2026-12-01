import CoreGraphics
import Foundation

/// The pictures of Paper Harbor, the invented game of the app-install sample: its icon and its store screenshots. A paper
/// boat in a harbour, drawn from its numbers alone (same numbers, same pixels).
///
/// Positions are fractions of the picture (origin bottom left); sizes are fractions of its shorter side.
struct PaperHarborArt {
    enum Light { case sun, moon }

    struct Caption {
        var title: String
        var text: String
    }

    /// Top to bottom.
    var sky: [UInt32]
    /// From the horizon down.
    var sea: [UInt32]
    /// Far to near.
    var hills: [UInt32]
    var light: Light
    var lightColor: UInt32
    var lightCenter: CGPoint
    var lightRadius: CGFloat
    var horizon: CGFloat
    var boatCenter: CGPoint
    var boatSize: CGFloat
    var boatTilt: CGFloat
    /// The lighthouse's lamp is lit, and the houses' windows.
    var isDark = false
    var clouds: [CGPoint] = []
    var cloudAlpha: CGFloat = 0.42
    var gulls: [CGPoint] = []
    var lanterns: [CGPoint] = []
    /// Over a screenshot; none: the icon, which has no village either.
    var caption: Caption?

    /// The picture named `name`; `nil`: it is none of the game's.
    static func named(_ name: String) -> PaperHarborArt? {
        switch name {
        case "game-icon": icon
        case "game-1": dawn
        case "game-2": noon
        case "game-3": night
        default: nil
        }
    }

    private static let icon = PaperHarborArt(
        sky: [0x2E6F9E, 0x6FB7C9, 0xFFD9A0], sea: [0x3E9CA8, 0x14506F], hills: [0x7FA6AE, 0x4F8290],
        light: .sun, lightColor: 0xFFF3C9, lightCenter: CGPoint(x: 0.5, y: 0.60), lightRadius: 0.27,
        horizon: 0.40, boatCenter: CGPoint(x: 0.5, y: 0.40), boatSize: 0.74, boatTilt: 0.05)

    private static let dawn = PaperHarborArt(
        sky: [0x3B4A86, 0xC9738F, 0xFFC48A], sea: [0xE39A86, 0x8A5C85, 0x35386B], hills: [0xA76A8C, 0x7A4F7E, 0x53406F],
        light: .sun, lightColor: 0xFFF0C4, lightCenter: CGPoint(x: 0.5, y: 0.575), lightRadius: 0.15,
        horizon: 0.50, boatCenter: CGPoint(x: 0.47, y: 0.31), boatSize: 0.50, boatTilt: 0.06,
        clouds: [CGPoint(x: 0.20, y: 0.715), CGPoint(x: 0.82, y: 0.755)],
        gulls: [CGPoint(x: 0.28, y: 0.645), CGPoint(x: 0.37, y: 0.67), CGPoint(x: 0.72, y: 0.665)],
        caption: Caption(title: "Set sail at dawn", text: "Fold a boat, catch the tide"))

    private static let noon = PaperHarborArt(
        sky: [0x1F7FC4, 0x63BDE6, 0xD8F3F2], sea: [0x52C3C9, 0x1D8FB0, 0x0C4F84], hills: [0x8CC6B4, 0x57A283, 0x2F7D66],
        light: .sun, lightColor: 0xFFFBE0, lightCenter: CGPoint(x: 0.80, y: 0.755), lightRadius: 0.085,
        horizon: 0.50, boatCenter: CGPoint(x: 0.56, y: 0.30), boatSize: 0.54, boatTilt: -0.07,
        clouds: [CGPoint(x: 0.24, y: 0.745), CGPoint(x: 0.56, y: 0.67), CGPoint(x: 0.95, y: 0.66)], cloudAlpha: 0.92,
        gulls: [CGPoint(x: 0.40, y: 0.695), CGPoint(x: 0.12, y: 0.645)],
        caption: Caption(title: "Sixty harbours", text: "Read the wind, mind the rocks"))

    private static let night = PaperHarborArt(
        sky: [0x0B1030, 0x1C2A5E, 0x4C5A97], sea: [0x3A4E8C, 0x1B2A5F, 0x090F2C], hills: [0x34437F, 0x222F62, 0x141D45],
        light: .moon, lightColor: 0xFDF6DA, lightCenter: CGPoint(x: 0.33, y: 0.715), lightRadius: 0.095,
        horizon: 0.50, boatCenter: CGPoint(x: 0.50, y: 0.31), boatSize: 0.50, boatTilt: 0.04, isDark: true,
        lanterns: [CGPoint(x: 0.68, y: 0.445), CGPoint(x: 0.15, y: 0.395), CGPoint(x: 0.84, y: 0.36), CGPoint(x: 0.13, y: 0.175), CGPoint(x: 0.86, y: 0.15)],
        caption: Caption(title: "Home by moonlight", text: "Light every lantern on the way"))

    func draw(in context: CGContext, bounds: CGRect) {
        let canvas = ArtCanvas(context: context, bounds: bounds)
        let horizonY = canvas.y(horizon)
        drawSky(canvas, above: horizonY)
        drawLight(canvas)
        for cloud in clouds { drawCloud(canvas, at: cloud) }
        drawHills(canvas, above: horizonY)
        for gull in gulls { drawGull(canvas, at: gull) }
        drawSea(canvas, below: horizonY)
        drawBoat(canvas)
        drawFrontWaves(canvas)
        for lantern in lanterns { drawLantern(canvas, at: lantern) }
        if let caption { drawCaption(canvas, caption) }
    }

    // MARK: Sky

    private func drawSky(_ canvas: ArtCanvas, above horizonY: CGFloat) {
        canvas.fill(CGRect(x: canvas.bounds.minX, y: horizonY, width: canvas.bounds.width, height: canvas.bounds.maxY - horizonY), gradient: sky)
        guard isDark else { return }
        // The stars are a linear congruential sequence: the same in every run.
        var seed: UInt32 = 20_011
        func next() -> CGFloat {
            seed = seed &* 1_103_515_245 &+ 12_345
            return CGFloat((seed >> 16) & 0x7FFF) / 32_767
        }
        let lowest = horizonY + canvas.bounds.height * 0.1
        for _ in 0..<110 {
            let star = CGPoint(x: canvas.bounds.minX + next() * canvas.bounds.width, y: lowest + next() * (canvas.bounds.maxY - lowest))
            let radius = canvas.short * (0.0012 + 0.0024 * next())
            canvas.circle(star, radius, SampleImageRenderer.rgb(0xFFFFFF, alpha: 0.25 + 0.6 * next()))
        }
    }

    private func drawLight(_ canvas: ArtCanvas) {
        let center = canvas.point(lightCenter)
        let radius = lightRadius * canvas.short
        canvas.glow(center, radius * 3.4, SampleImageRenderer.rgb(lightColor, alpha: isDark ? 0.28 : 0.55))
        switch light {
        case .sun:
            canvas.circle(center, radius * 1.22, SampleImageRenderer.rgb(lightColor, alpha: 0.35))
            canvas.circle(center, radius, SampleImageRenderer.rgb(lightColor))
        case .moon:
            canvas.circle(center, radius, SampleImageRenderer.rgb(lightColor))
            let craters: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [(-0.35, 0.25, 0.22), (0.3, -0.2, 0.28), (0.15, 0.5, 0.13), (-0.2, -0.5, 0.16)]
            for crater in craters {
                canvas.circle(CGPoint(x: center.x + crater.x * radius, y: center.y + crater.y * radius), crater.size * radius,
                              SampleImageRenderer.rgb(0xD8CDA8, alpha: 0.5))
            }
        }
    }

    private func drawCloud(_ canvas: ArtCanvas, at point: CGPoint) {
        let center = canvas.point(point)
        let unit = canvas.short * 0.044
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: center.x - unit * 2.6, y: center.y - unit * 0.6, width: unit * 5.2, height: unit * 1.2),
                            cornerWidth: unit * 0.6, cornerHeight: unit * 0.6)
        let puffs: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [(-1.1, 0.3, 0.95), (0.35, 0.65, 1.25), (1.45, 0.15, 0.75)]
        for puff in puffs {
            path.addEllipse(in: CGRect(x: center.x + (puff.x - puff.radius) * unit, y: center.y + (puff.y - puff.radius) * unit,
                                       width: puff.radius * 2 * unit, height: puff.radius * 2 * unit))
        }
        canvas.fill(path, SampleImageRenderer.rgb(0xFFFFFF, alpha: cloudAlpha))
    }

    private func drawGull(_ canvas: ArtCanvas, at point: CGPoint) {
        let center = canvas.point(point)
        let span = canvas.short * 0.026
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x - span, y: center.y + span * 0.25))
        path.addQuadCurve(to: center, control: CGPoint(x: center.x - span * 0.45, y: center.y + span * 0.75))
        path.addQuadCurve(to: CGPoint(x: center.x + span, y: center.y + span * 0.25), control: CGPoint(x: center.x + span * 0.45, y: center.y + span * 0.75))
        canvas.stroke(path, SampleImageRenderer.rgb(0xFFFFFF, alpha: 0.85), width: canvas.short * 0.005)
    }

    // MARK: Land

    private func drawHills(_ canvas: ArtCanvas, above horizonY: CGFloat) {
        let shapes: [(height: CGFloat, waves: CGFloat, phase: CGFloat)] = [(0.20, 1.1, 0.4), (0.135, 1.6, 2.2), (0.08, 1.25, 4.3)]
        for (color, shape) in zip(hills, shapes) {
            canvas.fill(canvas.ridge(base: horizonY, height: shape.height * canvas.short, waves: shape.waves, phase: shape.phase),
                        SampleImageRenderer.rgb(color))
        }
        guard caption != nil else { return }
        drawVillage(canvas, horizonY: horizonY)
        drawLighthouse(canvas, horizonY: horizonY)
    }

    /// Small houses at the water's edge.
    private func drawVillage(_ canvas: ArtCanvas, horizonY: CGFloat) {
        let unit = canvas.short * 0.034
        let walls: [UInt32] = isDark ? [0x39477F, 0x424F8A, 0x313E73] : [0xFFF6E6, 0xFBE3C8, 0xF6EFE4]
        let roofs: [UInt32] = isDark ? [0x27325F, 0x2B2C57, 0x27325F] : [0xD9644F, 0x4E7FA8, 0xC98243]
        let lefts: [CGFloat] = [0.055, 0.135, 0.205, 0.29]
        for (index, left) in lefts.enumerated() {
            let wall = CGRect(x: canvas.x(left), y: horizonY, width: unit * 1.45, height: unit * (index % 2 == 0 ? 1.0 : 1.35))
            canvas.rectangle(wall, SampleImageRenderer.rgb(walls[index % walls.count]))
            canvas.polygon([CGPoint(x: wall.minX - unit * 0.16, y: wall.maxY), CGPoint(x: wall.midX, y: wall.maxY + unit * 0.8),
                            CGPoint(x: wall.maxX + unit * 0.16, y: wall.maxY)], SampleImageRenderer.rgb(roofs[index % roofs.count]))
            canvas.rectangle(CGRect(x: wall.midX - unit * 0.18, y: wall.midY - unit * 0.16, width: unit * 0.36, height: unit * 0.36),
                             SampleImageRenderer.rgb(isDark ? 0xFFD27A : 0x6C8798))
        }
    }

    private func drawLighthouse(_ canvas: ArtCanvas, horizonY: CGFloat) {
        let unit = canvas.short * 0.05
        let x = canvas.x(0.885)
        if let rock = hills.last {
            canvas.polygon([CGPoint(x: x - unit * 3.2, y: horizonY), CGPoint(x: x - unit * 1.2, y: horizonY + unit * 0.75),
                            CGPoint(x: x + unit * 1.1, y: horizonY + unit * 0.85), CGPoint(x: x + unit * 3.4, y: horizonY)], SampleImageRenderer.rgb(rock))
        }
        let base = horizonY + unit * 0.7, top = base + unit * 3.6
        let lamp = CGPoint(x: x, y: top + unit * 0.4)
        if isDark {
            canvas.beam(from: lamp, to: CGPoint(x: canvas.bounds.minX, y: lamp.y + unit * 1.5), spread: unit * 2.6,
                        SampleImageRenderer.rgb(0xFFE9AE, alpha: 0.42))
        }
        // The tower narrows; two of its five bands are red.
        func corner(_ side: CGFloat, _ level: CGFloat) -> CGPoint { CGPoint(x: x + side * unit * (0.62 - 0.2 * level), y: base + (top - base) * level) }
        for band in 0..<5 {
            let low = CGFloat(band) / 5, high = CGFloat(band + 1) / 5
            let color: UInt32 = band % 2 == 1 ? (isDark ? 0x8A3B4E : 0xD9564A) : (isDark ? 0xAEB6D6 : 0xFFFDF6)
            canvas.polygon([corner(-1, low), corner(-1, high), corner(1, high), corner(1, low)], SampleImageRenderer.rgb(color))
        }
        canvas.rectangle(CGRect(x: x - unit * 0.6, y: top, width: unit * 1.2, height: unit * 0.14), SampleImageRenderer.rgb(isDark ? 0x141B3C : 0x3A4A5E))
        canvas.rectangle(CGRect(x: x - unit * 0.3, y: top + unit * 0.14, width: unit * 0.6, height: unit * 0.55),
                         SampleImageRenderer.rgb(isDark ? 0xFFE9AE : 0xFFF3C9))
        canvas.polygon([CGPoint(x: x - unit * 0.46, y: top + unit * 0.69), CGPoint(x: x, y: top + unit * 1.25),
                        CGPoint(x: x + unit * 0.46, y: top + unit * 0.69)], SampleImageRenderer.rgb(isDark ? 0x8A3B4E : 0xC2473D))
        if isDark { canvas.glow(lamp, unit * 1.5, SampleImageRenderer.rgb(0xFFE9AE, alpha: 0.75)) }
    }

    // MARK: Sea

    private func drawSea(_ canvas: ArtCanvas, below horizonY: CGFloat) {
        let depth = horizonY - canvas.bounds.minY
        canvas.fill(CGRect(x: canvas.bounds.minX, y: canvas.bounds.minY, width: canvas.bounds.width, height: depth), gradient: sea)
        // The light's path on the water: dashes that widen and fade towards the viewer.
        let rows = 15
        for row in 0..<rows {
            let near = CGFloat(row) / CGFloat(rows)
            let width = canvas.short * (0.16 + 0.20 * near) * (row % 3 == 1 ? 0.62 : 1)
            let height = canvas.short * (0.0045 + 0.005 * near)
            let dash = CGRect(x: canvas.x(lightCenter.x) - width / 2 + canvas.short * 0.03 * sin(CGFloat(row) * 2.1),
                              y: horizonY - canvas.short * 0.016 - near * depth * 0.62, width: width, height: height)
            canvas.fill(CGPath(roundedRect: dash, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil),
                        SampleImageRenderer.rgb(lightColor, alpha: (isDark ? 0.34 : 0.48) * (1 - near * 0.75)))
        }
        for (index, level) in [CGFloat(0.82), 0.64].enumerated() {
            canvas.fill(canvas.water(below: canvas.bounds.minY + depth * level, amplitude: canvas.short * 0.008, length: canvas.short * 0.3,
                                     phase: CGFloat(index) * 1.7 + 0.5), SampleImageRenderer.rgb(0xFFFFFF, alpha: 0.10))
        }
    }

    /// The waves before the boat, its hull in the first.
    private func drawFrontWaves(_ canvas: ArtCanvas) {
        guard let deep = sea.last else { return }
        let waterline = canvas.y(boatCenter.y) - boatSize * canvas.short * 0.15
        let amplitude = canvas.short * 0.014, length = canvas.short * 0.46
        let levels: [(drop: CGFloat, alpha: CGFloat, phase: CGFloat)] = [(0, 0.55, 0.6), (0.10, 0.60, 2.4), (0.21, 0.72, 4.6)]
        for level in levels {
            let y = waterline - level.drop * canvas.short
            canvas.fill(canvas.water(below: y, amplitude: amplitude, length: length, phase: level.phase), SampleImageRenderer.rgb(deep, alpha: level.alpha))
            canvas.stroke(canvas.crest(y: y, amplitude: amplitude, length: length, phase: level.phase),
                          SampleImageRenderer.rgb(0xFFFFFF, alpha: isDark ? 0.22 : 0.42), width: canvas.short * 0.006)
        }
    }

    private func drawLantern(_ canvas: ArtCanvas, at point: CGPoint) {
        let center = canvas.point(point)
        // Nearer ones are larger.
        let unit = canvas.short * (0.012 + 0.05 * (horizon - point.y))
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: center.x + x * unit, y: center.y + y * unit) }
        canvas.glow(center, unit * 5.5, SampleImageRenderer.rgb(0xFFB85C, alpha: 0.55))
        canvas.ellipse(CGRect(x: center.x - unit * 1.6, y: center.y - unit * 1.75, width: unit * 3.2, height: unit * 0.5),
                       SampleImageRenderer.rgb(0xFFD9A0, alpha: 0.35))
        canvas.polygon([at(-1, -1.3), at(-0.72, 1.2), at(0.72, 1.2), at(1, -1.3)], SampleImageRenderer.rgb(0xFFCB7D))
        canvas.polygon([at(-0.5, -1.3), at(-0.3, 0.5), at(0.3, 0.5), at(0.5, -1.3)], SampleImageRenderer.rgb(0xFFF1C9))
    }

    // MARK: Boat

    /// A folded paper boat: the peak behind, two sides that meet in the middle, the fold in front, and a pennant.
    private func drawBoat(_ canvas: ArtCanvas) {
        let context = canvas.context
        let half = boatSize * canvas.short / 2
        let center = canvas.point(boatCenter)
        let paper: [UInt32] = isDark ? [0xE9ECF8, 0xC3CBE6, 0xA3AED2, 0xD7DDF1] : [0xFFFDF5, 0xF1E6D2, 0xDCCBB0, 0xFAF3E3]
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: boatTilt)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * half, y: y * half) }
        func face(_ points: [CGPoint], _ color: UInt32) { canvas.polygon(points, SampleImageRenderer.rgb(color)) }

        // Its shadow on the water.
        canvas.ellipse(CGRect(x: -half * 0.95, y: -half * 0.62, width: half * 1.9, height: half * 0.34), SampleImageRenderer.rgb(sea.last ?? 0, alpha: 0.35))
        // The pennant.
        canvas.rectangle(CGRect(x: -half * 0.014, y: half * 0.76, width: half * 0.028, height: half * 0.36), SampleImageRenderer.rgb(0x8B6B4A))
        face([at(0.014, 1.11), at(0.34, 1.01), at(0.014, 0.89)], 0xE5573F)
        // The inside of the far rim, then the peak.
        face([at(-1, 0.32), at(-0.2, 0.22), at(0, -0.02)], paper[2])
        face([at(1, 0.32), at(0.2, 0.22), at(0, -0.02)], paper[2])
        face([at(0, 0.82), at(-0.42, 0.13), at(0, -0.02)], paper[0])
        face([at(0, 0.82), at(0.42, 0.13), at(0, -0.02)], paper[1])
        // The two sides, and the fold in front.
        face([at(-1, 0.32), at(-0.6, -0.46), at(0, -0.46), at(0, -0.02)], paper[3])
        face([at(1, 0.32), at(0.6, -0.46), at(0, -0.46), at(0, -0.02)], paper[1])
        face([at(0, -0.02), at(-0.34, -0.46), at(0, -0.46)], paper[0])
        face([at(0, -0.02), at(0.34, -0.46), at(0, -0.46)], paper[2])
        for crease in [[at(-1, 0.32), at(0, -0.02), at(1, 0.32)], [at(0, 0.82), at(0, -0.46)]] {
            let path = CGMutablePath()
            path.addLines(between: crease)
            canvas.stroke(path, SampleImageRenderer.rgb(isDark ? 0x7C88B5 : 0xC2AF90, alpha: 0.7), width: half * 0.012)
        }
    }

    // MARK: Words

    private func drawCaption(_ canvas: ArtCanvas, _ caption: Caption) {
        let rect = canvas.bounds.insetBy(dx: canvas.short * 0.05, dy: 0)
        SampleImageRenderer.drawText(canvas.context, caption.title, in: rect, size: canvas.short * 0.092, weight: .heavy, centerY: canvas.y(0.90))
        SampleImageRenderer.drawText(canvas.context, caption.text, in: rect, size: canvas.short * 0.046, weight: .semibold, centerY: canvas.y(0.845))
    }
}

/// A picture being drawn: its context and its measures.
private struct ArtCanvas {
    let context: CGContext
    let bounds: CGRect
    var short: CGFloat { min(bounds.width, bounds.height) }

    func x(_ fraction: CGFloat) -> CGFloat { bounds.minX + fraction * bounds.width }
    func y(_ fraction: CGFloat) -> CGFloat { bounds.minY + fraction * bounds.height }
    func point(_ fraction: CGPoint) -> CGPoint { CGPoint(x: x(fraction.x), y: y(fraction.y)) }

    func circle(_ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        ellipse(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), color)
    }

    func ellipse(_ rect: CGRect, _ color: CGColor) { fill(CGPath(ellipseIn: rect, transform: nil), color) }

    func rectangle(_ rect: CGRect, _ color: CGColor) { fill(CGPath(rect: rect, transform: nil), color) }

    func polygon(_ points: [CGPoint], _ color: CGColor) {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        fill(path, color)
    }

    func fill(_ path: CGPath, _ color: CGColor) {
        paint(color, in: path.boundingBoxOfPath) { opaque in
            context.addPath(path)
            context.setFillColor(opaque)
            context.fillPath()
        }
    }

    func stroke(_ path: CGPath, _ color: CGColor, width: CGFloat) {
        paint(color, in: path.boundingBoxOfPath.insetBy(dx: -width, dy: -width)) { opaque in
            context.addPath(path)
            context.setStrokeColor(opaque)
            context.setLineWidth(max(1, width))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
        }
    }

    /// A translucent colour is painted as an opaque one, in a layer that is translucent. CoreGraphics (macOS 27) mixes up the
    /// translucent colours several threads fill antialiased paths with at the same time, in unrelated contexts: the same
    /// numbers were not always the same pixels.
    private func paint(_ color: CGColor, in rect: CGRect, _ body: (CGColor) -> Void) {
        guard color.alpha < 1, let opaque = color.copy(alpha: 1) else { return body(color) }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(color.alpha)
        context.beginTransparencyLayer(in: rect.insetBy(dx: -2, dy: -2), auxiliaryInfo: nil)
        body(opaque)
        context.endTransparencyLayer()
    }

    /// Top to bottom, evenly spread.
    func fill(_ rect: CGRect, gradient colors: [UInt32]) {
        guard let gradient = Self.gradient(colors.map { SampleImageRenderer.rgb($0) }) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// `color` at `center`, nothing from `radius` on.
    func glow(_ center: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        guard let gradient = Self.gradient([color, color.copy(alpha: 0) ?? color]) else { return }
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    /// A beam of light that widens and fades towards `end`.
    func beam(from start: CGPoint, to end: CGPoint, spread: CGFloat, _ color: CGColor) {
        guard let gradient = Self.gradient([color, color.copy(alpha: 0) ?? color]) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let path = CGMutablePath()
        path.addLines(between: [start, CGPoint(x: end.x, y: end.y + spread), CGPoint(x: end.x, y: end.y - spread)])
        path.closeSubpath()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
    }

    /// Rounded hills over `base`, down to the picture's bottom.
    func ridge(base: CGFloat, height: CGFloat, waves: CGFloat, phase: CGFloat) -> CGPath {
        area { fraction in
            let turn = fraction * waves * 2 * .pi + phase
            return base + height * (0.55 + 0.3 * sin(turn) + 0.15 * sin(turn * 2.3 + 1))
        }
    }

    /// Everything under a wave's crest.
    func water(below y: CGFloat, amplitude: CGFloat, length: CGFloat, phase: CGFloat) -> CGPath {
        area { y + amplitude * sin($0 * bounds.width / max(1, length) * 2 * .pi + phase) }
    }

    func crest(y: CGFloat, amplitude: CGFloat, length: CGFloat, phase: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: outline { y + amplitude * sin($0 * bounds.width / max(1, length) * 2 * .pi + phase) })
        return path
    }

    private func area(_ top: (CGFloat) -> CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: outline(top) + [CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.minY)])
        path.closeSubpath()
        return path
    }

    private func outline(_ top: (CGFloat) -> CGFloat) -> [CGPoint] {
        let steps = 120
        return (0...steps).map { step in
            let fraction = CGFloat(step) / CGFloat(steps)
            return CGPoint(x: bounds.minX + fraction * bounds.width, y: top(fraction))
        }
    }

    private static func gradient(_ colors: [CGColor]) -> CGGradient? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)
    }
}
