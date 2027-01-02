#include <metal_stdlib>
using namespace metal;

// Per-source rendering parameters. Must match `LayerParams` in MetalMixer.swift
// (6 ints, 22 floats, then keyOn + 6 floats; all 4-byte scalars, same order; showMatte last).
struct LayerParams {
    int has;          // a texture is bound
    int premul;       // source alpha is premultiplied
    int mirror;
    int deinterlace;  // simple line blend
    int sharpen;
    int hasCC;        // colour correction active
    float srcW, srcH;
    float zoom, panX, panY;
    float cropL, cropT, cropR, cropB;   // fraction removed from each edge (0..1)
    float alpha;                        // input opacity (0..1)
    float mixAlpha;                     // overlay fade / layer visibility (0..1)
    float gainR, gainG, gainB;
    float gammaR, gammaG, gammaB;
    float liftR, liftG, liftB;
    float saturation, hue;              // saturation multiplier, hue degrees
    int keyOn;                          // colour / chroma key
    float keyR, keyG, keyB;
    float keyTol, keySoft, keySpill;
    int yuv;      // 0 = BGRA texture; 1..4 = NV12 planes (luma tex + CbCr tex): 1 709 video, 2 601 video, 3 709 full, 4 601 full
    float zoomX, zoomY;   // extra horizontal / vertical scale (1 = proportional)
    int fitMode;          // 0 fit (letterbox), 1 fill (crop), 2 stretch
    float exposure;       // stops (-3…3)
    float contrast, highlights, shadows, blacks;   // -100…100
    float temperature, tint;                       // -100…100 (+ warmer / + magenta)
    int showMatte;        // monitor only: draw the alpha as black / white (tuning a key)
};

/// One source = luma (or BGRA) texture + optional CbCr texture. Decoder frames stay in NV12:
/// converting here costs nothing extra and saves a full-frame conversion per decoded frame.
static float4 srcSample(texture2d<float> tex, texture2d<float> texC, sampler smp, float2 s, constant LayerParams &L) {
    if (L.yuv == 0) return tex.sample(smp, s);
    float y = tex.sample(smp, s).r;
    float2 c = texC.sample(smp, s).rg;
    bool full = L.yuv >= 3;
    if (full) { c -= 0.5; } else { y = (y - 16.0 / 255.0) * (255.0 / 219.0); c = (c - 128.0 / 255.0) * (255.0 / 224.0); }
    float3 rgb;
    if (L.yuv == 1 || L.yuv == 3) {
        rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
    } else {
        rgb = float3(y + 1.402 * c.y, y - 0.344136 * c.x - 0.714136 * c.y, y + 1.772 * c.x);
    }
    return float4(clamp(rgb, 0.0, 1.0), 1.0);
}

// Must match `MixParams` in MetalMixer.swift.
struct MixParams {
    float t;
    int transition;   // 0 none, 1 fade, 2 wipe, 3 slide, 4 dip, 5 merge, 6 fly, 7 crosszoom, 8 zoom
    float ftb;
    float outW, outH;
    int alphaOut;     // 0 opaque (normal), 1 premultiplied alpha, 2 straight alpha (overlay-only key bus)
    float masterFtb;  // Master fade to black: above the Master Overlays, covers everything
};

// Must match `TileParams` in MetalMixer.swift.
struct TileParams {
    float x, y, w, h;          // destination rect in pixels
    float borderR, borderG, borderB;
    float border;              // border width in pixels (0 = none)
};

static float2 fitUV(float2 uv, float sw, float sh, float dw, float dh, thread bool &inside) {
    float sa = sw / max(sh, 1.0);
    float da = dw / max(dh, 1.0);
    float2 scale = sa > da ? float2(1.0, da / sa) : float2(sa / da, 1.0);
    float2 off = (1.0 - scale) * 0.5;
    float2 s = (uv - off) / scale;
    inside = s.x >= 0.0 && s.y >= 0.0 && s.x <= 1.0 && s.y <= 1.0;
    return s;
}

/// fitUV with a mode: 0 fit inside, 1 fill (cover, crops), 2 stretch to the whole frame.
static float2 fitUVMode(float2 uv, float sw, float sh, float dw, float dh, int mode, thread bool &inside) {
    float sa = sw / max(sh, 1.0);
    float da = dw / max(dh, 1.0);
    float2 scale = mode == 2 ? float2(1.0)
                 : mode == 1 ? (sa > da ? float2(sa / da, 1.0) : float2(1.0, da / sa))
                             : (sa > da ? float2(1.0, da / sa) : float2(sa / da, 1.0));
    float2 off = (1.0 - scale) * 0.5;
    float2 s = (uv - off) / scale;
    inside = s.x >= 0.0 && s.y >= 0.0 && s.x <= 1.0 && s.y <= 1.0;
    return s;
}

