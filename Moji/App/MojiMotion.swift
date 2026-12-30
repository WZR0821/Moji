import SwiftUI
import UIKit

@propertyWrapper struct MojiMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(PlanSettingsKeys.inkMotionLevel, store: SharedPersistence.sharedDefaults) private var raw =
        InkMotionLevel.full.rawValue
    var wrappedValue: InkMotionLevel { reduced ? .off : InkMotionLevel(rawValue: raw) ?? .full }
}
extension InkMotionLevel {
    func ease(_ seconds: Double) -> Animation? {
        switch self {
        case .off: return nil
        case .reduced: return .easeOut(duration: min(seconds, 0.15))
        case .full: return .easeInOut(duration: seconds)
        }
    }
}

@MainActor enum MojiEntrance {
    static var pages = Set<String>()
    static func first(_ page: String) -> Bool { pages.insert(page).inserted }
}
struct MojiFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, v in v }
    }
}
extension View {
    func inkFrame(_ key: String, in space: String) -> some View {
        background(
            GeometryReader { p in Color.clear.preference(key: MojiFrames.self, value: [key: p.frame(in: .named(space))])
            })
    }
}
struct InkArc: Shape {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.midY))
        p.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY), radius: max(rect.width, rect.height),
            startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * Double(amount)), clockwise: false)
        p.closeSubpath()
        return p
    }
}
struct InkFlight: View {
    let from: CGPoint
    let to: CGPoint
    let start: Date
    let duration: Double
    var circle = false
    var body: some View {
        TimelineView(.animation) { tick in
            let t = min(1, max(0, tick.date.timeIntervalSince(start) / duration))
            let u = 1 - pow(1 - t, 2)
            let x = from.x + (to.x - from.x) * u + (circle ? 46 : 0) * sin(.pi * t)
            let y = from.y + (to.y - from.y) * t * t
            Group {
                if circle {
                    Circle().stroke(lineWidth: 1.8).frame(width: 18, height: 18)
                } else {
                    Image("InkBrushTip").renderingMode(.template).resizable().frame(
                        width: 15, height: 20 + sin(t * .pi) * 48)
                }
            }.opacity(t >= 1 ? 0 : 1).position(x: x, y: y)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - Floating controls
// Use the system's own bars and sheet frames on iOS 26. Keep material and
// contrast decisions out of the pages, including the iOS 17 paper fallback.
@MainActor enum MojiBars {
    static func configure() {
        if #available(iOS 26, *) { return }
        let tabs = UITabBarAppearance()
        tabs.configureWithTransparentBackground()
        tabs.backgroundColor = UIColor { traits in
            let solid = traits.accessibilityContrast == .high || UIAccessibility.isReduceTransparencyEnabled
            return UIColor(Color.planBackground).resolvedColor(with: traits).withAlphaComponent(solid ? 1 : 0.88)
        }
        tabs.shadowColor = UIColor(Color.planPrimary.opacity(0.18))
        let label = UITabBarItemAppearance()
        label.normal.iconColor = UIColor(Color.planSecondary)
        label.normal.titleTextAttributes = [.foregroundColor: UIColor(Color.planSecondary)]
        label.selected.iconColor = UIColor(Color.planPrimary)
        label.selected.titleTextAttributes = [.foregroundColor: UIColor(Color.planPrimary)]
        tabs.stackedLayoutAppearance = label
        tabs.inlineLayoutAppearance = label
        tabs.compactInlineLayoutAppearance = label
        UITabBar.appearance().standardAppearance = tabs
        UITabBar.appearance().scrollEdgeAppearance = tabs

        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.shadowColor = .clear
        bar.titleTextAttributes = [.foregroundColor: UIColor(Color.planPrimary)]
        bar.largeTitleTextAttributes = bar.titleTextAttributes
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
    }
}

private struct PaperAppearance: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) var reduce
    @Environment(\.colorSchemeContrast) var contrast
    var solid: Bool { reduce || contrast == .increased }
    // planCard has its own alpha. Start from opaque paper so solid really is solid.
    var fill: Color { Color.planBackground.opacity(solid ? 1 : 0.88) }
    var edge: Color { Color.planPrimary.opacity(contrast == .increased ? 0.7 : 0.2) }
}

struct MojiTabSurface: ViewModifier {
    private var paper = PaperAppearance()
    func body(content: Content) -> some View {
        // Change only the preference, not the tab identity or its scroll position.
        content.background {
            if paper.solid {
                Color.clear.toolbarBackground(Color.planBackground, for: .tabBar)
                    .toolbarBackground(.visible, for: .tabBar)
            }
        }
    }
}

struct MojiGlassGroup<Content: View>: View {
    private var paper = PaperAppearance()
    let content: () -> Content
    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }
    @ViewBuilder var body: some View {
        if #available(iOS 26, *), !paper.solid {
            GlassEffectContainer(spacing: 4) { content() }
        } else {
            content()
        }
    }
}

private struct PaperActionStyle: ButtonStyle {
    let fill: Color
    let edge: Color
    let height: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.planPrimary)
            .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: height)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(edge, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}

struct MojiFloatingAction: ViewModifier {
    private var paper = PaperAppearance()
    private let height: CGFloat
    init(height: CGFloat = 51) { self.height = height }
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), !paper.solid {
            content.buttonStyle(.glass).controlSize(.large).buttonBorderShape(.capsule)
        } else {
            content.buttonStyle(PaperActionStyle(fill: paper.fill, edge: paper.edge, height: height))
        }
    }
}

struct MojiPaperTools: ViewModifier {
    private var paper = PaperAppearance()
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        if #available(iOS 26, *), !paper.solid {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(paper.fill, in: shape).overlay(shape.strokeBorder(paper.edge, lineWidth: 1))
        }
    }
}

struct MojiToolButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.58 : 1)
    }
}
