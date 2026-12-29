import CoreText
import SwiftUI

enum ReaderPageNumberStyle: String, CaseIterable {
    case blackCapsule, glassCapsule, outlined

    var title: LocalizedStringKey {
        switch self {
        case .blackCapsule: "黑色胶囊"
        case .glassCapsule: "液态玻璃"
        case .outlined: "仅页码描边"
        }
    }
}

enum ReaderPageNumberWeight: String, CaseIterable {
    case regular, medium, semibold, bold

    var title: LocalizedStringKey {
        switch self {
        case .regular: "常规"
        case .medium: "中等"
        case .semibold: "半粗"
        case .bold: "粗体"
        }
    }

    func font(size: CGFloat) -> NSFont {
        let (name, weight): (String, NSFont.Weight) = switch self {
        case .regular: ("Regular", .regular)
        case .medium: ("Medium", .medium)
        case .semibold: ("Demibold", .semibold)
        case .bold: ("Bold", .bold)
        }
        return NSFont(name: "MiSans-" + name, size: size) ?? .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

struct ReaderPageNumberPreferences: DynamicProperty {
    static let fontSizes = 8.0...32.0
    static let lineWidths = 0.0...4.0

    @AppStorage("readerPageNumberStyle") var style = ReaderPageNumberStyle.blackCapsule
    @AppStorage("readerPageNumberColor") var textColor = 0xFFFFFF
    @AppStorage("readerPageNumberOutlineColor") var outlineColor = 0x000000
    @AppStorage("readerPageNumberFontSize") var fontSize = 12.0
    @AppStorage("readerPageNumberWeight") var weight = ReaderPageNumberWeight.semibold
    @AppStorage("readerPageNumberOutlineWidth") var outlineWidth = 1.5

    var appearance: ReaderPageNumberAppearance {
        ReaderPageNumberAppearance(style: style, textColor: textColor, outlineColor: outlineColor,
                                   fontSize: fontSize, weight: weight, outlineWidth: outlineWidth)
    }
}

struct ReaderPageNumberAppearance: Hashable {
    let style: ReaderPageNumberStyle
    let textColor: Int
    let outlineColor: Int
    let fontSize: Double
    let weight: ReaderPageNumberWeight
    let outlineWidth: Double

    static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

struct ReaderPageNumberControls: View {
    private var preferences = ReaderPageNumberPreferences()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("页码样式", selection: preferences.$style) {
                ForEach(ReaderPageNumberStyle.allCases, id: \.self) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.menu)
            if preferences.style == .outlined {
                PageNumberColorRow("页码颜色", selection: preferences.$textColor)
                measurement("页码字号", value: preferences.$fontSize,
                            range: ReaderPageNumberPreferences.fontSizes, step: 1)
                Picker("页码字重", selection: preferences.$weight) {
                    ForEach(ReaderPageNumberWeight.allCases, id: \.self) { weight in
                        Text(weight.title).tag(weight)
                    }
                }
                .pickerStyle(.menu)
                measurement("描边粗细", value: preferences.$outlineWidth,
                            range: ReaderPageNumberPreferences.lineWidths, step: 0.25)
                if preferences.outlineWidth > 0 {
                    PageNumberColorRow("描边颜色", selection: preferences.$outlineColor)
                }
            }
        }
        .controlSize(.small)
    }

    private func measurement(_ label: LocalizedStringKey, value: Binding<Double>,
                             range: ClosedRange<Double>, step: Double) -> some View {
        HStack(spacing: 8) {
            Text(label).fixedSize()
            Slider(value: value, in: range, step: step).accessibilityLabel(label)
            Text(value.wrappedValue, format: .number.precision(.fractionLength(0...2)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }
}

private struct PageNumberColorRow: View {
    private static let swatches = [0xFFFFFF, 0x000000, 0xFFD54F, 0xF35C61, 0x5EA8FF, 0x76D69E]

    let title: LocalizedStringKey
    @Binding var selection: Int
    @State private var hex: String

    init(_ title: LocalizedStringKey, selection: Binding<Int>) {
        self.title = title
        _selection = selection
        _hex = State(initialValue: Self.hexString(selection.wrappedValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            HStack(spacing: 6) {
                ForEach(Self.swatches, id: \.self) { color in
                    Button { setColor(color) } label: {
                        Circle()
                            .fill(Color(nsColor: ReaderPageNumberAppearance.color(color)))
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.45)))
                            .frame(width: 18, height: 18)
                            .padding(2)
                            .background {
                                if selection == color { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: Self.hexString(color)))
                    .accessibilityAddTraits(selection == color ? .isSelected : [])
                }
                TextField(title, text: $hex, prompt: Text(verbatim: "#RRGGBB"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Self.parse(hex) == nil && !hex.isEmpty ? Color.red : Color.primary)
                    .frame(width: 78)
                    .onChange(of: hex) {
                        if let color = Self.parse(hex), color != selection { selection = color }
                    }
                    .onSubmit { setColor(Self.parse(hex) ?? selection) }
            }
        }
        .onChange(of: selection) {
            if Self.parse(hex) != selection { hex = Self.hexString(selection) }
        }
    }

    private func setColor(_ color: Int) {
        selection = color
        hex = Self.hexString(color)
    }

    private static func parse(_ hex: String) -> Int? {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return Int(digits, radix: 16)
    }

    private static func hexString(_ rgb: Int) -> String { String(format: "#%06X", rgb & 0xFFFFFF) }
}

struct ReaderPageNumber: View {
    @Environment(\.typeScale) private var typeScale
    let index: Int
    let appearance: ReaderPageNumberAppearance

    var body: some View {
        let number = (index + 1).formatted()
        Group {
            switch appearance.style {
            case .blackCapsule:
                caption(number, color: .white)
                    .background(.black.opacity(0.62), in: Capsule())
            case .glassCapsule:
                caption(number, color: .black)
                    .boomGlassEffect(in: Capsule())
                    .environment(\.colorScheme, .light)
            case .outlined:
                outlined(number).padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .padding(12)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func caption(_ number: String, color: Color) -> some View {
        Text(number)
            .miFont(12, .semibold).monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func outlined(_ number: String) -> some View {
        let size = appearance.fontSize * typeScale
        let stroke = appearance.outlineWidth * typeScale
        let font = appearance.weight.font(size: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: number, attributes: [
            .font: font,
            .foregroundColor: ReaderPageNumberAppearance.color(appearance.textColor),
            .strokeColor: ReaderPageNumberAppearance.color(appearance.outlineColor),
            .strokeWidth: -100 * stroke / size
        ]))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let inset = ceil(max(1, stroke))
        let baseline = inset + descent
        return Canvas { context, canvas in
            context.withCGContext { cg in
                cg.translateBy(x: inset, y: canvas.height - baseline)
                cg.scaleBy(x: 1, y: -1)
                cg.textMatrix = .identity
                cg.textPosition = .zero
                CTLineDraw(line, cg)
            }
        }
        .frame(width: ceil(width) + 2 * inset, height: ceil(ascent + descent) + 2 * inset)
    }
}
