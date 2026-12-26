#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The fiber map stores directional relief in alpha. Mix different scales and
// orientations in page coordinates, so no grain swims when the leaf moves.
static half3 stock(float2 p, float page, float4 finish, texture2d<half> fibers) {
    constexpr sampler linearTile(coord::normalized, address::repeat, filter::linear);
    float2 offset = fract(page * float2(0.75487767, 0.56984030));
    // finish carries intensity, warmth, PaperTexture ID and texture magnification.
    float2 point = p / finish.w;
    float2 uv = point / 570.0 + offset;
    half fine = fibers.sample(linearTile, uv).a - 0.5h;
    half tuft = fibers.sample(linearTile, float2(uv.y, -uv.x) * 0.61 + offset).a - 0.5h;
    half cloud = fibers.sample(linearTile, uv * 0.146 - offset).a - 0.5h;
    half relief;
    half3 tint = half3(0.018h, 0.048h, 0.105h);
    switch (int(finish.z)) {
        case 1: // Coating fills the pores, leaving a faint fine stipple.
            relief = 0.052h * fine + 0.012h * tuft - 0.012h;
            tint *= 0.55h;
            break;
        case 2: { // Coarse mechanical pulp with an uneven, slightly grey base.
            half pulp = fibers.sample(linearTile, uv * float2(0.43, 0.72)).a - 0.5h;
            relief = 0.17h * fine + 0.085h * pulp + 0.054h * cloud - 0.087h;
            tint = half3(0.035h, 0.066h, 0.136h);
            break;
        }
        case 3: { // Broken flecks of retained ink among the recycled fibers.
            half fleck = fibers.sample(linearTile, uv * 0.48 + offset).a;
            half ink = smoothstep(0.78h, 0.97h, fleck);
            relief = 0.12h * fine + 0.07h * tuft + 0.04h * cloud - 0.059h - 0.36h * ink;
            tint = half3(0.027h, 0.087h, 0.162h);
            break;
        }
        case 4: // Hand-laid long fibers, translucent clumps and soft clouds.
            relief = 0.192h * fine + 0.068h * tuft + 0.05h * cloud - 0.043h;
            tint = half3(0.006h, 0.045h, 0.14h);
            break;
        case 5: { // Embossed linen, with a slight drift in the thread spacing.
            float2 phase = point * float2(2.13, 2.45) + offset * 6.28 + float2(cloud, tuft) * 1.35;
            half2 threads = half2(sin(phase));
            half cross = half(cos(phase.x * 0.5) * cos(phase.y * 0.5));
            relief = 0.072h * fine + 0.026h * (threads.x + threads.y)
                     + 0.042h * cross - 0.048h;
            break;
        }
        default: // Short-fiber comic stock.
            relief = 0.115h * fine + 0.048h * tuft + 0.021h * cloud - 0.038h;
    }
    return saturate(1.0h - tint * half(finish.y) + relief * half(finish.x));
}

// Modulate the light reflected by exposed paper. Dense ink masks the pulp,
// and saturated artwork keeps much more of its original white balance.
static half4 printOnPaper(half4 ink, half3 paper) {
    half white = min(ink.r, min(ink.g, ink.b));
    half exposed = smoothstep(0.06h, 0.96h, white);
    return half4(ink.rgb * mix(half3(1.0h), paper, 0.18h + 0.82h * exposed), ink.a);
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
    float d = side > 0 ? p.x : width - p.x;
    float t = saturate(d / max(1.0, min(94.0, width * 0.22)));
    float2 source = p;
    source.x += side * bend * 0.36 * d * powr(1.0 - t, 3.0);
    half4 color = printOnPaper(layer.sample(source), stock(source, page, finish, fibers));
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

// Inverse projection of the cylinder onto both faces of the sheet. The
// target spread behind the turning leaf also supplies its printed reverse.
[[ stitchable ]] half4 paper(float2 p, SwiftUI::Layer layer, float2 size,
                            float time, float side, float4 fold, float spread, float verso,
                            float page, float4 finish, texture2d<half> fibers) {
    if (time <= 0.0) return verso > 0 ? half4(0) : layer.sample(p);
    if (time >= 1.0) return half4(0);
    float2 normal = fold.xy;
    float2 corner = float2(side > 0 ? size.x : 0, normal.y < 0 ? 0 : size.y);
    float radius = fold.z;
    float d = dot(p - corner, normal) + fold.w;
    float lift = saturate(min(time, 1.0 - time) * 14.0);
    float spill = max(0.0, d - radius);
    float shadow = 0.35 * lift * exp(-spill / (radius * 0.82 + 1.0));
    if (d > radius + 0.5) return verso > 0 ? half4(0) : half4(0, 0, 0, shadow);

    float s = saturate(d / radius);
    float arc = radius * asin(s);
    float light = sqrt(max(0.0, 1.0 - s * s));
    float2 back = p + normal * (M_PI_F * radius - arc - min(0.0, d) - d);
    back.y = projectLeafY(p.y, back.y, size.y, normal.y);
    float inset = pageInset(back, size, side, spread > 0);
    float silhouette = smoothstep(-0.5, 0.5, radius - d);
    half alpha = half(silhouette * smoothstep(-0.5, 0.5, inset));
    half4 reverse = half4(0);
    if (alpha > 0 && (spread == 0 || verso > 0)) {
        half3 color;
        if (verso > 0) {
            color = layer.sample(float2(size.x - back.x, back.y)).rgb;
        } else {
            half3 base = finish.x < 0 ? half3(0.985, 0.974, 0.95) : stock(back, page, finish, fibers);
            color = mix(base, layer.sample(back).rgb, 0.11h);
        }
        // The outer rim catches light, then the curved face falls into shadow.
        half rim = half(lift * (1.0 - smoothstep(0.0, 1.1, inset)));
        color = mix(color * half(0.67 + 0.33 * light), half3(1.0, 0.995, 0.97), 0.8h * rim);
        reverse = half4(color * alpha, alpha);
    }
    if (verso > 0 || alpha >= 1) return reverse;

    bool fixedHalf = spread > 0 && (p.x - size.x * 0.5) * side < 0;
    half4 front = layer.sample(p);
    if (!fixedHalf && d > 0) {
        float2 from = p + normal * (arc - d);
        from.y = projectLeafY(p.y, from.y, size.y, normal.y);
        float coverage = silhouette * smoothstep(-0.5, 0.5, pageInset(from, size, side, spread > 0));
        front = layer.sample(from);
        front.rgb *= half(0.61 + 0.39 * light + 0.09 * s);
        front = mix(half4(0, 0, 0, shadow), front, half(coverage));
    }
    // Contact shadow follows both edges of the moving corner, including the
    // stationary page underneath a spread. All colors use premultiplied alpha.
    float contact = 0.28 * lift * exp(min(0.0, inset) / (radius * 0.42 + 1.0));
    front.rgb *= half(1.0 - contact);
    return reverse + (1.0h - reverse.a) * front;
}
