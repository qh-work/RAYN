import SwiftUI

private struct RAYNLayoutScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var raynLayoutScale: CGFloat {
        get { self[RAYNLayoutScaleKey.self] }
        set { self[RAYNLayoutScaleKey.self] = newValue }
    }
}

enum RAYNLayout {
    static func scale(for size: CGSize, viewingDistance: ViewingDistance) -> CGFloat {
        let canvas = min(size.width / 1920, size.height / 1080)
        return max(0.5, canvas * viewingDistance.scale)
    }
}

extension Color {
    static let raynGold = Color(hex: 0xFFDC99)
    static let raynIce = Color(hex: 0xA9E2FF)
    static let raynMint = Color(hex: 0x8CDEBD)
    static let raynInk = Color(hex: 0x122338)
}

private struct TVType: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @Environment(\.raynLayoutScale) private var scale
    @Environment(\.legibilityWeight) private var legibility

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: legibility == .bold ? .semibold : weight))
    }
}

extension View {
    func tvType(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(TVType(size: size, weight: weight))
    }

    func singleLine(_ minimum: CGFloat = 0.72) -> some View {
        lineLimit(1).minimumScaleFactor(minimum).allowsTightening(true)
    }
}

struct Rule: View {
    var vertical = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Rectangle()
            .fill(.white.opacity(contrast == .increased ? 0.58 : 0.23))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}

struct WeatherRangeBar: View {
    let start: Double
    let end: Double
    let marker: Double?
    let colors: [Color]

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - 8)
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.24)).frame(height: 8)
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: width * max(0, end - start) + 8, height: 8)
                    .offset(x: width * start)
                if let marker {
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(Color.raynInk, lineWidth: 2))
                        .frame(width: 16, height: 16)
                        .offset(x: width * marker - 4)
                }
            }
            .frame(height: geometry.size.height)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

extension WeatherRangeBar {
    init(day: DailyForecastPoint, range: PlotScale, current: Double?) {
        self.init(
            start: range.fraction(day.low), end: range.fraction(day.high),
            marker: current.map { range.fraction(min(day.high, max(day.low, $0))) },
            colors: [Color(hex: HomeForecast.temperatureTint(day.low)),
                     Color(hex: HomeForecast.temperatureTint(day.high))]
        )
    }
}

struct RAYNWordmark: View {
    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().frame(width: 5, height: 29).rotationEffect(.degrees(29))
                }
            }
            .padding(.horizontal, 6)
            Text(verbatim: AppConfiguration.productName)
                .font(.system(size: 31, weight: .semibold)).tracking(5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: AppConfiguration.displayName))
    }
}

/// The ring follows the native focus environment, independently of selection.
/// A large panel never turns white or jumps in size as the remote moves.
struct FocusButtonStyle: ButtonStyle {
    var radius: CGFloat = 18
    var inset: CGFloat = -8
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        FocusSurface(label: configuration.label, isPressed: configuration.isPressed,
                     radius: radius, inset: inset, filled: filled)
    }

    private struct FocusSurface: View {
        let label: ButtonStyleConfiguration.Label
        let isPressed: Bool
        let radius: CGFloat
        let inset: CGFloat
        let filled: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous).inset(by: inset)
            label
                .contentShape(Rectangle())
                .background {
                    if focused || filled {
                        shape.fill(reduceTransparency ? Color.raynInk : Color.white.opacity(focused ? 0.15 : 0.07))
                    }
                }
                .overlay {
                    if focused {
                        shape.strokeBorder(.white, lineWidth: contrast == .increased ? 5 : 3)
                    }
                }
                .opacity(!enabled ? 0.42 : isPressed ? 0.64 : 1)
        }
    }
}

struct ActionLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .tvType(25, .medium)
            .singleLine()
            .padding(.horizontal, 25)
            .frame(minHeight: 62)
    }
}

