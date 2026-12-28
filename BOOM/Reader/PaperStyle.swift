import SwiftUI

private enum PaperDefaults {
    static let grain = 0.72
    static let warmth = 0.42
    static let spine = 0.56
    static let bend = 0.48
}

// Persisted IDs also select the surface model in Paper.metal.
enum PaperTexture: Int, CaseIterable {
    case comic = 0, coated = 1, newsprint = 2, recycled = 3, washi = 4, linen = 5

    var label: String {
        switch self {
        case .comic: "漫画纸"
        case .coated: "铜版纸"
        case .newsprint: "新闻纸"
        case .recycled: "再生纸"
        case .washi: "和纸"
        case .linen: "布纹纸"
        }
    }

    private static let shortFibers = Shader.Argument.image(Image("PaperGrain"))
    private static let longFibers = Shader.Argument.image(Image("WashiGrain"))
    var fibers: Shader.Argument { self == .washi ? Self.longFibers : Self.shortFibers }

    func finish(grain: Double, warmth: Double, scale: Double = 1) -> Shader.Argument {
        .float4(grain, warmth, Double(rawValue), scale)
    }
}

struct PaperStyle: DynamicProperty {
    @AppStorage("paperTexture") var texture = PaperTexture.comic
    @AppStorage("paperSimulation") var enabled = true
    @AppStorage("paperGrain") var grain = PaperDefaults.grain
    @AppStorage("paperWarmth") var warmth = PaperDefaults.warmth
    @AppStorage("paperSpine") var spine = PaperDefaults.spine
    @AppStorage("paperBend") var bend = PaperDefaults.bend

    func finish(scale: CGFloat = 1) -> Shader.Argument {
        texture.finish(grain: enabled ? grain : -1, warmth: warmth, scale: Double(scale))
    }

    func backdrop(_ content: some View) -> some View {
        content.colorEffect(ShaderLibrary.flatPaper(.float(0), finish(), texture.fibers), isEnabled: enabled)
    }

    // The paginated reader scales the finished sheet. Continuous mode resizes
    // the image itself, so only that mode needs a matching texture scale.
    @ViewBuilder func surface(_ image: Image, page: Int, side: Int = 0, textureScale: CGFloat = 1,
                              monochromeStrength: Double? = nil) -> some View {
        let artwork = image.resizable().scaledToFit()
            .modifier(MangaMonochromeEffect(strength: monochromeStrength))
        if !enabled {
            artwork
        } else if monochromeStrength != nil {
            // Rasterize the black-and-white artwork before printing it on tinted stock.
            printSurface(artwork.drawingGroup(colorMode: .nonLinear), page: page, side: side, scale: textureScale)
        } else {
            printSurface(artwork, page: page, side: side, scale: textureScale)
        }
    }

    @ViewBuilder private func printSurface(_ artwork: some View, page: Int, side: Int, scale: CGFloat) -> some View {
        if side == 0 {
            artwork.colorEffect(ShaderLibrary.flatPaper(.float(Float(page)), finish(scale: scale), texture.fibers))
                .clipped()
        } else {
            artwork.layerEffect(ShaderLibrary.boundPaper(.boundingRect, .float(Float(page)),
                                finish(scale: scale), texture.fibers, .float(Float(side)), .float(spine), .float(bend)),
                                maxSampleOffset: CGSize(width: 4, height: 0))
                .clipped()
        }
    }
}

struct PaperOptions: View {
    var style = PaperStyle()
    let mode: DisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Toggle("纸质书模拟", isOn: style.$enabled)
                .toggleStyle(.switch).miFont(15, .semibold)
            Text("纸色和纹理会即时应用到正文和阅读背景。")
                .miFont(11).foregroundStyle(.secondary)
            Divider()
            VStack(alignment: .leading, spacing: 13) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(PaperTexture.allCases, id: \.self) { texture in
                        swatch(texture)
                    }
                }
                slider("纹理强度", style.$grain)
                slider("纸色暖度", style.$warmth)
                if mode == .spread {
                    slider("书脊阴影", style.$spine)
                        .preferenceReveal()
                    slider("纸面弧度", style.$bend)
                        .preferenceReveal()
                }
            }.disabled(!style.enabled)
                .animatePreferenceReveal(mode)
            HStack {
                Spacer()
                Button("恢复默认") {
                    style.texture = .comic
                    style.grain = PaperDefaults.grain
                    style.warmth = PaperDefaults.warmth
                    style.spine = PaperDefaults.spine
                    style.bend = PaperDefaults.bend
                }.buttonStyle(.glassCapsule)
            }
        }
        .padding(.vertical, 4)
    }

    private func swatch(_ texture: PaperTexture) -> some View {
        let selected = texture == style.texture
        let shape = RoundedRectangle(cornerRadius: 10)
        // A magnified sample stays recognizable even with the page grain turned down.
        let finish = texture.finish(grain: 1, warmth: style.warmth, scale: 1.8)
        return Button {
            style.texture = texture
        } label: {
            shape.fill(.white)
                .colorEffect(ShaderLibrary.flatPaper(.float(1.0), finish, texture.fibers))
                .frame(height: 44)
                .overlay {
                    Text(LocalizedStringKey(texture.label)).miFont(12, .medium).foregroundStyle(.black.opacity(0.85))
                }
                .overlay {
                    shape.strokeBorder(selected ? Color.boom : .black.opacity(0.12), lineWidth: selected ? 2 : 1)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13)).foregroundStyle(Color.boom).padding(4)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizedStringKey(texture.label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func slider(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(label)).miFont(13).fixedSize()
            Slider(value: value, in: 0...1).accessibilityLabel(LocalizedStringKey(label))
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .miFont(11).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }
}
