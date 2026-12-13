#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// 参考 bilalgursen/liquid-glass (MIT) 光学透镜与液滴融合算法，移植为 iOS Metal 着色器

// 圆角矩形有向距离场 (SDF)
static inline float sdRoundRect(float2 p, float2 halfSize, float radius) {
    float r = min(radius, min(halfSize.x, halfSize.y));
    float2 q = abs(p) - halfSize + r;
    return length(max(q, float2(0.0f))) + min(max(q.x, q.y), 0.0f) - r;
}

// 液态融合 smooth-min (对应 engine.ts 中的 melt)
static inline float meltSDF(float a, float b, float k) {
    float kk = max(k, 0.001f);
    float h = clamp(0.5f + 0.5f * (a - b) / kk, 0.0f, 1.0f);
    return mix(a, b, h) - kk * h * (1.0f - h);
}

// 组合形体：主玻璃胶囊 + 右侧液态水滴
static inline float combinedGlassSDF(
    float2 p,
    float2 pillCenter,
    float2 pillHalf,
    float radius,
    float2 dropCenter,
    float dropRadius,
    float meltK
) {
    float body = sdRoundRect(p - pillCenter, pillHalf, radius);
    if (dropRadius <= 0.5f) {
        return body;
    }
    float drop = length(p - dropCenter) - dropRadius;
    return meltSDF(drop, body, meltK);
}

// 线性变暗曲线转换至 sRGB (对应 engine.ts 中的 dim)
static inline float3 dimSRGB(float3 k) {
    return pow(clamp(k, float3(0.0f), float3(1.0f)), float3(1.0f / 2.2f));
}

// 安全采样背景并限制偏移，防止越界
static inline float3 sampleBackdrop(SwiftUI::Layer layer, float2 basePos, float2 offset) {
    float2 clamped = clamp(offset, float2(-42.0f), float2(42.0f));
    half4 c = layer.sample(basePos + clamped);
    return float3(c.rgb);
}

// 轻量 8-tap 黄金螺旋柔焦，用于玻璃内部微磨砂通透感
static inline float3 sampleSoftFrost(SwiftUI::Layer layer, float2 basePos, float2 offset, float sigma) {
    float3 sum = sampleBackdrop(layer, basePos, offset) * 0.28f;
    float total = 0.28f;
    for (int i = 0; i < 8; i++) {
        float fi = float(i) + 0.5f;
        float r = sqrt(fi / 8.0f) * sigma;
        float a = fi * 2.39996323f;
        float w = exp(-0.5f * (r * r) / max(sigma * sigma * 0.45f, 0.01f));
        sum += sampleBackdrop(layer, basePos, offset + float2(cos(a), sin(a)) * r) * w;
        total += w;
    }
    return sum / total;
}

