import CoreGraphics
import Foundation

/// Finds photo slots from the transparent holes in an overlay, so a designer can ship just overlay.png.
/// Same algorithm as tools/frames/detect_slots.py (spec in docs/FRAMES.md):
/// alpha downsampled to a 512 px long edge, hole = alpha < 128, 4-connected components ≥ 0.5 % of the canvas,
/// the outside background is dropped only when no border pixel is opaque, PCA orientation (|angle| < 1.5° → 0),
/// extents along the principal axes + 1 px bleed per side, reading order.
/// Memory: a ≤ 512 px RGBA scratch copy (freed after reading alpha), an 8-bit alpha buffer and an Int32 label buffer.
func detectSlots(overlay: CGImage) -> [FrameSlot] {
    let longEdge = 512.0
    let scale = longEdge / Double(max(overlay.width, overlay.height))
    let w = max(1, Int((Double(overlay.width) * scale).rounded()))
    let h = max(1, Int((Double(overlay.height) * scale).rounded()))

    // Swift's CGContext needs a colour space, so draw a small RGBA copy (≤ 1 MB) and keep its alpha.
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
        guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .medium
        ctx.draw(overlay, in: CGRect(x: 0, y: 0, width: w, height: h)) // row 0 of the buffer is the top row
        return true
    }
    guard drawn else { return [] }
    let alpha = (0..<(w * h)).map { rgba[$0 * 4 + 3] }
    rgba = []
    let isHole = { (i: Int) in alpha[i] < 128 }

    // 4-connected components with running moments.
    struct Component { var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0, touchesBorder = false }
    var label = [Int32](repeating: -1, count: w * h)
    var components: [Component] = []
    var stack: [Int] = []
    for start in 0..<(w * h) where label[start] < 0 && isHole(start) {
        let id = Int32(components.count)
        var c = Component()
        label[start] = id
        stack.append(start)
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            let px = Double(x) + 0.5, py = Double(y) + 0.5
            c.n += 1; c.sx += px; c.sy += py; c.sxx += px * px; c.syy += py * py; c.sxy += px * py
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { c.touchesBorder = true }
            func visit(_ j: Int) {
                if label[j] < 0 && isHole(j) { label[j] = id; stack.append(j) }
            }
            if x > 0 { visit(i - 1) }
            if x < w - 1 { visit(i + 1) }
            if y > 0 { visit(i - w) }
            if y < h - 1 { visit(i + w) }
        }
        components.append(c)
    }

    let borderHasOpaque = (0..<w).contains { !isHole($0) || !isHole((h - 1) * w + $0) }
        || (0..<h).contains { !isHole($0 * w) || !isHole($0 * w + w - 1) }
    let minArea = 0.005 * Double(w * h)
    let kept = components.indices.filter { components[$0].n >= minArea && (borderHasOpaque || !components[$0].touchesBorder) }

    // Orientation per kept component (arrays indexed by component id; nil = dropped).
    var angle = [Double?](repeating: nil, count: components.count)
    var centre = [(Double, Double)](repeating: (0, 0), count: components.count)
    for k in kept {
        let c = components[k]
        let cx = c.sx / c.n, cy = c.sy / c.n
        let mu20 = c.sxx / c.n - cx * cx, mu02 = c.syy / c.n - cy * cy, mu11 = c.sxy / c.n - cx * cy
        var theta = 0.5 * atan2(2 * mu11, mu20 - mu02) // y down, so positive is clockwise
        while theta > .pi / 4 { theta -= .pi / 2 }
        while theta <= -.pi / 4 { theta += .pi / 2 }
        angle[k] = abs(theta * 180 / .pi) < 1.5 ? 0 : theta
        centre[k] = (cx, cy)
    }

    // Extents along the principal axes, one pass for all components.
    var lo = [(Double, Double)](repeating: (.infinity, .infinity), count: components.count)
    var hi = [(Double, Double)](repeating: (-.infinity, -.infinity), count: components.count)
    let trig = angle.map { t in t.map { (cos($0), sin($0)) } }
    for i in 0..<(w * h) {
        let k = Int(label[i])
        guard k >= 0, let (cs, sn) = trig[k] else { continue }
        let dx = Double(i % w) + 0.5 - centre[k].0, dy = Double(i / w) + 0.5 - centre[k].1
        let u = dx * cs + dy * sn, v = -dx * sn + dy * cs
        lo[k] = (min(lo[k].0, u), min(lo[k].1, v))
        hi[k] = (max(hi[k].0, u), max(hi[k].1, v))
    }

    var slots: [FrameSlot] = kept.map { k in
        let t = angle[k]!, (cx, cy) = centre[k], (u0, v0) = lo[k], (u1, v1) = hi[k]
        let uc = (u0 + u1) / 2, vc = (v0 + v1) / 2
        let X = cx + uc * cos(t) - vc * sin(t), Y = cy + uc * sin(t) + vc * cos(t)
        let sw = u1 - u0 + 1 + 2, sh = v1 - v0 + 1 + 2 // pixel extent + 1 px bleed per side
        let x0 = max(0, (X - sw / 2) / Double(w)), x1 = min(1, (X + sw / 2) / Double(w))
        let y0 = max(0, (Y - sh / 2) / Double(h)), y1 = min(1, (Y + sh / 2) / Double(h))
        func r(_ v: Double, _ places: Double = 100_000) -> Double { (v * places).rounded() / places }
        return FrameSlot(x: r(x0), y: r(y0), width: r(x1 - x0), height: r(y1 - y0), rotation: r(t * 180 / .pi, 100))
    }

    // Reading order: rows grouped within 25 % of the median slot height, then left to right.
    slots.sort { $0.y < $1.y }
    let heights = slots.map(\.height).sorted()
    let tolerance = heights.isEmpty ? 0 : 0.25 * heights[heights.count / 2]
    var rows: [[FrameSlot]] = []
    for s in slots {
        if let top = rows.last?.first?.y, s.y - top <= tolerance { rows[rows.count - 1].append(s) } else { rows.append([s]) }
    }
    return rows.flatMap { $0.sorted { $0.x < $1.x } }
}
