#define GLSL
#include "ray_interop.h"
#undef GLSL

layout(set = 0, binding = 2) uniform UBO { UniformBuffer ubo; } ubo;
layout(set = 0, binding = 6) uniform sampler2D textures[MAX_TEXTURES];
layout(set = 0, binding = 7) uniform samplerCube skybox;
#include "utils.glsl"
#include "skybox.glsl"
#include "spherical_harmonics.glsl"
#include "lightcache_dispatch.glsl"
#include "lc_bounce_cache_rays.glsl"

layout(set = 0, binding = 10, rgba16f) uniform readonly image2D lc_direct_sh1;
layout(set = 0, binding = 11, rgba16f) uniform readonly image2D lc_direct_sh2;
#ifdef LC_CACHE_BOUNCE_INPUT_SH1
layout(set = 0, binding = 12, rgba16f) uniform readonly image2D LC_CACHE_BOUNCE_INPUT_SH1;
layout(set = 0, binding = 13, rgba16f) uniform readonly image2D LC_CACHE_BOUNCE_INPUT_SH2;
#endif
layout(set = 0, binding = 14, rgba16f) uniform writeonly image2D LC_CACHE_BOUNCE_OUTPUT_SH1;
layout(set = 0, binding = 15, rgba16f) uniform writeonly image2D LC_CACHE_BOUNCE_OUTPUT_SH2;

layout(set = 0, binding = 20, rgba32f) uniform readonly image2D lc_bounce_ids;
layout(set = 0, binding = 21, rgba32f) uniform readonly image2D lc_bounce_normals0;
layout(set = 0, binding = 22, rgba32f) uniform readonly image2D lc_bounce_colors0;

vec3 lcCacheBounceHit(int id, uint packed_normal, uint packed_color, vec3 direction)
{
    if (id == LC_CACHE_BOUNCE_SKY)
        return sampleSkybox(direction);

    ivec2 target = lightcachePixel(uint(id - 1), ivec2(LIGHTCACHE_SIDE));
    vec3 normal = normalDecode(lcCacheUnpackNormal(packed_normal));
    SH direct = SH(imageLoad(lc_direct_sh1, target), imageLoad(lc_direct_sh2, target).xy);
    vec3 lighting = project_SH_irradiance(direct, normal);
#ifdef LC_CACHE_BOUNCE_INPUT_SH1
    SH indirect = SH(imageLoad(LC_CACHE_BOUNCE_INPUT_SH1, target), imageLoad(LC_CACHE_BOUNCE_INPUT_SH2, target).xy);
    lighting += project_SH_irradiance(indirect, normal);
#endif
    return lighting * lcCacheUnpackBaseColor(packed_color) / 6.28318530718;
}

void updatePixel(ivec2 pix)
{
    SH indirect = SH(vec4(0), vec2(0));
    if (lightcacheValidPixel(pix) && !lightcacheUpdateDisabled()) {
        vec3 position, normal;
        lightcacheSurface(lightcacheIndex(pix), position, normal);
        ivec4 ids = ivec4(imageLoad(lc_bounce_ids, pix));
        uvec4 normals = uvec4(imageLoad(lc_bounce_normals0, pix));
        uvec4 colors = uvec4(imageLoad(lc_bounce_colors0, pix));
        for (int i = 0; i < 4; ++i) {
            int id = ids[i];
            if (id == 0)
                continue;
            vec3 direction = lcCacheBounceDirection(pix, i, normal);
            vec3 radiance = lcCacheBounceHit(id, normals[i], colors[i], direction);
            // Integrate the incident-radiance SH over the uniform hemisphere PDF.
            accumulate_SH(indirect, irradiance_to_SH(radiance, direction), 6.28318530718 / 4.0);
        }
    }

    imageStore(LC_CACHE_BOUNCE_OUTPUT_SH1, pix, clamp(indirect.shY, vec4(-65504), vec4(65504)));
    imageStore(LC_CACHE_BOUNCE_OUTPUT_SH2, pix, vec4(clamp(indirect.CoCg, vec2(-65504), vec2(65504)), 0, 0));
}