/// 液态玻璃实时渲染着⾊器（折射 + RGB 色散 + 菲涅尔 + 镜面高光 + 软阴影 + 触摸辉光）
/// - pillRect: (cx, cy, halfW, halfH)
/// - dropInfo: (dropCx, dropCy, dropRadius, meltK)
/// - touchInfo: (touchX, touchY, pressAmount, cornerRadius)
/// - tintColor: 染色玻璃基色与不透明度
[[ stitchable ]] half4 liquidGlassScene(
    float2 position,
    SwiftUI::Layer layer,
    float4 pillRect,
    float4 dropInfo,
    float4 touchInfo,
    half4 tintColor
) {
    float2 pillCenter = pillRect.xy;
    float2 pillHalf   = pillRect.zw;
    if (pillHalf.x < 1.0f || pillHalf.y < 1.0f) {
        return layer.sample(position);
    }

    float2 dropCenter = dropInfo.xy;
    float  dropRadius = dropInfo.z;
    float  meltK      = dropInfo.w;
    float2 touchPos   = touchInfo.xy;
    float  press      = clamp(touchInfo.z, 0.0f, 1.0f);
    float  radius     = touchInfo.w;

    float dist = combinedGlassSDF(position, pillCenter, pillHalf, radius, dropCenter, dropRadius, meltK);

    // 远离玻璃与阴影范围时直接返回原背景，节省 GPU 算力
    if (dist > 34.0f) {
        return layer.sample(position);
    }

    float3 bg = sampleBackdrop(layer, position, float2(0.0f));

    // 双层柔和落地阴影（贴边暗影 + 扩散环境影）
    float shDistNear = combinedGlassSDF(position - float2(0.0f, 5.5f), pillCenter, pillHalf, radius, dropCenter, dropRadius, meltK);
    float shDistFar  = combinedGlassSDF(position - float2(0.0f, 13.0f), pillCenter, pillHalf, radius, dropCenter, dropRadius, meltK);
    float nearShadow = 1.0f - smoothstep(-3.0f, 12.0f, shDistNear);
    float farShadow  = 1.0f - smoothstep(-6.0f, 26.0f, shDistFar);
    float shadowAmt  = clamp((nearShadow * 0.22f + farShadow * 0.14f) * (1.0f - press * 0.28f), 0.0f, 0.42f);

    // 玻璃边缘抗锯齿蒙版
    float aa = 1.0f - smoothstep(-0.75f, 0.75f, dist);
    float3 outsideColor = bg * (1.0f - shadowAmt);

    if (aa <= 0.001f) {
        return half4(half3(outsideColor), 1.0h);
    }

    // 计算斜边法线与高度场（参考 engine.ts Bezel Optics）
    const float eps = 1.25f;
    float dx = combinedGlassSDF(position + float2(eps, 0.0f), pillCenter, pillHalf, radius, dropCenter, dropRadius, meltK) - dist;
    float dy = combinedGlassSDF(position + float2(0.0f, eps), pillCenter, pillHalf, radius, dropCenter, dropRadius, meltK) - dist;
    float2 dir = normalize(float2(dx, dy) + float2(1e-5f));

    float bevel = max(min(pillHalf.x, pillHalf.y) * 0.72f, 12.0f);
    float x = clamp(-dist / bevel, 0.0f, 1.0f);
    float curve = sqrt(max((2.0f - x) * x, 0.0f));
    // 越靠近边缘斜率越大，折射牵拉越强
    float pull = (1.0f - curve) * (14.5f + press * 4.5f);

    // 轻微中心放大 + 边缘向内弯折
    float2 rel = position - pillCenter;
    float2 magnifyOffset = -rel * (0.045f + press * 0.025f) * curve;
    float2 bendOffset = -dir * pull + magnifyOffset;

    // 边缘光学色散（红、绿、蓝分通道错位采样）
    float dispersion = (1.0f - curve) * (2.6f + press * 1.2f);
    float2 spread = dir * dispersion;
    float frostSigma = mix(1.8f, 3.8f, curve);

    float3 glass;
    if (dispersion > 0.35f) {
        float r = sampleSoftFrost(layer, position, bendOffset + spread, frostSigma * 0.75f).r;
        float g = sampleSoftFrost(layer, position, bendOffset, frostSigma * 0.85f).g;
        float b = sampleSoftFrost(layer, position, bendOffset - spread, frostSigma * 0.75f).b;
        glass = float3(r, g, b);
    } else {
        glass = sampleSoftFrost(layer, position, bendOffset, frostSigma);
    }

    // 适度提高透射鲜艳度 (Vibrancy)
    float luma = dot(glass, float3(0.2126f, 0.7152f, 0.0722f));
    glass = max(mix(float3(luma), glass, 1.18f), float3(0.0f));

    // 柔光染色覆盖（SwiftUI 传入的 half4 为预乘 alpha，先反预乘还原纯色）
    float tintA = clamp(float(tintColor.a), 0.0f, 1.0f);
    float3 tintRGB = tintA > 0.001f ? clamp(float3(tintColor.rgb) / tintA, float3(0.0f), float3(1.0f)) : float3(1.0f);
    float edgeClear = mix(1.0f, 0.55f, 1.0f - curve);
    glass = mix(glass, tintRGB, clamp(tintA * edgeClear, 0.0f, 0.55f));

    // 顶部柔和反光渐变
    float ny = clamp(rel.y / max(pillHalf.y, 1.0f), -1.0f, 1.0f);
    float topSheen = (1.0f - smoothstep(-0.85f, 0.25f, ny)) * 0.16f;
    glass += float3(1.0f, 1.0f, 0.98f) * topSheen;

    // 内部微凹陷阴影环，构建玻璃厚度感 (Inner Shading)
    float up    = clamp(-dir.y, 0.0f, 1.0f);
    float down  = clamp( dir.y, 0.0f, 1.0f);
    float left  = clamp(-dir.x, 0.0f, 1.0f);
    float right = clamp( dir.x, 0.0f, 1.0f);

    float innerBand = smoothstep(-bevel * 0.24f, -bevel * 0.03f, dist);
    glass *= dimSRGB(float3(1.0f - innerBand * (up * 0.18f + left * 0.12f + right * 0.08f + down * 0.05f)));

    float hx = (dist + bevel * 0.42f) / max(bevel * 0.28f, 1.0f);
    float depthRing = exp(-hx * hx);
    glass *= dimSRGB(float3(1.0f - depthRing * (right * 0.10f + up * 0.07f + down * 0.05f)));

    // 菲涅尔反射 + 1.5pt 镜面高光环 (Fresnel + Specular Rim)
    float normalZ = clamp(curve, 0.0f, 1.0f);
    float fresnel = pow(clamp(1.0f - normalZ, 0.0f, 1.0f), 4.5f);
    float rimLine = 1.0f - smoothstep(0.0f, 2.2f, abs(dist + 1.25f));

    // 主光来自左上角，按压时略微偏向手指方向
    float2 studioLight = normalize(float2(-0.55f, -0.83f));
    float2 toTouch = touchPos - position;
    float2 touchLight = length(toTouch) > 1.0f ? normalize(toTouch) : studioLight;
    float2 lightDir = normalize(mix(studioLight, touchLight, press * 0.45f));

    float lightCos = dot(dir, lightDir);
    float facing = clamp(lightCos, 0.0f, 1.0f);
    float away   = clamp(-lightCos, 0.0f, 1.0f);
    float rimSpec = pow(facing, 1.8f) * 0.95f + pow(away, 2.2f) * 0.42f + 0.18f;

    float3 rimColor = mix(float3(1.0f), float3(0.92f, 0.96f, 1.0f), away * 0.5f);
    glass += rimColor * (rimLine * rimSpec * 0.62f + fresnel * (0.28f + facing * 0.35f));

    // 触摸点内部透光辉光 (Pointer Light)
    if (press > 0.001f) {
        float touchRadius = max(pillHalf.x * 1.15f, 72.0f);
        float pointerFalloff = max(1.0f - length(position - touchPos) / touchRadius, 0.0f);
        float glow = pointerFalloff * pointerFalloff * press * 0.32f;
        glass += float3(1.0f, 0.98f, 0.98f) * glow;
    }

    float3 finalRGB = mix(outsideColor, clamp(glass, float3(0.0f), float3(1.0f)), aa);
    return half4(half3(finalRGB), 1.0h);
}
