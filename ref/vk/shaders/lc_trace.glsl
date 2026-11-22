#ifndef LC_TRACE_GLSL
#define LC_TRACE_GLSL

// Cache and screen paths share the alpha-test policy and ray interval.
void lcTraceRay(rayQueryEXT query, vec3 origin, vec3 direction)
{
    rayQueryInitializeEXT(query, tlas, gl_RayFlagsCullFrontFacingTrianglesEXT,
        GEOMETRY_BIT_OPAQUE | GEOMETRY_BIT_ALPHA_TEST, origin, 0.0, direction, 10000.0);

    while (rayQueryProceedEXT(query)) {
        AlphaCandidateGeometry geometry = readCandidateAlphaGeometry(query);
        uint texture_id = getKusok(geometry.kusok_index).material.tex_base_color;
        // Sky uses a sentinel material ID, not an index into textures.
        if (texture_id == TEX_BASE_SKYBOX ||
            textureLod(textures[nonuniformEXT(texture_id)], geometry.uv, 2.0).a >= 0.1)
            rayQueryConfirmIntersectionEXT(query);
    }
}

#endif