struct DisclosureMark: View {
    var body: some View {
        Image(systemName: "chevron.right").tvType(19, .semibold)
            .foregroundStyle(.white.opacity(0.68)).accessibilityHidden(true)
    }
}

struct WeatherSymbol: View {
    let code: Int
    let isDay: Bool
    var size: CGFloat = 38
    var visibility: Double? = nil
    @Environment(\.raynLayoutScale) private var scale

    var body: some View {
        Image(systemName: WeatherCodeMapper.symbol(for: code, isDay: isDay, visibility: visibility))
            .resizable()
            .symbolRenderingMode(.multicolor)
            .scaledToFit()
            .foregroundStyle(code <= 1 && isDay && (visibility ?? 5) >= 5 ? Color.raynGold : Color.white)
            .frame(width: size * scale, height: size * scale)
            .accessibilityLabel(Text(WeatherCodeMapper.description(for: code, isDay: isDay, visibility: visibility)))
    }
}

struct TemperatureText: View {
    let value: Double
    let unit: TemperatureUnit
    var fontSize: CGFloat = 220

    var body: some View {
        Text(value.degrees(unit))
            .tvType(fontSize, .thin)
            .singleLine(0.61)
            .contentTransition(.identity)
    }
}

struct MetricTile: View {
    let symbol: String
    let title: String
    let value: String
    var accent: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(accent).accessibilityHidden(true)
                Text(L10n.string(title)).foregroundStyle(.white.opacity(0.76))
            }
            .tvType(24, .medium)
            Text(value).tvType(36, .medium).monospacedDigit()
        }
        .singleLine()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PageHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 32) {
            Text(title).tvType(48, .semibold).layoutPriority(1)
            Spacer(minLength: 0)
            if let detail { Text(detail).tvType(26).foregroundStyle(.white.opacity(0.76)) }
        }
        .singleLine()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct DataFreshnessLabel: View {
    let updatedAt: Date
    let fetchedAt: Date?
    let clock: WeatherClock

    var body: some View {
        HStack(spacing: 16) {
            Text("Updated \(clock.time(updatedAt))")
            if let fetchedAt {
                Circle().frame(width: 5, height: 5).accessibilityHidden(true)
                Text("Checked \(clock.time(fetchedAt))")
            }
        }
        .monospacedDigit()
        .singleLine()
        .accessibilityElement(children: .combine)
    }
}

/// All full-screen detail pages share the same safe margins and close target.
/// Parent timelines can keep supplying fresh observations through AppState.
struct DetailPage<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @FocusState private var closeFocused: Bool
    @Environment(AppState.self) private var appState

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 32) {
                HStack(spacing: 28) {
                    Text(title).tvType(50, .semibold).singleLine().accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).tvType(28).singleLine().foregroundStyle(.white.opacity(0.73)) }
                    Spacer()
                    Button { dismiss() } label: {
                        ActionLabel(title: String(localized: "Close"), symbol: "xmark")
                    }
                    .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
                    .focused($closeFocused)
                    .accessibilityIdentifier("detail-close")
                }
                .focusSection()
                Rule()
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, geometry.size.width * 0.054)
            .padding(.vertical, geometry.size.height * 0.058)
            .environment(\.raynLayoutScale, RAYNLayout.scale(for: geometry.size, viewingDistance: appState.settings.viewingDistance))
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .background(Color(hex: 0x0C1B2C).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .defaultFocus($closeFocused, true)
        .onExitCommand { dismiss() }
    }
}

private struct RotationSuspension: ViewModifier {
    let overlay: BroadcastNavigator.Overlay
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content
            .onAppear { appState.navigator.setOverlay(overlay, presented: true) }
            .onDisappear { appState.navigator.setOverlay(overlay, presented: false) }
    }
}

extension View {
    func pausesRotation(_ overlay: BroadcastNavigator.Overlay) -> some View {
        modifier(RotationSuspension(overlay: overlay))
    }
}
