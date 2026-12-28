#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>

using namespace metal;

[[ stitchable ]] half4 browserEdgeGaussian(float2 position, SwiftUI::Layer layer,
                                           float2 viewport, float2 insets, float pixelLength, float2 axis) {
    float distance = min((position.y - viewport.x) / insets.x, (viewport.y - position.y) / insets.y);
    float sigma = 4.0 * (1.0 - smoothstep(0.0, 1.0, distance));
    float4 color = float4(layer.sample(position));
    if (sigma < 0.35 * pixelLength) {
        return half4(color);
    }

    // A bilinear sample combines two neighboring Gaussian taps on each side.
    float totalWeight = 1.0;
    float weightFactor = -0.5 / (sigma * sigma);
    float radius = 3.0 * sigma;
    for (float near = pixelLength; near <= radius; near += 2.0 * pixelLength) {
        float far = near + pixelLength;
        float nearWeight = exp(near * near * weightFactor);
        float farWeight = far <= radius ? exp(far * far * weightFactor) : 0.0;
        float weight = nearWeight + farWeight;
        float2 offset = axis * (near + pixelLength * farWeight / weight);
        color += (float4(layer.sample(position - offset)) + float4(layer.sample(position + offset))) * weight;
        totalWeight += 2.0 * weight;
    }
    return half4(color / totalWeight);
}
