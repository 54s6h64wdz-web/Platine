// Reflets du CD (mode expérimental, réglés dans l'Atelier reflets).
// 1. Reflets « arrondis » : diffraction de la lumière par les sillons (modèle de Jos Stam, « Diffraction Shaders »,
//    SIGGRAPH 1999 ; GPU Gems, chap. 8 ; spectre d'Alan Zucconi). Lumière + regard → longueur d'onde renvoyée.
// 2. Reflets « droits » : cônes arc-en-ciel qui partent du centre, bords bien droits ; l'inclinaison ouvre ou
//    referme leur angle et les fait tourner (demande de Mounir : plus satisfaisant que le rendu réaliste).
// 3. Autocollant (pochette) : papier imprimé brillant, éclairé par la même lumière (reflet blanc doux, sans arc-en-ciel).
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

/// Même chemin de 400 à 700 nm, mais avec les couleurs pastel de l'ancien disque (demande de Mounir, 16 déc. :
/// lavande, cyan, menthe, jaune, rose ; pas de rouge), qui s'effacent aux deux bouts comme le spectre
static float3 pastel(float w) {
    float x = saturate((w - 400.0) / 300.0);
    const float3 c[5] = { float3(0.788, 0.659, 1.0), float3(0.498, 0.890, 1.0), float3(0.612, 0.961, 0.627),
                          float3(1.0, 0.941, 0.541), float3(1.0, 0.612, 0.800) };
    const float s[5] = { 0.05, 0.27, 0.47, 0.65, 0.85 };
    float3 col = c[0];
    for (int i = 0; i < 4; i++) {
        if (x > s[i]) col = mix(c[i], c[i + 1], saturate((x - s[i]) / (s[i + 1] - s[i])));
    }
    return col * smoothstep(0.0, 0.12, x) * smoothstep(1.0, 0.88, x);
}

/// Position de la lampe (mm, repère du disque) : direction + décalage, déplacée par l'inclinaison
static float3 lampAt(float2 tilt, float lightH, float lightAng, float lightDist, float gain) {
    return float3(cos(lightAng) * lightDist + tilt.x * gain, sin(lightAng) * lightDist + tilt.y * gain, lightH);
}

/// size : taille du disque (pt) ; tilt : inclinaison du téléphone ; le reste vient de l'Atelier reflets
[[ stitchable ]] half4 cdLight(float2 pos, half4 color, float2 size, float2 tilt,
                              float spacing, float orders, float eye, float lightH, float lightAng,
                              float lightDist, float gain, float intensity, float spec, float hole,
                              float wInt, float wWidth, float wWidthGain, float wRot, float wRotGain, float wCount) {
    if (color.a < 0.01) return half4(0.0);
    float R = min(size.x, size.y) * 0.5;
    float2 p = (pos - size * 0.5) / R * 60.0;            // en mm : un CD fait 12 cm
    float r = length(p);
    if (r > 60.0 || r < hole * 60.0) return half4(0.0);
    float2 N = p / max(r, 0.001);                          // perpendiculaire aux sillons

    // 1. reflets arrondis (diffraction)
    float3 col = float3(0.0);
    if (intensity > 0.001 || spec > 0.001) {
        float3 P = float3(p, 0.0);
        float3 L = normalize(lampAt(tilt, lightH, lightAng, lightDist, gain) - P);
        float3 V = normalize(float3(0.0, 0.0, eye) - P);
        float u = abs(dot(L.xy + V.xy, N));
        float3 d = float3(0.0);
        for (int n = 1; n <= 8; n++) {
            if (float(n) > orders) break;
            d += pastel(u * spacing / float(n));
        }
        col += d * intensity;
        col += exp(-pow(u / 0.035, 2.0)) * spec;           // reflet blanc (lumière renvoyée tout droit)
    }

    // 2. reflets droits : cônes depuis le centre (la couleur ne dépend que de l'angle)
    if (wInt > 0.001) {
        float phi = atan2(p.y, p.x) * 57.29578;            // degrés, 0 = à droite, sens des aiguilles d'une montre
        float w = max(2.0, wWidth * (1.0 + wWidthGain * tilt.y));
        float rot = wRot + wRotGain * tilt.x;
        int count = int(clamp(wCount, 1.0, 4.0));
        for (int k = 0; k < 4; k++) {
            if (k >= count) break;
            float c = rot + float(k) * 360.0 / float(count);
            float dphi = fmod(phi - c + 540.0, 360.0) - 180.0; // écart à l'axe du cône, de -180 à 180
            float t = dphi / w;                              // -1 … 1 dans le cône
            if (abs(t) < 1.0) col += pastel(400.0 + (t + 1.0) * 150.0) * wInt;
        }
    }

    col = saturate(col);
    // couleur posée par-dessus l'argent : opaque là où la lumière est forte, transparente ailleurs
    float a = max(col.r, max(col.g, col.b)) * float(color.a);
    return half4(half3(col * float(color.a)), half(a));
}

/// Autocollant imprimé (pochette) : reflet brillant de la même lampe, sur ce qui est imprimé seulement
[[ stitchable ]] half4 stickerGloss(float2 pos, SwiftUI::Layer layer, float2 size, float2 tilt,
                                   float eye, float lightH, float lightAng, float lightDist, float gain,
                                   float gloss, float shine) {
    half4 c = layer.sample(pos);
    if (c.a < 0.01 || gloss < 0.001) return c;
    float R = min(size.x, size.y) * 0.5;
    float2 p = (pos - size * 0.5) / R * 60.0;
    float3 P = float3(p, 0.0);
    float3 L = normalize(lampAt(tilt, lightH, lightAng, lightDist, gain) - P);
    float3 V = normalize(float3(0.0, 0.0, eye) - P);
    float ndh = max(normalize(L + V).z, 0.0);                // papier plat : la normale regarde vers soi
    float s = pow(ndh, shine) + 0.25 * pow(ndh, shine * 0.1); // éclat net + halo satiné autour
    float fres = pow(1.0 - max(V.z, 0.0), 3.0) * 0.3;          // un peu plus brillant vers les bords
    float g = (s + fres) * gloss;
    half3 rgb = min(c.rgb + half3(g) * c.a, c.a);              // couleurs prémultipliées
    return half4(rgb, c.a);
}
