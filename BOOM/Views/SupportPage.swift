import SwiftUI

struct SupportPage: View {
    var body: some View {
        VStack(spacing: 14) {
            banner
            HStack(spacing: 16) {
                SupportCode(title: "支付宝", asset: "SupportAlipay", tint: .boom) {
                    Text("支").font(.system(size: 17, weight: .bold))
                }
                SupportCode(title: "微信支付", asset: "SupportWeChatPay",
                            tint: Color(red: 0.02, green: 0.75, blue: 0.37)) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 14, weight: .bold))
                }
            }
            Text("赞赏完全自愿，不影响任何功能的使用。")
                .miFont(12).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var banner: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("谢谢你喜欢").miFont(21, .semibold)
                    Text(verbatim: "BOOM!")
                        .font(.system(size: 24, weight: .black, design: .rounded).italic())
                        .foregroundStyle(Color(red: 1, green: 0.87, blue: 0))
                        .shadow(color: .black.opacity(0.65), radius: 0, x: 1, y: 2)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text("如果你愿意，可以扫码请我喝杯咖啡。")
                    .miFont(13).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(.vertical, 14)
            Spacer(minLength: 0)
            Image("SupportCoffee").resizable().scaledToFit()
                .frame(width: 150).padding(.vertical, 4).accessibilityHidden(true)
        }
        .padding(.leading, 22).padding(.trailing, 14)
        .background {
            LinearGradient(colors: [Color(red: 0.02, green: 0.30, blue: 0.76), .boom, .cyan],
                           startPoint: .leading, endPoint: .trailing)
                .overlay {
                    Canvas { context, size in
                        var dots = Path()
                        for row in 0...Int(size.height / 8) {
                            for x in stride(from: size.width / 2, through: size.width, by: 10) {
                                let radius = 3 * (2 * x / size.width - 1)
                                let center = CGPoint(x: x + CGFloat(row % 2) * 5, y: CGFloat(row * 8))
                                dots.addEllipse(in: CGRect(origin: center, size: .zero)
                                    .insetBy(dx: -radius, dy: -radius))
                            }
                        }
                        context.fill(dots, with: .color(.black.opacity(0.18)))
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct SupportCode<Mark: View>: View {
    let title: String
    let asset: String
    let tint: Color
    @ViewBuilder var mark: () -> Mark
    @State private var hovered = false
    @State private var enlarged = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        Button { enlarged.toggle() } label: {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    mark()
                        .foregroundStyle(.white)
                        .frame(width: 25, height: 25)
                        .background(tint, in: RoundedRectangle(cornerRadius: 7))
                    Text(title).miFont(15, .semibold)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(hovered ? tint : .secondary)
                }
                .frame(width: 200)
                code(size: 200)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(tint.opacity(scheme == .dark ? 0.14 : 0.08), in: shape)
            .overlay(shape.strokeBorder(tint.opacity(hovered ? 0.65 : 0.2), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("放大" + title + "赞赏二维码")
        .help("点击放大" + title + "二维码")
        .popover(isPresented: $enlarged) {
            VStack(spacing: 12) {
                HStack {
                    Text("用" + title + "扫码赞赏").miFont(16, .semibold)
                    Spacer()
                    Button { enlarged = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.glass).buttonBorderShape(.circle)
                        .accessibilityLabel("关闭")
                }
                code(size: 352).accessibilityLabel(title + "赞赏二维码")
            }
            .frame(width: 352).padding(18)
            .onExitCommand { enlarged = false }
        }
    }

    private func code(size: CGFloat) -> some View {
        // Both 416 px captures have a centered 348 px code. Replace the outer
        // 24 px (rounded corners and account text) with a clean white margin.
        let crop = size * 368 / 416
        return Image(asset).resizable().interpolation(.none)
            .frame(width: size, height: size)
            .frame(width: crop, height: crop).clipped()
            .frame(width: size, height: size)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
    }
}
