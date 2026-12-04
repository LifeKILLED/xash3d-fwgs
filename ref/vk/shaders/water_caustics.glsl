#ifndef WATER_CAUSTICS_GLSL
#define WATER_CAUSTICS_GLSL

#include "noise.glsl"

vec3 waterCausticNoise(vec3 position)
{
    uvec3 cell = uvec3(ivec3(floor(position)));
    vec3 f = fract(position);
    vec3 weight = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

    vec3 x00 = mix(rand3_f01(cell), rand3_f01(cell + uvec3(1, 0, 0)), weight.x);
    vec3 x10 = mix(rand3_f01(cell + uvec3(0, 1, 0)), rand3_f01(cell + uvec3(1, 1, 0)), weight.x);
    vec3 x01 = mix(rand3_f01(cell + uvec3(0, 0, 1)), rand3_f01(cell + uvec3(1, 0, 1)), weight.x);
    vec3 x11 = mix(rand3_f01(cell + uvec3(0, 1, 1)), rand3_f01(cell + uvec3(1, 1, 1)), weight.x);
    return mix(mix(x00, x10, weight.y), mix(x01, x11, weight.y), weight.z);
}

float waterCausticFocus(vec3 position, float pixel_radius, float time)
{
    const float cell_size = 24.0;
    float detail = 1.0 - smoothstep(0.05, 0.25, pixel_radius / cell_size);
    if (detail <= 0.0)
        return 1.0;

    // Sample a solid texture in world space. A rotated lattice and an animated 3D warp bend its ridges.
    const mat3 rotation = mat3(0.80, 0.60, 0.00, -0.48, 0.64, 0.60, 0.36, -0.48, 0.80);
    vec3 p = rotation * position / cell_size;
    float animation_time = time * 15.0;
    vec3 warp = waterCausticNoise(p * 0.63 + animation_time * vec3(0.09, -0.05, 0.08)) - 0.5;
    vec3 field = waterCausticNoise(p + 0.85 * warp + animation_time * vec3(-0.13, 0.10, 0.06));

    // The noise isosurface gives curved bright bands where it meets the receiving geometry.
    float distance_to_ridge = abs(field.x - 0.5 + 0.20 * (field.y - 0.5));
    float ridge = 1.0 - smoothstep(0.018, 0.11, distance_to_ridge);
    float focus = 0.55 + (1.3 + 1.9 * field.z) * ridge * ridge;
    return mix(1.0, focus, detail);
}

vec3 waterCausticIrradiance(ivec2 pix)
{
    float water_mask = imageLoad(emissive, pix).w;
    if (!(water_mask > 0.0))
        return vec3(0);

    vec4 position = imageLoad(position_t, pix);
    float focus = waterCausticFocus(position.xyz, ubo.ubo.ray_cone_width * position.w, ubo.ubo.time);
    return vec3(water_mask * focus);
}

#endif
