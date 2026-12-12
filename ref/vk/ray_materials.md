## Material AO and relief mapping

| Key | Meaning | Default |
| --- | --- | --- |
| `ao_map` | Linear texture, R channel: 0 occluded, 1 open | No map (AO 1) |
| `ao_strength` | AO strength, 0..1 | 1 |
| `height_map` | Linear texture, R channel: 0 lowest, 1 highest | No map |
| `height_scale` | Full virtual height range in world units, 0..65504; 0 disables relief mapping | 0 (disabled) |
| `height_center` | Height value at the geometric surface, 0..1 | 0.5 |

For example, extend an existing material using paths relative to its `.mat` file:

```
{
    "for" "BRICK1"
    "inherit" "$current"
    "ao_map" "brick_ao.png"
    "ao_strength" "1"
    "height_map" "brick_height.png"
    "height_scale" "2"
    "height_center" "0.5"
}
```

Both maps and scalar settings participate in material inheritance and reload.
AO is `mix(1, texture.r, ao_strength)` and is stored in `material_rmxx.b`;
R/G remain roughness/metalness and W remains reserved. The material debug view
shows these three channels. AO attenuates opaque diffuse GI and indirect
reflections after filtering. Reflection occlusion currently uses the same scalar
AO, without bent normals or a directional specular-occlusion model. Direct
diffuse/specular, emission and water caustics are not multiplied by AO.
Decals blend their AO with coverage; a decal without an AO map contributes AO 1.
Translucent reflections and their uncached diffuse fallback also use AO. Their
combined direct/indirect diffuse light cache is left unchanged to preserve direct
lighting. AO does not alter diffuse transfers inside the light cache.

Relief mapping runs after a committed camera-path hit, before material texture
sampling, with up to 12 linear steps followed by 4 binary boundary refinements.
It also runs on camera-path hits behind transparency, but not on reflection or
light-cache rays. All surface maps, including AO and normal maps, use the resulting
UV and the original ray-cone texture gradients. Decals keep their own projection.
Virtual height is `(height - height_center) * height_scale`; positive height
extends toward the incident side of the geometric plane. Triangle derivatives
preserve UV scale and mirrored/skewed mapping. Degenerate UVs skip relief;
grazing-angle excursions are bounded to one UV tile across the layer.
The sampled height is not stored in the G-buffer. Hit position, previous position,
depth, silhouette, shadow rays and alpha-test intersection decisions remain
geometric; there is no ray recheck or height-map self-shadowing.
Set `height_scale 0` to disable relief while retaining the maps and material AO.

## Transparency and procedural waves

Materials preserve the game's alpha blending by default. `refraction_ior`
selects physical transparency.

| Key | Values | Default |
| --- | --- | --- |
| `refraction_ior` | `0` keeps vanilla alpha and straight transmission, `1`–`11` selects physical transparency | `0` |
| `wave_scale` | `0.01`–`100`, wavelength and height scale | `1` |
| `wave_strength` | `0`–`10`, procedural normal slope strength | `0` |

**Glass and toxins:** no optical override is required. With `refraction_ior 0`,
the ray continues straight and the complete shaded surface is blended with the
background using texture alpha × material alpha × entity alpha. World liquids
also retain the engine's `movevars.wateralpha`. A fully opaque surface stays
opaque; zero alpha reveals the background. Vanilla translucent faces follow the
raster winding/culling convention for both primary and continued rays; the
back face of a closed brush is not an additional alpha layer. Distinct panes
still blend independently. Liquids remain two-sided for vanilla views from below and physical entry/exit.
Coincident reversed BSP water copies marked `SURF_UNDERWATER` are skipped before tessellation.
Surface color, diffuse/specular lighting, and emission all participate in the surface result. Existing `.rad`
and per-surface `_light` emission sources are preserved.

**Water:** explicitly set the following in a `.mat` block:

```
{
    "for" "!WATERBLUE"
    "inherit" "$current"
    "refraction_ior" "1.333"
    "roughness" "0"
    "wave_scale" "1"
    "wave_strength" "1"
}
```

A positive `refraction_ior` replaces texture/material/entity alpha with exact
Fresnel reflectance at the ray hit. The uncovered dielectric interface reflects
with weight `F` and transmits with weight `1-F`. A single mirror ray samples the
reflection hit's light cache, material color and emission, or the skybox with a
roughness-dependent mip level. The reflected surface supplies the color of the
dielectric reflection. Legacy alpha materials and decals use cached diffuse
lighting, with the mirror ray as a fallback when their surface has no cache entry.

The geometric triangle normal is oriented toward the incoming ray. When a
perturbed normal would send either ray to the wrong side, both directions and
Fresnel are recalculated using the geometric normal. Secondary rays use a small
offset on their side of the plane to clear coplanar copies.