static float3 colorCorrect(float3 c, constant LayerParams &L) {
    float3 lift = float3(L.liftR, L.liftG, L.liftB);
    float3 gain = float3(L.gainR, L.gainG, L.gainB);
    float3 gamma = max(float3(L.gammaR, L.gammaG, L.gammaB), float3(0.01));
    // white balance, then exposure (in stops)
    if (L.temperature != 0.0 || L.tint != 0.0) {
        float t = L.temperature * 0.01, m = L.tint * 0.01;
        c *= float3(1.0 + 0.25 * t + 0.1 * m, 1.0 - 0.2 * m, 1.0 - 0.25 * t + 0.1 * m);
    }
    if (L.exposure != 0.0) c *= exp2(L.exposure);
    c = gain * (c + lift * (1.0 - c));
    c = pow(clamp(c, 0.0, 1.0), 1.0 / gamma);
    // highlights / shadows / blacks: move the brightness of that range, keep the colour (scale rgb together)
    if (L.highlights != 0.0 || L.shadows != 0.0 || L.blacks != 0.0) {
        float y = dot(c, float3(0.2126, 0.7152, 0.0722));
        float d = 0.3 * L.highlights * 0.01 * smoothstep(0.5, 1.0, y)
                + 0.3 * L.shadows * 0.01 * (1.0 - smoothstep(0.0, 0.5, y))
                + 0.15 * L.blacks * 0.01 * (1.0 - smoothstep(0.0, 0.2, y));
        float ny = clamp(y + d, 0.0, 1.0);
        c = y > 0.0001 ? c * (ny / y) : float3(ny);
    }
    if (L.contrast != 0.0) c = clamp((c - 0.5) * (1.0 + L.contrast * 0.01) + 0.5, 0.0, 1.0);
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = mix(float3(luma), c, L.saturation);
    if (L.hue != 0.0) {
        // rotate chroma in YIQ space
        float a = L.hue * 0.01745329252;
        float cs = cos(a), sn = sin(a);
        float y = dot(c, float3(0.299, 0.587, 0.114));
        float i = dot(c, float3(0.596, -0.274, -0.322));
        float q = dot(c, float3(0.211, -0.523, 0.312));
        float i2 = i * cs - q * sn;
        float q2 = i * sn + q * cs;
        c = float3(y + 0.956 * i2 + 0.621 * q2, y - 0.272 * i2 - 0.647 * q2, y - 1.106 * i2 + 1.703 * q2);
    }
    return clamp(c, 0.0, 1.0);
}

/// Samples one source with position/zoom/crop/mirror/deinterlace/sharpen/CC.
/// Returns straight (non-premultiplied) colour with alpha = source alpha * input opacity.
static float4 sampleLayer(texture2d<float> tex, texture2d<float> texC, sampler smp, float2 uv, constant LayerParams &L,
                          float dw, float dh) {
    if (L.has == 0) return float4(0.0);
    float2 z = max(float2(L.zoom * L.zoomX, L.zoom * L.zoomY), float2(0.01));
    float2 p = (uv - 0.5 - float2(L.panX, -L.panY) * 0.5) / z + 0.5;
    bool inside = false;
    float2 s = fitUVMode(p, L.srcW, L.srcH, dw, dh, L.fitMode, inside);
    if (!inside) return float4(0.0);
    if (s.x < L.cropL || s.x > 1.0 - L.cropR || s.y < L.cropT || s.y > 1.0 - L.cropB) return float4(0.0);
    if (L.mirror != 0) s.x = 1.0 - s.x;
    float4 c;
    float2 d = 1.0 / float2(max(L.srcW, 1.0), max(L.srcH, 1.0));
    if (L.deinterlace != 0) {
        c = (srcSample(tex, texC, smp, s, L) + srcSample(tex, texC, smp, s + float2(0.0, d.y), L)) * 0.5;
    } else {
        c = srcSample(tex, texC, smp, s, L);
    }
    if (L.sharpen != 0) {
        float4 blur = (srcSample(tex, texC, smp, s + float2(d.x, 0.0), L) + srcSample(tex, texC, smp, s - float2(d.x, 0.0), L) +
                       srcSample(tex, texC, smp, s + float2(0.0, d.y), L) + srcSample(tex, texC, smp, s - float2(0.0, d.y), L)) * 0.25;
        c.rgb = clamp(c.rgb + (c.rgb - blur.rgb) * 0.6, 0.0, 1.0);
    }
    if (L.premul != 0 && c.a > 0.0001) c.rgb /= c.a;
    if (L.keyOn != 0) {
        // chroma key in Cb/Cr (BT.709): distance from the key colour drives alpha, near-key pixels lose spill
        float3 kc = float3(L.keyR, L.keyG, L.keyB);
        float2 kcc = float2(dot(kc, float3(-0.1146, -0.3854, 0.5)), dot(kc, float3(0.5, -0.4542, -0.0458)));
        float2 pcc = float2(dot(c.rgb, float3(-0.1146, -0.3854, 0.5)), dot(c.rgb, float3(0.5, -0.4542, -0.0458)));
        float d = distance(pcc, kcc);
        float a = smoothstep(L.keyTol, L.keyTol + max(L.keySoft, 0.001), d);
        float luma = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
        float near = 1.0 - smoothstep(L.keyTol, L.keyTol + max(L.keySoft, 0.001) + 0.25, d);
        c.rgb = mix(c.rgb, float3(luma), clamp(L.keySpill * near, 0.0, 1.0));
        c.a *= a;
    }
    if (L.hasCC != 0) c.rgb = colorCorrect(c.rgb, L);
    c.a *= clamp(L.alpha, 0.0, 1.0);
    return c;
}

