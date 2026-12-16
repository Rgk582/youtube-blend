import BlendCore
import SwiftUI

extension Color {
    private static func pair(_ dark: Int, _ light: Int, promote: Bool = false) -> Color {
        Color(
            uiColor: UIColor { traits in
                let high = promote && traits.accessibilityContrast == .high
                let rgb = traits.userInterfaceStyle == .dark ? (high ? 0xFAFAFA : dark) : (high ? 0x141519 : light)
                return UIColor(
                    red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255,
                    alpha: 1)
            })
    }
    static let room = pair(0x101114, 0xF7F8FA)
    static let sheet = pair(0x202126, 0xFFFFFF)
    static let ink = pair(0xFAFAFA, 0x141519)
    static let quiet = pair(0xC1C1C6, 0x50535C, promote: true)
    static let action = pair(0xEAF3F3, 0x19282C)
    static let alert = pair(0xFF9893, 0xA51D2B)
    static let slots = [
        pair(0xFF9B72, 0x983809), pair(0x78E2D2, 0x006458), pair(0xFFDA70, 0x735300), pair(0x9EBEFF, 0x244F9F),
        pair(0xE5AFFF, 0x713894), pair(0xBDEB85, 0x406414), pair(0xFFACCE, 0x9C285F), pair(0x84E4FF, 0x00617C),
    ]
    static func slot(_ i: Int) -> Color { slots[i % slots.count] }
}

extension EnvironmentValues {
    @Entry var gutter: CGFloat = 22
    @Entry var inFlow = false
}

struct ActionStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .headline) private var single: CGFloat = 48
    func makeBody(configuration: Configuration) -> some View {
        let ink: Color = !enabled ? .quiet : primary ? .room : .ink
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: primary ? 54 : 44)
            .foregroundStyle(ink)
            .background {
                GeometryReader { g in
                    let shape = RoundedRectangle(cornerRadius: g.size.height > max(single, 54) ? 16 : g.size.height / 2)
                    shape.fill(enabled ? (primary ? Color.action : .sheet) : .clear)
                        .overlay(
                            shape.strokeBorder(
                                enabled ? Color.quiet : Color(uiColor: .separator),
                                lineWidth: enabled && primary ? 0 : 1)
                        )
                        .overlay(shape.inset(by: 3).strokeBorder(ink, lineWidth: configuration.isPressed ? 2 : 0))
                }
            }.contentShape(Rectangle())
    }
}

struct SectionTitle: View {
    let title: String
    @ScaledMetric(relativeTo: .headline) private var size = 19.0
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.system(size: size, weight: .semibold)).accessibilityAddTraits(.isHeader) }
}

struct Waiting: View {
    let message: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    init(_ message: String) { self.message = message }
    var body: some View {
        VStack(spacing: 12) {
            if !reduce { ProgressView().accessibilityHidden(true) }
            Text(message)
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
    }
}

extension View {
    func page(_ title: String) -> some View {
        scrollContentBackground(.hidden).background(Color.room).foregroundStyle(Color.ink)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
    func heading() -> some View {
        font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
    }
    func danger() -> some View {
        buttonStyle(.plain).foregroundStyle(Color.alert).frame(maxWidth: .infinity, minHeight: 44)
    }
    func announceChanges(_ value: String?) -> some View {
        onChange(of: value) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
    }
}

struct AdaptivePair<Left: View, Right: View>: View {
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder var left: () -> Left
    @ViewBuilder var right: () -> Right
    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !type.isAccessibilitySize {
                HStack(spacing: 8) {
                    left().fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    right().fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                left()
                right()
            }
        }
    }
}