Decals are applied after IOR-to-alpha conversion, on primary and subsequent
hits. A decal of coverage `D` produces `alpha = D + (1-D)*surface_alpha`.
Opaque stickers stop transmission, their material maps blend normally, and they
cover underlying emission. The first opaque hit along the transmitted path is
shaded by the main lighting passes. The translucent layers are composited over
that result or the skybox using their accumulated color and opacity.

The exterior is assumed to have IOR 1; entry uses `1 / refraction_ior`, exit uses
`refraction_ior`. `refraction_ior 1` gives zero interface opacity and no bending,
whereas `0` preserves the original alpha. Total internal reflection gives alpha 1.
Values between 0 and 1, negative values, and values above 11 are rejected.

Waves are independent of transparency. They can be enabled on a vanilla material
or disabled on physical water with `wave_strength 0`. Wave scale multiplies both
wavelength and height, preserving slope. There are no global wave cvars.
The shipped water list enables waves initially. The final override file can tune
or disable them; it takes precedence over resource-pack and map materials.

RT fog uses `vk_fog` and the raster renderer's LINEAR, EXP and EXP2 equations.
The primary ray accumulates fog before exposure. Sky fog keeps the raster skybox
setting and engine density reduction. Debug buffer views remain available without
camera fog.

Transmission through a liquid applies EXP fog over each underwater ray segment,
including when looking down through the surface from air. Colour and density come
from the original brush texture's `fogParams`, using the same conversion as camera
water fog (RGB / 255, density * 0.000025), even if a PBR material replaces its maps.
Fog stops at an exit face and continues through transparent objects within the
liquid. This works with both vanilla alpha and physical refraction. Opaque water
still hides its background. A single current liquid medium is tracked; overlapping
or nested liquid volumes are not resolved with a medium stack.

## Override files and precedence

The loader reads, in order:

1. `pbr/materials.mat`.
2. WAD-specific material files.
3. Map-specific `pbr/maps/<mapname>.bsp/<mapname>.mat`.
4. Optional renderer/user `water_physical_refraction.mat` (source: `data/valve/water_physical_refraction.mat`,
   alongside the `bluenoise2d` directory, independent of the PBR resource pack).
   This final layer takes precedence over all of the above.

Use `for` then `inherit "$current"` to preserve the previously loaded texture maps,
colors, roughness, and metalness, then set the fields to override. For a
render-mode-specific material, put `for_rendermode` before `inherit`.
Later mappings replace earlier ones. Missing map textures are skipped.
`new` and named `inherit`/`use` remain supported by the existing loader.

The shipped override explicitly lists 31 water textures from `halflife.wad` and
`liquids.wad`, including the `!C2A5*` color variants and `WATER4B` used by water entities.
It does not override glass, toxins, or Xen fluids.
Loading follows the explicit order above, not alphabetical filenames.
`inherit "$current"` retains unspecified fields, including normal maps. For example,
`roughness 0` overrides the inherited roughness while `normal_scale 0` explicitly
disables an inherited normal map's perturbation without disabling procedural waves. Shader behavior never depends on a texture's name.

## Material architecture notes

- orig:
- HL: (how does this map?)
	- Render: Normal (по умолчанию), Color, Texture, Glow, Solid, Additive
	- Render FX: разные пульсации, строб, плавные переходы, Constant Glow, Distort, Hologram (Distort + fade)
- brush:
	- opaque:
		- "diffuse": pbr (diffuse, metallic, roughness, ...)
		- reflective: specular, ...
		- emissive
	- semi-opaque: alpha mask + same as opaque
	- transparent:
		- glass:
			- reflective
			- translucent + refractions
		- additive:
			- ???
- studio:
	- normal: ~same as opaque
	- float: ???
	- chrome:
		- reflective
	- glow shell
		- transparent-additive
	- x rendermode ???
- sprite
	- transparent additive:
		- fake bloom (rtx: just disable)
		- misc: smoke, explosions (rtx: custom shader?)
	- can generally be in all "HL Render/FX" modes
- beams:
	- can have custom color?
	- transparent additive
		- rtx: needs custom shader
	- can generally be in all "HL Render/FX" modes
- decals: ???
- rtx proposal:
- kusok
	- bool alpha_mask -- whether need to check alpha mask for boolean anyhit transparency
	- render modes:
		- opaque
			- emissive
			- diffuse
			- specular/reflection
		- transparent additive -- render_mode
			- force emissive
			- no diffuse, specular, ...
		- translucent -- render_mode
			- ? diffuse
			- (? specular)/reflection
			- refraction
		- sky?
			- emissive cubemap