/// Opaque layer (program/preview): composited over black.
static float3 layerRGB(texture2d<float> tex, texture2d<float> texC, sampler smp, float2 uv, constant LayerParams &L, float dw, float dh) {
    float4 c = sampleLayer(tex, texC, smp, uv, L, dw, dh);
    return c.rgb * c.a;
}

static float3 zoomed(texture2d<float> tex, texture2d<float> texC, sampler smp, float2 uv, float scale, constant LayerParams &L,
                     float dw, float dh) {
    if (scale <= 0.0001) return float3(0.0);
    return layerRGB(tex, texC, smp, 0.5 + (uv - 0.5) / scale, L, dw, dh);
}

/// Program with the picture that stays below it while a title comes in (LU.has == 0: none).
static float3 programRGB(texture2d<float> tex, texture2d<float> texC, texture2d<float> texU, texture2d<float> cU, sampler smp, float2 uv,
                         constant LayerParams &L, constant LayerParams &LU, float dw, float dh) {
    if (LU.has == 0) return layerRGB(tex, texC, smp, uv, L, dw, dh);
    float4 top = sampleLayer(tex, texC, smp, uv, L, dw, dh);
    return top.rgb * top.a + layerRGB(texU, cU, smp, uv, LU, dw, dh) * (1.0 - top.a);
}

/// Premultiplied "over" that also accumulates alpha (alpha output buses).
static float4 overlayOver4(float4 acc, texture2d<float> tex, texture2d<float> texC, sampler smp, float2 uv, constant LayerParams &L,
                           float dw, float dh) {
    if (L.has == 0 || L.mixAlpha <= 0.0) return acc;
    float4 o = sampleLayer(tex, texC, smp, uv, L, dw, dh);
    float a = o.a * L.mixAlpha;
    return float4(o.rgb * a + acc.rgb * (1.0 - a), a + acc.a * (1.0 - a));
}

