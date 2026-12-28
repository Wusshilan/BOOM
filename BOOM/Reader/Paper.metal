#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

struct PaperStock {
    half3 color;
    half relief;
    half inkLift;
};

// Mix fibers at different scales in page coordinates so they stay attached to the leaf.
static PaperStock stock(float2 p, float page, float4 finish, texture2d<half> fibers) {
    constexpr sampler linearTile(coord::normalized, address::repeat, filter::linear);
    float2 offset = fract(page * float2(0.75487767, 0.56984030));
    // finish carries intensity, warmth, PaperTexture ID and texture magnification.
    float2 point = p / max(1.0, finish.w);
    float2 uv = point / 455.0 + offset;
    half fine = fibers.sample(linearTile, uv).a - 0.5h;
    half tuft = fibers.sample(linearTile, float2(uv.y, -uv.x) * 0.61 + offset).a - 0.5h;
    half cloud = fibers.sample(linearTile, uv * 0.146 - offset).a - 0.5h;
    half relief;
    half3 base = half3(0.885h, 0.866h, 0.795h);
    half3 tint = half3(0.170h, 0.206h, 0.287h);
    half inkLift = 0.135h;
    switch (int(finish.z)) {
        case 1: // Coating fills the pores, leaving a faint fine stipple.
            relief = 0.060h * fine + 0.015h * tuft;
            base = half3(0.989h, 0.986h, 0.974h);
            tint *= 0.38h;
            inkLift = 0.085h;
            break;
        case 2: { // Coarse mechanical pulp with an uneven, slightly grey base.
            half pulp = fibers.sample(linearTile, uv * float2(0.43, 0.72)).a - 0.5h;
            relief = 0.31h * fine + 0.11h * pulp + 0.045h * cloud;
            base = half3(0.861h, 0.849h, 0.809h);
            inkLift = 0.165h;
            break;
        }
        case 3: { // Broken flecks of retained ink among the recycled fibers.
            half fleck = fibers.sample(linearTile, uv * 0.48 + offset).a;
            half ink = smoothstep(0.78h, 0.97h, fleck);
            relief = 0.19h * fine + 0.10h * tuft + 0.032h * cloud - 0.22h * ink;
            base = half3(0.911h, 0.883h, 0.811h);
            tint = half3(0.090h, 0.142h, 0.224h);
            break;
        }
        case 4: // Hand-laid long fibers, translucent clumps and soft clouds.
            relief = 0.23h * fine + 0.09h * tuft + 0.046h * cloud;
            base = half3(0.970h, 0.956h, 0.905h);
            tint = half3(0.043h, 0.089h, 0.176h);
            break;
        case 5: { // Embossed linen, with a slight drift in the thread spacing.
            float2 phase = point * float2(2.13, 2.45) + offset * 6.28 + float2(cloud, tuft) * 1.35;
            half2 threads = half2(sin(phase));
            half cross = half(cos(phase.x * 0.5) * cos(phase.y * 0.5));
            relief = 0.090h * fine + 0.032h * (threads.x + threads.y) + 0.048h * cross;
            break;
        }
        default: // Short-fiber comic stock.
            relief = 0.28h * fine + 0.070h * tuft + 0.028h * cloud;
    }
    return { base - tint * half(finish.y), relief * half(finish.x), inkLift };
}

// White source pixels show bare paper. Black is charcoal ink with the texture
// mostly covered. Each channel retains the scan's strokes and screen tones.
static half4 printOnPaper(half4 source, PaperStock paper) {
    half3 rgb = saturate(source.rgb / max(0.0001h, source.a));
    half chroma = max(rgb.r, max(rgb.g, rgb.b)) - min(rgb.r, min(rgb.g, rgb.b));
    half colorContent = smoothstep(0.10h, 0.65h, chroma);
    half luma = dot(rgb, half3(0.2126h, 0.7152h, 0.0722h));
    half3 white = mix(paper.color, half3(1.0h), colorContent * 0.68h);
    half3 ink = mix(paper.inkLift * half3(1.0h, 0.96h, 0.88h), half3(0.03h), colorContent);
    half texture = paper.relief * mix(0.22h, 1.0h, sqrt(luma));
    return half4(saturate(mix(ink, white, rgb) + texture) * source.a, source.a);
}

[[ stitchable ]] half4 flatPaper(float2 p, half4 ink, float page, float4 finish,
                                texture2d<half> fibers) {
    return printOnPaper(ink, stock(p, page, finish, fibers));
}

// Work on each half separately, even if the two source scans have different widths.
// Positive side is the right page. Both ends of the mapping stay pinned.
[[ stitchable ]] half4 boundPaper(float2 p, SwiftUI::Layer layer, float4 bounds,
                                 float page, float4 finish, texture2d<half> fibers,
                                 float side, float shadow, float bend) {
    float width = bounds.z;
    float x = p.x - bounds.x;
    float d = max(0.0, side > 0 ? x : width - x);
    float t = saturate(d / max(1.0, min(94.0, width * 0.22)));
    float2 source = p;
    source.x += side * bend * 0.36 * d * powr(1.0 - t, 3.0);
    half4 color = printOnPaper(layer.sample(source), stock(source - bounds.xy, page, finish, fibers));
    float falloff = exp(-6.0 * t);
    float seam = 0.29 * exp(-d / 2.3) + (0.32 - side * 0.055) * falloff;
    float highlight = 0.025 * sin(t * M_PI_F) * (1.0 - t);
    color.rgb *= half(1.0 - shadow * seam + bend * highlight);
    return color;
}

