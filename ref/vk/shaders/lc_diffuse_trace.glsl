#ifndef LC_DIFFUSE_TRACE_GLSL
#define LC_DIFFUSE_TRACE_GLSL

#include "lc_trace.glsl"
#include "trace_simple_blending.glsl"
#include "dielectric_fresnel.glsl"

struct LcDiffuseRay {
    vec3 direction;
    float first_distance;
    vec4 blending;
    bool crossed_water;
    float transmission;
    float water_density;
};

LcDiffuseRay lcTraceDiffuseRay(rayQueryEXT query, vec3 origin, vec3 direction)
{
    LcDiffuseRay ray = LcDiffuseRay(direction, 0.0, vec4(0, 0, 0, 1), false, 1.0, 0.0);

    for (int segment = 0; segment < 2; ++segment) {
        lcTraceRay(query, origin, ray.direction, segment == 0);
        bool hit = rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionTriangleEXT;
        float distance = hit ? rayQueryGetIntersectionTEXT(query, true) : LC_TRACE_DISTANCE;
        vec4 blend = traceBounceBlending(origin, ray.direction, distance);
        ray.blending.rgb += ray.blending.a * ray.transmission * blend.rgb;
        ray.blending.a *= blend.a;
        if (segment != 0 || !hit)
            break;

        ray.first_distance = distance;
        uint index = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true) +
            rayQueryGetIntersectionGeometryIndexEXT(query, true));
        Material material = getKusok(index).material;
        if ((material.surface_flags & SURFACE_FLAG_LIQUID) == 0u || !rayQueryGetIntersectionFrontFaceEXT(query, true))
            break;

        Geometry surface = readHitGeometry(query, 0.0, rayQueryGetIntersectionBarycentricsEXT(query, true));
        ray.crossed_water = true;
        ray.water_density = material.liquid_fog.a;
        float ior = material.refraction_ior > 1.0 ? material.refraction_ior : WATER_REFRACTION_IOR;
        // Keep this sample stable across frames. Wave focusing is applied at the receiver.
        ray.transmission = 1.0 - dielectricFresnel(dot(direction, surface.normal_geometry), ior);
        ray.direction = refract(direction, -surface.normal_geometry, ior);
        if (ray.transmission <= 0.0 || dot(ray.direction, ray.direction) < 1e-8) {
            ray.transmission = 0.0;
            break;
        }
        origin = surface.pos + surface.normal_geometry * 0.01;
    }
    return ray;
}

#endif
