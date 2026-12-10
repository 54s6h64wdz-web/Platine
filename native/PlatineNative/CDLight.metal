// Arc-en-ciel d'un CD : diffraction de la lumière par les sillons (pas de 1,6 µm sur un vrai CD).
// Modèle de Jos Stam (« Diffraction Shaders », SIGGRAPH 1999 ; GPU Gems, chap. 8), spectre d'Alan Zucconi.
// Pour chaque point : d'où vient la lumière, d'où on regarde → quelle longueur d'onde est renvoyée.
// Les sillons sont des cercles : la décomposition se fait le long du rayon, ce qui donne le « cône » qui part du centre.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float3 bump3y(float3 x, float3 yoffset) {
    float3 y = 1.0 - x * x;
    return saturate(y - yoffset);
}

/// Couleur d'une longueur d'onde (nm), de 400 (violet) à 700 (rouge)
static float3 spectral(float w) {
    float x = saturate((w - 400.0) / 300.0);
    const float3 c1 = float3(3.54585104, 2.93225262, 2.41593945);
    const float3 x1 = float3(0.69549072, 0.49228336, 0.27699880);
    const float3 y1 = float3(0.02312639, 0.15225084, 0.52607955);
    const float3 c2 = float3(3.90307140, 3.21182957, 3.96587128);
    const float3 x2 = float3(0.11748627, 0.86755042, 0.66077860);
    const float3 y2 = float3(0.84897130, 0.88445281, 0.73949448);
    return bump3y(c1 * (x - x1), y1) + bump3y(c2 * (x - x2), y2);
}

/// size : taille du disque (pt) ; tilt : inclinaison du téléphone ; le reste vient de l'Atelier reflets
[[ stitchable ]] half4 cdLight(float2 pos, half4 color, float2 size, float2 tilt,
                              float spacing, float orders, float eye, float lightH, float lightAng,
                              float lightDist, float gain, float intensity, float spec, float hole) {
    if (color.a < 0.01) return half4(0.0);
    float R = min(size.x, size.y) * 0.5;
    float2 p = (pos - size * 0.5) / R * 60.0;            // en mm : un CD fait 12 cm
    float r = length(p);
    if (r > 60.0 || r < hole * 60.0) return half4(0.0);
    float2 N = p / max(r, 0.001);                          // perpendiculaire aux sillons
    float3 P = float3(p, 0.0);
    float3 lightPos = float3(cos(lightAng) * lightDist + tilt.x * gain,
                             sin(lightAng) * lightDist + tilt.y * gain, lightH);
    float3 L = normalize(lightPos - P);
    float3 V = normalize(float3(0.0, 0.0, eye) - P);
    float u = abs(dot(L.xy + V.xy, N));
    float3 col = float3(0.0);
    for (int n = 1; n <= 8; n++) {
        if (float(n) > orders) break;
        col += spectral(u * spacing / float(n));
    }
    col *= intensity;
    col += exp(-pow(u / 0.035, 2.0)) * spec;               // reflet blanc (lumière renvoyée tout droit)
    col = saturate(col);
    // couleur posée par-dessus l'argent : opaque là où la lumière est forte, transparente ailleurs
    float a = max(col.r, max(col.g, col.b)) * float(color.a);
    return half4(half3(col * float(color.a)), half(a));
}