// layers: 0 = A, 1 = B, 2..9 = overlays 1..8, 10 = stinger, 11..12 = Master Overlays 1..2, 13 = under A (a title coming in over the last picture)
kernel void mixKernel(texture2d<float> texA [[texture(0)]],
                      texture2d<float> texB [[texture(1)]],
                      texture2d<float> texO1 [[texture(2)]],
                      texture2d<float> texO2 [[texture(3)]],
                      texture2d<float> texO3 [[texture(4)]],
                      texture2d<float> texO4 [[texture(5)]],
                      texture2d<float> texO5 [[texture(6)]],
                      texture2d<float> texO6 [[texture(7)]],
                      texture2d<float> texO7 [[texture(8)]],
                      texture2d<float> texO8 [[texture(9)]],
                      texture2d<float> texS [[texture(10)]],
                      texture2d<float> texM1 [[texture(11)]],
                      texture2d<float> texM2 [[texture(12)]],
                      texture2d<float, access::write> outTex [[texture(13)]],
                      texture2d<float> cA [[texture(14)]],
                      texture2d<float> cB [[texture(15)]],
                      texture2d<float> cO1 [[texture(16)]],
                      texture2d<float> cO2 [[texture(17)]],
                      texture2d<float> cO3 [[texture(18)]],
                      texture2d<float> cO4 [[texture(19)]],
                      texture2d<float> cO5 [[texture(20)]],
                      texture2d<float> cO6 [[texture(21)]],
                      texture2d<float> cO7 [[texture(22)]],
                      texture2d<float> cO8 [[texture(23)]],
                      texture2d<float> cS [[texture(24)]],
                      texture2d<float> cM1 [[texture(25)]],
                      texture2d<float> cM2 [[texture(26)]],
                      texture2d<float> texU [[texture(27)]],
                      texture2d<float> cU [[texture(28)]],
                      constant MixParams &p [[buffer(0)]],
                      constant LayerParams *layers [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(outTex.get_width(), outTex.get_height());
    float W = p.outW, H = p.outH;
    constant LayerParams &LA = layers[0];
    constant LayerParams &LB = layers[1];

    constant LayerParams &LU = layers[13];
    float3 a = programRGB(texA, cA, texU, cU, smp, uv, LA, LU, W, H);
    float3 c = a;

    if (p.transition != 0) {
        float t = clamp(p.t, 0.0, 1.0);
        float3 b = layerRGB(texB, cB, smp, uv, LB, W, H);
        switch (p.transition) {
        case 1:
            c = mix(a, b, t);
            break;
        case 2: {
            float e = 0.01;
            float k = smoothstep(t - e, t + e, uv.x);
            c = mix(b, a, k);
            break;
        }
        case 3:
            if (uv.x < 1.0 - t) {
                c = programRGB(texA, cA, texU, cU, smp, float2(uv.x + t, uv.y), LA, LU, W, H);
            } else {
                c = layerRGB(texB, cB, smp, float2(uv.x - (1.0 - t), uv.y), LB, W, H);
            }
            break;
        case 4:
            c = t < 0.5 ? mix(a, float3(0.0), t * 2.0) : mix(float3(0.0), b, (t - 0.5) * 2.0);
            break;
        case 5: {
            float s = smoothstep(0.0, 1.0, t);
            c = mix(programRGB(texA, cA, texU, cU, smp, 0.5 + (uv - 0.5) / (1.0 + 0.15 * s), LA, LU, W, H), zoomed(texB, cB, smp, uv, 0.87 + 0.13 * s, LB, W, H), s);
            break;
        }
        case 6: {
            float s = smoothstep(0.0, 1.0, t);
            float2 z = 0.5 + (uv - 0.5) / max(s, 0.0001);
            bool inB = z.x >= 0.0 && z.y >= 0.0 && z.x <= 1.0 && z.y <= 1.0;
            c = inB ? zoomed(texB, cB, smp, uv, s, LB, W, H) : a;
            break;
        }
        case 7: {
            float u = 1.0 - t;
            float3 za = programRGB(texA, cA, texU, cU, smp, 0.5 + (uv - 0.5) / (1.0 + 3.0 * t * t), LA, LU, W, H);
            float3 zb = zoomed(texB, cB, smp, uv, 1.0 + 3.0 * u * u, LB, W, H);
            c = mix(za, zb, smoothstep(0.35, 0.65, t));
            break;
        }
        case 8: {
            float s = 0.5 + 0.5 * smoothstep(0.0, 1.0, t);
            c = mix(a, zoomed(texB, cB, smp, uv, s, LB, W, H), t);
            break;
        }
        default:
            c = mix(a, b, t);
            break;
        }
    }

    // alpha buses start from a transparent background (layers 0/1 are empty there)
    float4 acc = p.alphaOut != 0 ? float4(0.0) : float4(c, 1.0);
    acc = overlayOver4(acc, texO1, cO1, smp, uv, layers[2], W, H);
    acc = overlayOver4(acc, texO2, cO2, smp, uv, layers[3], W, H);
    acc = overlayOver4(acc, texO3, cO3, smp, uv, layers[4], W, H);
    acc = overlayOver4(acc, texO4, cO4, smp, uv, layers[5], W, H);
    acc = overlayOver4(acc, texO5, cO5, smp, uv, layers[6], W, H);
    acc = overlayOver4(acc, texO6, cO6, smp, uv, layers[7], W, H);
    acc = overlayOver4(acc, texO7, cO7, smp, uv, layers[8], W, H);
    acc = overlayOver4(acc, texO8, cO8, smp, uv, layers[9], W, H);
    acc *= (1.0 - clamp(p.ftb, 0.0, 1.0));      // FTB fades key and fill together
    acc = overlayOver4(acc, texS, cS, smp, uv, layers[10], W, H);   // stinger sits above the ME
    acc = overlayOver4(acc, texM1, cM1, smp, uv, layers[11], W, H); // Master Overlays above every ME
    acc = overlayOver4(acc, texM2, cM2, smp, uv, layers[12], W, H);
    acc *= (1.0 - clamp(p.masterFtb, 0.0, 1.0));
    if (p.alphaOut == 0) acc.a = 1.0;
    else if (p.alphaOut == 2 && acc.a > 0.0001) acc.rgb = clamp(acc.rgb / acc.a, 0.0, 1.0);
    outTex.write(acc, gid);
}

/// Draws one source into a rectangle of the output (Output 2-4 buses, MultiView tiles).
kernel void tileKernel(texture2d<float> src [[texture(0)]],
                       texture2d<float, access::write> outTex [[texture(1)]],
                       texture2d<float> srcC [[texture(2)]],
                       constant TileParams &tp [[buffer(0)]],
                       constant LayerParams &L [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (float(gid.x) >= tp.w || float(gid.y) >= tp.h) return;
    uint2 dst = uint2(uint(tp.x) + gid.x, uint(tp.y) + gid.y);
    if (dst.x >= outTex.get_width() || dst.y >= outTex.get_height()) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(tp.w, tp.h);
    float3 c = layerRGB(src, srcC, smp, uv, L, tp.w, tp.h);
    if (tp.border > 0.0) {
        float fx = float(gid.x), fy = float(gid.y);
        if (fx < tp.border || fy < tp.border || fx >= tp.w - tp.border || fy >= tp.h - tp.border) {
            c = float3(tp.borderR, tp.borderG, tp.borderB);
        }
    }
    outTex.write(float4(c, 1.0), dst);
}

// ---- Input layers (vMix Layers / MultiView): rendered with blending into a transparent frame ----

struct ComposeParams {
    float w, h;           // layer rect size (pixels)
    float border;         // px
    float borderR, borderG, borderB;
    float bw, bh;         // drawn area (bounding box of the rotated rect), pixels
    float cosA, sinA;     // rotation, clockwise
    float radius;         // rounded corners, px (0 = square)
};



struct VOut {
    float4 pos [[position]];
    float2 uv;
};

vertex VOut displayVertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// MultiView label: a cached label image (premultiplied BGRA, drawn once on the CPU) blended over the
// tile frame. The viewport is the image's rect; `origin` is its top-left pixel in the frame.
fragment float4 labelFragment(VOut in [[stage_in]],
                              texture2d<float> lab [[texture(0)]],
                              constant uint2 &origin [[buffer(0)]]) {
    uint2 p = uint2(in.pos.xy) - origin;
    if (p.x >= lab.get_width() || p.y >= lab.get_height()) discard_fragment();
    return lab.read(p);
}

// fit = (srcW, srcH, dstW, dstH)
fragment float4 displayFragment(VOut in [[stage_in]],
                                texture2d<float> tex [[texture(0)]],
                                texture2d<float> texC [[texture(1)]],
                                constant float4 &fit [[buffer(0)]],
                                constant LayerParams &L [[buffer(1)]]) {
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    bool inside = false;
    float2 s = fitUV(in.uv, fit.x, fit.y, fit.z, fit.w, inside);
    if (!inside) return float4(0.0, 0.0, 0.0, 1.0);
    return float4(srcSample(tex, texC, smp, s, L).rgb, 1.0);
}


/// Input-grid tile drawn exactly as the input sits in Program (fit/fill/stretch, zoom, pan, crop),
/// over black. The tile has the output's aspect, so its uv is the output uv.
fragment float4 tileFragment(VOut in [[stage_in]],
                             texture2d<float> tex [[texture(0)]],
                             texture2d<float> texC [[texture(1)]],
                             constant float4 &fit [[buffer(0)]],
                             constant LayerParams &L [[buffer(1)]]) {
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 c = sampleLayer(tex, texC, smp, in.uv, L, fit.z, fit.w);
    float a = clamp(c.a * L.mixAlpha, 0.0, 1.0);
    if (L.showMatte != 0) return float4(float3(a), 1.0);
    return float4(c.rgb * a, 1.0);
}

/// 2.9.6 option "Metal tile grid": a tile's panel, a flat rounded rect filling the viewport.
/// P = (r, g, b, a) premultiplied; S = (width px, height px, radius px, unused).
fragment float4 gridPanelFragment(VOut in [[stage_in]],
                                  constant float4 &P [[buffer(0)]],
                                  constant float4 &S [[buffer(1)]]) {
    float2 px = in.uv * S.xy;
    float2 hs = S.xy * 0.5;
    float r = min(S.z, min(hs.x, hs.y));
    float2 d = abs(px - hs) - (hs - r);
    float sd = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
    float cover = clamp(0.5 - sd, 0.0, 1.0);
    if (cover <= 0.0) discard_fragment();
    return P * cover;
}

/// Draws one layer into the current viewport (the layer's rectangle). Output is premultiplied; the
/// pipeline blends src + dst * (1 - srcAlpha), so layers stack with transparency.
fragment float4 composeFragment(VOut in [[stage_in]],
                                texture2d<float> tex [[texture(0)]],
                                texture2d<float> texC [[texture(1)]],
                                constant LayerParams &L [[buffer(0)]],
                                constant ComposeParams &cp [[buffer(1)]]) {
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    // pixel in the bounding box → pixel in the (unrotated) layer rect
    float2 q = in.uv * float2(cp.bw, cp.bh) - float2(cp.bw, cp.bh) * 0.5;
    float2 px = float2(q.x * cp.cosA + q.y * cp.sinA, -q.x * cp.sinA + q.y * cp.cosA) + float2(cp.w, cp.h) * 0.5;
    // 1 px soft edge (anti-aliased rotated edges); 1 everywhere inside an unrotated rect
    float edge = min(min(px.x, px.y), min(cp.w - px.x, cp.h - px.y));
    float cover = cp.sinA == 0.0 ? 1.0 : clamp(edge + 0.5, 0.0, 1.0);
    // rounded corners (MultiLayout boxes): signed distance to the rounded rect, 1 px soft edge
    float sd = -edge;
    if (cp.radius > 0.0) {
        float2 hs = float2(cp.w, cp.h) * 0.5;
        float r = min(cp.radius, min(hs.x, hs.y));
        float2 d = abs(px - hs) - (hs - r);
        sd = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
        cover = min(cover, clamp(0.5 - sd, 0.0, 1.0));
    }
    if (cover <= 0.0) return float4(0.0);
    float op = clamp(L.mixAlpha, 0.0, 1.0) * cover;
    if (cp.border > 0.0 && (cp.radius > 0.0 ? sd > -cp.border :
        (px.x < cp.border || px.y < cp.border || px.x >= cp.w - cp.border || px.y >= cp.h - cp.border))) {
        return float4(float3(cp.borderR, cp.borderG, cp.borderB) * op, op);
    }
    float2 uv = px / float2(cp.w, cp.h);
    float4 c = sampleLayer(tex, texC, smp, uv, L, cp.w, cp.h);
    float a = clamp(c.a * L.mixAlpha, 0.0, 1.0) * cover;
    return float4(c.rgb * a, a);
}

// ---- 3D LUT (.cube) per input: source (BGRA or NV12) → LUT → premultiplied BGRA, same size ----

struct LutParams {
    float strength;
    float size;
    int premul;
    int pad;
    float dminR, dminG, dminB;
    float dmaxR, dmaxG, dmaxB;
};

kernel void lutKernel(texture2d<float> src [[texture(0)]],
                      texture2d<float, access::write> outTex [[texture(1)]],
                      texture2d<float> srcC [[texture(2)]],
                      texture3d<float> lut [[texture(3)]],
                      constant LayerParams &L [[buffer(0)]],
                      constant LutParams &lp [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint W = outTex.get_width(), H = outTex.get_height();
    if (gid.x >= W || gid.y >= H) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(W, H);
    float4 c = srcSample(src, srcC, smp, uv, L);
    float a = c.a;
    float3 rgb = (lp.premul != 0 && a > 0.0001) ? c.rgb / a : c.rgb;
    float3 dmin = float3(lp.dminR, lp.dminG, lp.dminB), dmax = float3(lp.dmaxR, lp.dmaxG, lp.dmaxB);
    float3 t = clamp((rgb - dmin) / max(dmax - dmin, float3(1e-5)), 0.0, 1.0);
    float n = lp.size;
    float3 g = lut.sample(smp, t * ((n - 1.0) / n) + 0.5 / n).rgb;
    rgb = mix(rgb, clamp(g, 0.0, 1.0), clamp(lp.strength, 0.0, 1.0));
    outTex.write(float4(rgb * a, a), gid);
}


// ---- Alpha / Fill & Key per input: fill (+ key from another input) → premultiplied BGRA ----

struct AlphaKeyParams {
    int mode;        // 1 = opaque (ignore alpha), 2 = key from another input
    int keyAlpha;    // key signal: 0 = luma of the key input, 1 = its alpha channel
    int invert;
    int shaped;      // fill is already multiplied by the key (shaped / premultiplied fill)
    float clipLow, clipHigh;
};

kernel void alphaKeyKernel(texture2d<float> fill [[texture(0)]],
                           texture2d<float, access::write> outTex [[texture(1)]],
                           texture2d<float> fillC [[texture(2)]],
                           texture2d<float> key [[texture(3)]],
                           texture2d<float> keyC [[texture(4)]],
                           constant LayerParams &LF [[buffer(0)]],
                           constant LayerParams &LK [[buffer(1)]],
                           constant AlphaKeyParams &kp [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint W = outTex.get_width(), H = outTex.get_height();
    if (gid.x >= W || gid.y >= H) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(gid) + 0.5) / float2(W, H);
    float4 f = srcSample(fill, fillC, smp, uv, LF);
    if (kp.mode == 1) {                                   // opaque: drop the source alpha
        float3 rgb = (LF.premul != 0 && f.a > 0.0001) ? f.rgb / f.a : f.rgb;
        outTex.write(float4(clamp(rgb, 0.0, 1.0), 1.0), gid);
        return;
    }
    float a = 1.0;
    if (LK.has != 0) {
        float4 k = srcSample(key, keyC, smp, uv, LK);
        a = kp.keyAlpha != 0 ? k.a : dot(k.rgb, float3(0.2126, 0.7152, 0.0722));
        a = clamp((a - kp.clipLow) / max(kp.clipHigh - kp.clipLow, 0.001), 0.0, 1.0);
        if (kp.invert != 0) a = 1.0 - a;
    }
    float3 rgb = (LF.premul != 0 && f.a > 0.0001) ? f.rgb / f.a : f.rgb;    // fill as delivered (no own alpha)
    // shaped fill already carries the key in its colour → use as premultiplied as-is (clamped to the key)
    float3 pm = kp.shaped != 0 ? min(rgb, float3(a)) : rgb * a;
    outTex.write(float4(pm, a), gid);
}

// ---- Advanced chroma key per input (colour difference): matte → choke / feather → despilled premultiplied BGRA ----

// Must match `ChromaKeyParams` in ChromaKey.swift.
struct ChromaKeyParams {
    float kr, kg, kb;     // screen colour
    float strength;       // how much of the screen's colour difference counts as screen (1 = exactly the key colour)
    float clipBlack, clipWhite;   // matte levels: below black = transparent, above white = solid
    float despill;        // 0…1: pull the screen colour out of the foreground, brightness kept
    int radius;           // filter pass: pixels
    int op;               // filter pass: 0 shrink (min), 1 grow (max), 2 soften (blur)
    int horizontal;       // filter pass: 1 = along x, 0 = along y
};

/// The key colour's strongest channel (1 green, 2 blue, 0 red): the matte measures how far a pixel leans to it.
static int keyPrimary(float3 k) { return k.g >= k.b ? (k.g >= k.r ? 1 : 0) : (k.b >= k.r ? 2 : 0); }

/// How much the primary channel stands above the other two, relative to its own level: light falloff
/// on the screen (darker corners) barely changes it, unlike a plain difference.
static float screenRatio(float3 c, int p) {
    float m = max(c[(p + 1) % 3], c[(p + 2) % 3]);
    return (c[p] - m) / max(c[p], 0.02);
}

/// The matte straight from the colour (before shrink / grow / soften): 1 foreground, 0 screen.
static float rawMatte(float4 c, constant ChromaKeyParams &kp) {
    float3 k = float3(kp.kr, kp.kg, kp.kb);
    int p = keyPrimary(k);
    float s = screenRatio(c.rgb, p) / max(screenRatio(k, p), 0.02) * kp.strength;
    s = clamp(s, 0.0, 1.0) * smoothstep(0.02, 0.08, c[p]);     // near black: foreground (sensor noise has no hue)
    return clamp((1.0 - s - kp.clipBlack) / max(kp.clipWhite - kp.clipBlack, 0.001), 0.0, 1.0) * c.a;
}

kernel void chromaMatteKernel(texture2d<float> tex [[texture(0)]],
                              texture2d<float, access::write> matte [[texture(1)]],
                              texture2d<float> texC [[texture(2)]],
                              constant LayerParams &L [[buffer(0)]],
                              constant ChromaKeyParams &kp [[buffer(1)]],
                              uint2 gid [[thread_position_in_grid]]) {
    uint W = matte.get_width(), H = matte.get_height();
    if (gid.x >= W || gid.y >= H) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 c = srcSample(tex, texC, smp, (float2(gid) + 0.5) / float2(W, H), L);
    if (L.premul != 0 && c.a > 0.0001) c.rgb /= c.a;
    matte.write(float4(rawMatte(c, kp)), gid);
}

/// Around an edge pixel (radius 3): mean colour of the clear screen (B) and of the solid foreground (F) by the raw
/// matte. false when one side isn't there (not an edge, or hair finer than the radius).
static bool edgeColours(texture2d<float> tex, texture2d<float> texC, sampler smp, texture2d<float> raw, int2 g,
                        constant LayerParams &L, thread float3 &B, thread float3 &F) {
    int W = raw.get_width(), H = raw.get_height();
    float3 sb = 0.0, sf = 0.0; float nb = 0.0, nf = 0.0;
    for (int dy = -3; dy <= 3; dy++) for (int dx = -3; dx <= 3; dx++) {
        int2 q = clamp(g + int2(dx, dy), int2(0), int2(W - 1, H - 1));
        float m = raw.read(uint2(q)).r;
        if (m > 0.1 && m < 0.9) continue;
        float4 c = srcSample(tex, texC, smp, (float2(q) + 0.5) / float2(W, H), L);
        if (L.premul != 0 && c.a > 0.0001) c.rgb /= c.a;
        if (m <= 0.1) { sb += c.rgb; nb += 1.0; } else { sf += c.rgb; nf += 1.0; }
    }
    if (nb < 1.0 || nf < 1.0) return false;
    B = sb / nb; F = sf / nf;
    return true;
}

/// Edge band only (where the raw matte flips within 2 px): alpha = where the pixel sits on the line from the
/// local screen colour to the local foreground colour. The colour-difference matte alone calls a mix of a warm
/// foreground and a pale screen solid (its green doesn't stand out), which leaves a coloured outline.
kernel void matteEdgeKernel(texture2d<float> tex [[texture(0)]],
                            texture2d<float> raw [[texture(1)]],
                            texture2d<float> texC [[texture(2)]],
                            texture2d<float, access::write> refined [[texture(3)]],
                            constant LayerParams &L [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    int W = raw.get_width(), H = raw.get_height();
    if (int(gid.x) >= W || int(gid.y) >= H) return;
    float a = raw.read(gid).r, lo = a, hi = a;
    for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++) {
        float m = raw.read(uint2(clamp(int2(gid) + int2(dx, dy), int2(0), int2(W - 1, H - 1)))).r;
        lo = min(lo, m); hi = max(hi, m);
    }
    if (hi - lo > 0.5) {
        constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
        float3 B, F;
        if (edgeColours(tex, texC, smp, raw, int2(gid), L, B, F)) {
            float4 c = srcSample(tex, texC, smp, (float2(gid) + 0.5) / float2(W, H), L);
            if (L.premul != 0 && c.a > 0.0001) c.rgb /= c.a;
            float3 d = F - B;
            if (dot(d, d) > 0.0025) {
                float t = clamp(dot(c.rgb - B, d) / dot(d, d), 0.0, 1.0);
                // only a pixel that really lies on that line is a mix (a dark fold beside the edge is not)
                float off = length(c.rgb - B - t * d) / length(d);
                a = mix(a, min(a, t), 1.0 - smoothstep(0.15, 0.3, off));
            }
        }
    }
    refined.write(float4(a), gid);
}

/// One direction of shrink / grow / soften on the matte (run twice, x then y).
kernel void matteFilterKernel(texture2d<float> src [[texture(0)]],
                              texture2d<float, access::write> dst [[texture(1)]],
                              constant ChromaKeyParams &kp [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
    int W = src.get_width(), H = src.get_height();
    if (int(gid.x) >= W || int(gid.y) >= H) return;
    int2 d = kp.horizontal != 0 ? int2(1, 0) : int2(0, 1);
    int r = kp.radius;
    float v = kp.op == 0 ? 1.0 : 0.0, sum = 0.0, wsum = 0.0;
    float sigma = max(float(r) * 0.5, 0.5);
    for (int i = -r; i <= r; i++) {
        int2 q = clamp(int2(gid) + d * i, int2(0), int2(W - 1, H - 1));
        float m = src.read(uint2(q)).r;
        if (kp.op == 0) v = min(v, m);
        else if (kp.op == 1) v = max(v, m);
        else { float w = exp(-float(i * i) / (2.0 * sigma * sigma)); sum += m * w; wsum += w; }
    }
    dst.write(float4(kp.op == 2 ? sum / wsum : v), gid);
}

kernel void chromaComposeKernel(texture2d<float> tex [[texture(0)]],
                                texture2d<float, access::write> outTex [[texture(1)]],
                                texture2d<float> texC [[texture(2)]],
                                texture2d<float> matte [[texture(3)]],
                                texture2d<float> raw [[texture(4)]],
                                texture2d<float> refined [[texture(5)]],
                                constant LayerParams &L [[buffer(0)]],
                                constant ChromaKeyParams &kp [[buffer(1)]],
                                uint2 gid [[thread_position_in_grid]]) {
    uint W = outTex.get_width(), H = outTex.get_height();
    if (gid.x >= W || gid.y >= H) return;
    constexpr sampler smp(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 c = srcSample(tex, texC, smp, (float2(gid) + 0.5) / float2(W, H), L);
    if (L.premul != 0 && c.a > 0.0001) c.rgb /= c.a;
    float a = matte.read(gid).r;
    float3 k = float3(kp.kr, kp.kg, kp.kb);
    int p = keyPrimary(k);
    // an edge pixel (hair, motion blur, the outline) is foreground mixed with screen: take the screen's share out
    // — the local screen colour where there is one nearby, else the key colour — by the unfiltered matte, so a
    // softened or shrunk edge doesn't tint solid pixels
    float3 rgb = c.rgb;
    float ar = refined.read(gid).r;
    if (ar > 0.02 && ar < 0.999) {
        float3 B = k, F;
        edgeColours(tex, texC, smp, raw, int2(gid), L, B, F);
        rgb = mix(rgb, clamp((rgb - (1.0 - ar) * B) / ar, 0.0, 1.0), smoothstep(0.02, 0.2, ar));
    }
    // despill: the primary channel may not stand above the stronger of the other two; the brightness that
    // takes away is given back evenly, so a green-lit edge turns neutral instead of dark
    float spill = max(0.0, rgb[p] - max(rgb[(p + 1) % 3], rgb[(p + 2) % 3])) * kp.despill;
    float y0 = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    rgb[p] -= spill;
    rgb += y0 - dot(rgb, float3(0.2126, 0.7152, 0.0722));
    outTex.write(float4(clamp(rgb, 0.0, 1.0) * a, a), gid);
}
