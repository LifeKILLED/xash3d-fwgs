# Lighting passes

`rt.json` builds two direct-lighting variants. Changing `rt_projected_sampling`
loads the selected variant and invalidates temporal history. The bypassed passes
and their branch-local images, including history, are absent from that graph.

- Direct: LTC lookup + frame-shifted joint-UV blue noise, followed by shadow preparation,
  Heitz noise, noise smoothing, horizontal and vertical shadow filters. Preparation
  encodes the correlated estimates once per pixel, outside the filter tap loops.
  The noise estimator reads separate diffuse/specular lighting signals with
  analytic illumination, revealage, the compositor's
  previous-frame exposure and sRGB output curve applied. Values are clamped to
  the visible [0,1] range for noise estimation only. Thus shadow noise revealed
  by increased exposure increases the filter footprint. Other lighting/emissive
  contributions are omitted from this visibility approximation; shading changes
  can also increase the estimated noise, but analytic shading is never blurred.
  Material color is excluded so texture edges do not alter the shadow footprint.
  Along each valid line segment, the noise estimator subtracts the gradient
  variation explained by a single transition. A 3x3 box average smooths the
  remaining noise estimate, and the Gaussian sigma scales linearly with it.
  The vertical filter reprojects and accumulates the normalized shadowed and
  unshadowed estimates in linear space for each lobe, with up to four frames of
  effective history. A surface-validated bilinear footprint and a current-frame
  shadow range reduce stale history. The resulting ratio modulates current
  analytic lighting at the center pixel. Specular visibility samples use each
  light's analytic LTC contribution as their weight, keeping colored lights
  consistent with the final sum. This approximates specular-weighted penumbrae
  with area-averaged visibility.
- Projected direct: `rt_projected_sampling 1` uses projected solid angle for
  polygon lights and stochastic visible-disc sampling for point lights. It
  re-evaluates one history donor per `3×3` block with the donor's original random
  vector. Filtered temporal gradients control separate diffuse and specular
  histories with bilinear surface reprojection. The default of `0` selects LTC
  and Heitz. See [the implementation plan](PROJECTED_DIRECT_ASVGF_PLAN.md).
- Each variant binds its own diffuse and specular results directly to the
  compositor and the diffuse GI anti-lag gate.
- Cache: CPU uploads surface ranges on initialization and brush transforms each
  frame. GPU clear/raster passes prepare the lightmap geometry, then point and
  polygon passes refresh its direct diffuse SH. A blue-noise ray pass records
  lightmap hits, four SH transfers reuse those hits, and a final pass combines
  current direct SH with indirect SH accumulated at the same lightmap texel.
  The combined SH is shared by diffuse GI, reflection and primary transparency. Four rays
  sample a 2x2 joint UV blue-noise block per texel, with one shared random shift
  per frame. Indirect history is set in `lc_bounce_cache_config.glsl`. The cache retains its
  512x512 cache for lightmap page zero and its studio-model lightmap lookup.
  Spotlights use the uploaded surface-to-light direction, matching direct lighting.
  Environment lights (sun) use sky visibility; on a miss, alpha-tested occluders
  are checked across the full ray interval.
- Diffuse GI: half-resolution `lc_bounce` → firefly rejection → Poisson
  reconstruction and SH formation → temporal reprojection of SH coefficients →
  two switchable bilateral SH blur passes → SH projection onto the shading normal
  from the normal map. The compositor reads that resolved irradiance directly.
  There is no temporal accumulation of resolved diffuse RGB.
  Each screen-space GI sample traces one segment and shades its hit with the
  combined lightmap. Both cache and screen-space GI sample the skybox on
  a sky brush. Ray misses and other hits without a cache texel contribute zero.
  SH history uses a bilinear previous-frame footprint validated against geometric
  normals and previous surface positions, with explicit age and frame stamps.
  Normal maps do not gate or modify the coefficient history. The 8-frame
  accumulation is stored before spatial blur, so blur never feeds back into it.
  A separate unaccumulated direct-diffuse luminance history follows the same
  validated SH footprint. Strong absolute and relative changes shorten SH
  history, reaching an immediate reset for large flashes/on-off transitions.
  This perceptual anti-lag gate is symmetric for brightening and darkening;
  small changes near black are suppressed by an absolute threshold. Thresholds
  are defined in `diffuse_gi_sh_temporal.comp` in linear, unexposed lighting units.
- Reflections: full-resolution `lc_reflection` → firefly rejection → spatial
  reuse → reflection radiance history with parallax validation. This separate
  lobe retains the source-branch ASVGF accumulation/variance code. Its defaults
  live in `indirect_temporal_config.glsl`, keeping the CPU UBO small.
  Sky brushes and misses return skybox radiance with the same exposure as the
  primary sky. They retain zero hit distance/identity for environment history.
