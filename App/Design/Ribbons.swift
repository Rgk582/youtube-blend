import SwiftUI

private struct Filament: Shape {
    enum Kind: Equatable {
        case group, loom, fold, invitation
    }
    let kind: Kind
    let a, b, u: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let width: CGFloat =
            switch kind {
            case .group: 202
            case .loom: 390
            case .fold: 346
            case .invitation: 100
            }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * rect.width / width, y: y) }
        p.move(to: point(0, a))
        switch kind {
        case .group: p.addCurve(to: point(202, b), control1: point(176 + 28 * u, a), control2: point(18 + 28 * u, b))
        case .loom: p.addCurve(to: point(390, b), control1: point(170 + 46 * u, a), control2: point(220 + 46 * u, b))
        case .fold:
            p.addCurve(to: point(173, b), control1: point(86 + 33 * u, a), control2: point(87 + 33 * u, b))
            p.addCurve(to: point(346, a), control1: point(259 - 33 * u, b), control2: point(260 - 33 * u, a))
        case .invitation:
            p.addCurve(to: point(100, b), control1: point(46 + 22 * u, a), control2: point(54 + 22 * u, b))
        }
        return p
    }
}

struct Weave: View {
    enum Layout {
        case group([CGFloat], Bool)
        case loom(Double)
        case invitation
    }
    let layout: Layout
    let slots: [Int]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    var body: some View {
        Canvas(opaque: true) { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(.room))
            context.blendMode = scheme == .dark ? .screen : .multiply
            let high = contrast == .increased
            let n = CGFloat(slots.count)
            for (index, slot) in slots.enumerated() {
                let i = CGFloat(index)
                let color: Color = mono || slot < 0 ? .quiet : .slot(slot)
                let count = strands
                for j in 0..<count {
                    let u = 2 * CGFloat(j) / CGFloat(count - 1) - 1
                    let line: Filament
                    switch layout {
                    case .group(let centers, let compact):
                        let exit = (centers.last ?? 0) + (compact ? 20 : 36)
                        let d = min(32, 96 / max(1, n - 1))
                        line = Filament(kind: .group, a: centers[index] + 21 * u, b: exit - i * d + 21 * u, u: u)
                    case .loom(let time):
                        let phase = CGFloat(time) / 4.4 + i / n
                        let a = 118 + 82 * (2 * i / max(n - 1, 1) - 1) + 29 * u
                        let b = 118 + 72 * sin(2 * CGFloat.pi * phase) + 29 * u
                        line = Filament(kind: .loom, a: a * size.height / 236, b: b * size.height / 236, u: u)
                    case .invitation:
                        let sign: CGFloat = index == 0 ? 1 : -1
                        line = Filament(
                            kind: .invitation, a: size.height / 2 + sign * 40 + 17 * u,
                            b: size.height / 2 - sign * 17 - 10 * u, u: u)
                    }
                    context.opacity = high ? 1 : 0.82 - 0.50 * u * u
                    context.stroke(line.path(in: rect), with: .color(color), lineWidth: high ? 1.35 : 1.15)
                }
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
    private var strands: Int {
        switch layout {
        case .group: 29
        case .loom: 33
        case .invitation: 17
        }
    }
}

// Each Picks screen owns its rendered bands. Path keys contain no participant data.
@MainActor final class BandCache {
    private var paths: [Int: [Path]] = [:]
    #if DEBUG
        private(set) var renders = 0
    #endif
    private var images: [[Int]: UIImage] = [:]
    private var environment = ""
    private var roster: [UUID] = []
    private var visible: [Bool] = []
    func resetIfNeeded(ids: [UUID], permissions: [Bool]) {
        if ids != roster || permissions != visible {
            images.removeAll()
            roster = ids
            visible = permissions
        }
    }
    func image(width: CGFloat, scale: CGFloat, dark: Bool, high: Bool, slots: [Int]) -> UIImage {
        let size = CGSize(width: width, height: 48)
        let key = "\(width)/\(scale)/\(dark)/\(high)"
        if environment != key {
            paths.removeAll()
            images.removeAll()
            environment = key
        }
        let id = slots.map { $0 % Color.slots.count }
        if let image = images[id] { return image }
        let lanes = slots.count > 8 ? 1 : max(1, slots.count)
        let count = lanes == 1 ? 31 : max(3, Int((30.0 / Double(lanes)).rounded()))
        let geometry = lanes
        if paths[geometry] == nil {
            var lines: [Path] = []
            for i in 0..<lanes {
                for j in 0..<count {
                    let u = 2 * CGFloat(j) / CGFloat(count - 1) - 1
                    let h = 44 / CGFloat(lanes)
                    let a: CGFloat =
                        switch lanes {
                        case 1: 24 + 20 * u
                        case 2: 12 + 24 * CGFloat(i) + 10 * u
                        default: 2 + (CGFloat(i) + 0.5) * h + 0.42 * h * u
                        }
                    lines.append(
                        Filament(kind: .fold, a: a, b: 48 - a, u: u).path(in: CGRect(origin: .zero, size: size)))
                }
            }
            paths[geometry] = lines
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let traits = UITraitCollection {
            $0.userInterfaceStyle = dark ? .dark : .light
            $0.accessibilityContrast = high ? .high : .normal
        }
        func resolved(_ color: Color) -> CGColor { UIColor(color).resolvedColor(with: traits).cgColor }
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let c = renderer.cgContext
            c.setFillColor(resolved(.room))
            c.fill(CGRect(origin: .zero, size: size))
            c.setBlendMode(dark ? .screen : .multiply)
            c.setLineWidth(high ? 1.35 : 1.15)
            let colors = slots.isEmpty ? [resolved(.quiet)] : slots.map { resolved(.slot($0)) }
            for (index, path) in (paths[geometry] ?? []).enumerated() {
                let u = 2 * CGFloat(index % count) / CGFloat(count - 1) - 1
                c.setAlpha(high ? 1 : 0.82 - 0.50 * u * u)
                if colors.count > 8 {
                    let w = width / CGFloat(colors.count)
                    for (i, color) in colors.enumerated() {
                        c.saveGState()
                        c.clip(to: CGRect(x: CGFloat(i) * w, y: 0, width: w, height: 48))
                        c.setStrokeColor(color)
                        c.addPath(path.cgPath)
                        c.strokePath()
                        c.restoreGState()
                    }
                } else {
                    c.setStrokeColor(colors[index / count])
                    c.addPath(path.cgPath)
                    c.strokePath()
                }
            }
        }
        if images.count >= 64 { images.removeAll() }
        images[id] = image
        #if DEBUG
            renders += 1
        #endif
        return image
    }
}

struct PickBand: View {
    let slots: [Int]
    let cache: BandCache
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    var body: some View {
        GeometryReader { g in
            if g.size.width > 0 {
                Image(
                    uiImage: cache.image(
                        width: g.size.width, scale: scale, dark: scheme == .dark, high: contrast == .increased,
                        slots: mono ? [] : slots)
                )
                .resizable()
            }
        }.frame(height: 48).accessibilityHidden(true).allowsHitTesting(false)
    }
}