// Signed distance inside the finite, unrolled leaf. Test both axes so a
// tilted fold exposes the triangular corner rather than stretching edge pixels.
static float pageInset(float2 q, float2 size, float side, bool spread) {
    float x = side > 0 ? size.x - q.x : q.x;
    float width = spread ? size.x * 0.5 : size.x;
    return min(min(x, width - x), min(q.y, size.y - q.y));
}

// Foreshorten the raised strip towards the opposite edge. The grabbed tip
// remains on its trajectory and the far corner stays inside the viewport.
static float projectLeafY(float y, float sourceY, float height, float normalY) {
    float lift = abs(sourceY - y);
    float inset = 0.15 * lift;
    float fromEdge = normalY >= 0 ? y : height - y;
    float projected = (fromEdge - inset) / max(0.35, 1.0 - (lift + inset) / max(1.0, height));
    return normalY >= 0 ? projected : height - projected;
}

enum FoldPass { Front, Back, Both };

// Inverse projection of the cylinder onto both faces of the sheet. The
// target spread behind the turning leaf also supplies its printed reverse.
[[ stitchable ]] half4 paper(float2 p, SwiftUI::Layer layer, float2 size,
                            float time, float side, float4 fold, float spread, float pass, float vertical,
                            float page, float4 finish, texture2d<half> texture) {
    bool verso = int(pass) == Back;
    if (time <= 0.0) return layer.sample(p);
    if (time >= 1.0) return verso ? layer.sample(p) : half4(0);
    if (vertical > 0) p = p.yx;
    float2 normal = fold.xy;
    float2 corner = float2(side > 0 ? size.x : 0, normal.y < 0 ? 0 : size.y);
    float radius = fold.z;
    float d = dot(p - corner, normal) + fold.w;
    float lift = saturate(min(time, 1.0 - time) * 14.0);
    if (d > radius + 0.5) {
        if (verso) return layer.sample(p);
        float shadow = 0.35 * lift * exp(-(d - radius) / (radius * 0.82 + 1.0));
        return half4(0, 0, 0, shadow);
    }

    float s = 0.0;
    float arc = 0.0;
    float light = 1.0;
    if (d > 0.0) {
        s = saturate(d / radius);
        arc = radius * asin(s);
        light = sqrt(max(0.0, 1.0 - s * s));
    }
    float2 back = p + normal * (M_PI_F * radius - arc - min(0.0, d) - d);
    float backX = side > 0 ? size.x - back.x : back.x;
    float leafWidth = spread > 0 ? size.x * 0.5 : size.x;
    float insetX = min(backX, leafWidth - backX);
    if (verso && insetX <= -0.5) return layer.sample(p);
    float contactFalloff = radius * 0.42 + 1.0;
    // At seven decay lengths the remaining contact shadow is below one
    // 8-bit intensity level. The flat region needs only its original sample.
    if (d <= 0.0 && insetX <= -7.0 * contactFalloff) {
        return layer.sample(vertical > 0 ? p.yx : p);
    }
    if (normal.y != 0.0) back.y = projectLeafY(p.y, back.y, size.y, normal.y);
    float inset = min(insetX, min(back.y, size.y - back.y));
    float silhouette = smoothstep(-0.5, 0.5, radius - d);
    half alpha = half(silhouette * smoothstep(-0.5, 0.5, inset));
    half4 reverse = half4(0);
    if (alpha > 0 && (spread == 0 || int(pass) != Front)) {
        half3 color;
        if (spread > 0) {
            constexpr sampler linearPage(coord::normalized, address::clamp_to_edge, filter::linear);
            float2 reversePoint = float2(size.x - back.x, back.y);
            color = verso ? layer.sample(reversePoint).rgb : texture.sample(linearPage, reversePoint / size).rgb;
        } else {
            float2 point = vertical > 0 ? back.yx : back;
            half3 base = half3(0.985h, 0.974h, 0.95h);
            if (finish.x >= 0) {
                PaperStock reverseStock = stock(point, page, finish, texture);
                base = saturate(reverseStock.color + reverseStock.relief);
            }
            color = mix(base, layer.sample(point).rgb, 0.11h);
        }
        // The outer rim catches light, then the curved face falls into shadow.
        half rim = half(lift * (1.0 - smoothstep(0.0, 1.1, inset)));
        color = mix(color * half(0.67 + 0.33 * light), half3(1.0, 0.995, 0.97), 0.8h * rim);
        reverse = half4(color * alpha, alpha);
    }
    if (alpha >= 1) return reverse;
    if (verso) return reverse + (1.0h - alpha) * layer.sample(p);

    bool fixedHalf = spread > 0 && (p.x - size.x * 0.5) * side < 0;
    half4 front;
    if (!fixedHalf && d > 0) {
        float2 from = p + normal * (arc - d);
        if (normal.y != 0.0) from.y = projectLeafY(p.y, from.y, size.y, normal.y);
        float coverage = silhouette * smoothstep(-0.5, 0.5, pageInset(from, size, side, spread > 0));
        front = layer.sample(vertical > 0 ? from.yx : from);
        front.rgb *= half(0.61 + 0.39 * light + 0.09 * s);
        float shadow = 0.35 * lift * exp(-max(0.0, d - radius) / (radius * 0.82 + 1.0));
        front = mix(half4(0, 0, 0, shadow), front, half(coverage));
    } else {
        front = layer.sample(vertical > 0 ? p.yx : p);
    }
    // Contact shadow follows both edges of the moving corner, including the
    // stationary page underneath a spread. All colors use premultiplied alpha.
    float contact = 0.28 * lift * exp(min(0.0, inset) / contactFalloff);
    front.rgb *= half(1.0 - contact);
    // A separate reverse pass needs the same antialiased cutout in the front.
    return reverse + (1.0h - alpha) * front;
}