- Transparency: `primary_ray` follows one transmitted path and writes the first
  opaque hit to the full-resolution G-buffer. Its final segment supplies the
  view vector for direct lighting and reflection tracing. Each translucent
  interface uses emission and one reflected ray shaded from the cache or skybox.
  Positive `refraction_ior` splits the transport into dielectric reflection and
  transmission by Fresnel. Legacy alpha and decal coverage add cached diffuse
  lighting and reuse the reflected ray's radiance when their surface has no
  cache entry. Opaque decal coverage stops transmission and covers underlying
  emission. Vanilla face culling and two-sided liquid and physical interfaces
  follow the material rules in `../ray_materials.md`.
  The pass accumulates premultiplied linear radiance and opacity, including fog
  along the ray, in a full-resolution RGBA16F image. The compositor blends it
  over the normally lit G-buffer or the sky before exposure. Existing reprojection,
  denoising and reservoir reuse for the opaque hit use their original algorithms.
- `mix_direct` initializes the linear HDR opaque color after direct lighting.
  `mix_diffuse_gi` and `mix_reflection` add their resolved lobes immediately
  after each branch. The mixes apply material weighting and select the lobes
  used by debug views.
- `postprocess.comp` composites translucency and emission, meters exposure
  and generates the bloom source from the accumulated opaque color.
  `bloom_composite.comp` applies bloom and the output curve.

`rt_bounces 0` disables screen-space diffuse GI and positive values enable it.
`rt_denoise_gi_by_sh` and
`rt_spatial_reconstruction` default to 1; existing saved values are respected.
Set both to 1 when testing the complete spatial denoising chain with an old
configuration.

- `vk_gi_sh_blur 0` bypasses both rotated SH blur
  dispatches; irradiance resolve reads the pre-blur SH signal instead.
- `rt_gi_poisson 0` independently disables spatial Poisson reconstruction.
- `rt_gi_sh_temporal` defaults to 1 and controls coefficient history before blur.
  Existing saved values are respected; 0 copies current SH through this stage.
- `rt_disable_reprojection 1` bypasses SH reprojection, reflection radiance
  accumulation, and both direct histories. Analytic direct uses a static noise
  mask in this mode. Path reservoir reuse remains separate.

Temporal histories reset when the resolution or signal settings change.
The analytic shadow noise estimator and final compositor share previous-frame
auto exposure. Projected direct history uses linear radiance before exposure.

Build from the repository root with `python waf build`.

## Storage images

Sebastian reflects each active shader and records the first and last pass that
binds each image. Two temporary images can use the same physical image when
their intervals are disjoint and their formats and extents match. Each
`prev_*` image and its current-frame partner normally keep their own
allocations. `$images.single_history` lists history outputs that can be
overwritten on the same image. List only outputs that write every readable
texel or invalidate omitted texels through a frame stamp. Reads before the
first write use the persistent image directly. Later reads use a copy taken
just before that write. Snapshot images share the regular temporary pool.
Use `$images.persistent` for other cross-frame state such as the lightmap G-buffer.

`$images.extents` defines fixed sizes or per-axis frame divisors. Divisions
round up, and `tiles` can multiply the resulting dimensions for packed images.
Passes can select a named extent with `dispatch`. For a count before and after
pooling, run Sebastian with `--image-stats` and the desired `--variant`.

## HDR bloom

`rt_bloom` defaults to 1; 0 preserves the original display conversion and bypasses
bloom contribution. `rt_debug_display_only BLOOM_SOURCE` shows the thresholded
source, and `BLOOM` shows the halo alone. Existing debug views bypass bloom.

All tuning lives in `bloom_config.glsl`: threshold, soft knee, intensity, tent
radius, active level count (1..5), normalized level weights, and separate emission,
lighting and sky weights. Defaults are 1.0 for emission and 0.5 for lighting/sky.
The soft bright pass operates separately on exposed emission and material-shaded
lighting, after revealage. Sky is identified by nonpositive primary hit distance.
Legacy additive sprites remain composited in sRGB and do not feed bloom.

The compositor initially writes the full-resolution RGBA16F source to
`bloom_a`. The other ping-pong image, `bloom_b`, is half-width.
Five 13-tap downsample passes pack floor-sized levels (1/2 through 1/32) vertically
into the two ping-pong images. Four tent upsample passes reconstruct level zero.
Each pass copies earlier levels needed by later passes to the opposite image;
there is no in-dispatch read/write aliasing. Sampling clamps to each rectangle,
including at odd resolutions. Tiny render targets automatically reduce the level
count. Inactive levels are skipped, with earlier rectangles copied through so
the final result always resides in `bloom_b`. Pyramid passes dispatch over the
half-width atlas, and invocations outside useful rectangles exit.

The final pass adds bloom to exposed linear HDR, converts to sRGB, then performs
legacy additive blending. Auto-exposure continues metering the unexposed scene,
without bloom feedback. There is no new tone mapper or temporal bloom history.

## Procedural wave controls

Material `wave_scale` (0.01..100) multiplies wavelength and height together,
preserving normal slope. `wave_strength` (0..10) multiplies slope; zero disables
procedural waves while retaining any material normal map. These are authored in
`.mat` patches and passed directly to the shader, with no global cvar multipliers.
The primary transparency signal is composited without temporal history.
