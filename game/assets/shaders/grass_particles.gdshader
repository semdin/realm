shader_type particles;
render_mode disable_velocity, disable_force;

// Grass on the grounds' terrain (maps/grounds/grounds_grass.gd), placed on
// the GPU round the camera, one layer per material (the dense detail layer
// by the camera, the field layer to the reach, the wildflowers).
//
// Each particle is one tuft at a point of a world lattice: its integer
// lattice coordinate (the emitter's, snapped by the script, plus the
// particle's place in the cell) is what every random of the tuft is hashed
// from, so a tuft is the same tuft whichever cell draws it and however often
// the grid follows the camera (hashing the float position reshuffled tufts
// on every metre walked: the same point came out a few ulps apart from two
// cells, and a sine hash blew that up).
//
// A tuft is set on the drawn ground (Terrain3D's height maps, bilinear, with
// its normal), kept only where the ground is painted with a grassy texture
// (its control maps, bilinear between the four texels, so the grass thins
// out along a path's edge) on gentle slopes, away from paving (grass_mask),
// thinned in patches by noise. Its colour is the ground's own under it (the
// texture there at a coarse mip, its tint, the colour map); COLOR.a carries
// how dry the field is there (a broad noise), for the tips. How it fades
// with distance is the draw shader's, every frame (grass_tuft.gdshader).
//
// Adapted from Terrain3D's particle example (addons/terrain_3d/extras/
// particle_example, MIT: Cory Petkovsek, Roope Palmroos and contributors).

#define MAX_REGIONS 1024

uniform sampler2D patch_noise : repeat_enable;
uniform float patch_scale = 0.045;
// The amount kept where the patch noise is low .. high (a flower layer keeps
// only its clumps).
uniform float patch_low = 0.12;
uniform float patch_high = 0.5;
uniform float patch_bias = 0.18;
uniform float dry_scale = 0.008;
uniform float wind_scale = 0.03;
uniform float wind_speed = 0.05;
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float wind_strength = 1.0;
// Bodies that part the grass: xyz and the radius (0: none). The lean is
// worked out per tuft here (30 times a second), not per vertex.
uniform vec4 actors[8];
uniform float part = 0.85;
// How much of this layer each terrain texture carries (0 none .. 1 full).
uniform float id_density[32];
uniform float density_scale = 1.0;
uniform float slope_min = 0.8;
uniform float height_min = 0.26;
uniform float height_max = 0.5;
uniform float width_scale = 1.0;
uniform float random_spacing = 0.9;
// Tufts past this (planar, from the camera when the grid last moved, plus a
// metre and a half of slack) are not placed at all; the draw shader fades
// them out before.
uniform float max_dist = 20.0;
// ... and nearer than this (less the slack) neither: a layer that only takes
// over beyond another (the far grass) places nothing inside it.
uniform float min_dist = 0.0;
// A layer's own seed, so two layers never stack the same pattern.
uniform uint salt = 0u;
uniform float macro_tint = 0.89;
uniform float colour_mip = 4.5;
uniform vec3 camera_position = vec3(0.0);
uniform vec3 terrain_origin = vec3(0.0);
uniform uint instance_rows = 1u;
uniform float instance_spacing = 0.4;
// Where the grounds' paving, floors and platforms lie on the ground
// (assets/terrain/grounds/grass_mask.png, baked by grounds_grass_bake.gd: 1 m
// cells over the map from mask_min): no grass there.
uniform sampler2D grass_mask : filter_linear, repeat_disable;
uniform vec2 mask_min = vec2(-1024.0);
uniform float mask_size = 2048.0;

uniform float _vertex_spacing = 1.0;
uniform float _vertex_density = 1.0;
uniform float _region_size = 1024.0;
uniform float _region_texel_size = 0.0009765625;
uniform int _region_map_size = 32;
uniform int _region_map[1024];
uniform highp sampler2DArray _height_maps : repeat_disable;
uniform highp sampler2DArray _control_maps : repeat_disable;
uniform highp sampler2DArray _color_maps : source_color, repeat_disable;
uniform highp sampler2DArray _texture_array_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 _texture_color_array[32];
uniform float _texture_uv_scale_array[32];

ivec3 get_index_coord(const vec2 uv) {
	vec2 r_uv = round(uv);
	ivec2 pos = ivec2(floor(r_uv * _region_texel_size)) + (_region_map_size / 2);
	int bounds = int(uint(pos.x | pos.y) < uint(_region_map_size));
	int layer_index = _region_map[pos.y * _region_map_size + pos.x] * bounds - 1;
	return ivec3(ivec2(mod(r_uv, _region_size)), layer_index);
}

// PCG-style hash of an integer pair.
uvec2 pcg2d(uvec2 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v = v ^ (v >> 16u);
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v = v ^ (v >> 16u);
	return v;
}

// Four uniform randoms in [0, 1) for a lattice point of this layer.
vec4 random4(ivec2 lattice) {
	uvec2 a = pcg2d(uvec2(lattice) + uvec2(salt * 7919u, salt * 104729u));
	uvec2 b = pcg2d(a ^ uvec2(0x9E3779B9u, 0x85EBCA6Bu));
	return vec4(vec2(a), vec2(b)) * (1.0 / 4294967296.0);
}

mat3 rotation_matrix(vec3 axis, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	float t = 1.0 - c;
	vec3 n = normalize(axis);
	return mat3(
		vec3(t * n.x * n.x + c, t * n.x * n.y - n.z * s, t * n.x * n.z + n.y * s),
		vec3(t * n.x * n.y + n.z * s, t * n.y * n.y + c, t * n.y * n.z - n.x * s),
		vec3(t * n.x * n.z - n.y * s, t * n.y * n.z + n.x * s, t * n.z * n.z + c));
}

mat3 align_to_vector(vec3 normal) {
	vec3 up = abs(normal.y) > 0.9999 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 tangent = normalize(cross(up, normal));
	vec3 bitangent = normalize(cross(tangent, normal));
	return mat3(tangent, normal, bitangent);
}

// One control texel: (amount of this layer, base id, overlay id, blend); a
// hole or no region gives none.
vec4 control_at(ivec3 index) {
	if (index.z < 0) {
		return vec4(0.0);
	}
	uint c = floatBitsToUint(texelFetch(_control_maps, index, 0).r);
	if (((c >> 2u) & 1u) != 0u) {
		return vec4(0.0);
	}
	int base = int(c >> 27u & 0x1Fu);
	int over = int(c >> 22u & 0x1Fu);
	float blend = float(c >> 14u & 0xFFu) * (1.0 / 255.0);
	return vec4(mix(id_density[base], id_density[over], blend), float(base), float(over), blend);
}

vec3 texture_colour(int id, vec2 world_xz) {
	float s = _texture_uv_scale_array[id] * 0.5;
	vec3 alb = textureLod(_texture_array_albedo, vec3(world_xz * s + 0.5, float(id)), colour_mip).rgb;
	return alb * _texture_color_array[id].rgb;
}

// One tuft (false: none here). A function of its own, as start() may not
// return early.
bool place_tuft(uint index_in_cell, vec2 emitter, out mat4 xform, out vec4 colour, out vec4 custom) {
	// the tuft's lattice point: the emitter's (a whole number of spacings,
	// the script snaps it) plus its place in the cell
	ivec2 cell = ivec2(round(emitter / instance_spacing));
	int half_rows = int(instance_rows >> 1u);
	ivec2 lattice = cell + ivec2(int(index_in_cell % instance_rows), int(index_in_cell / instance_rows)) - ivec2(half_rows);
	vec4 r = random4(lattice);
	vec3 pos = vec3(float(lattice.x), 0.0, float(lattice.y)) * instance_spacing;
	pos.x += (r.x * 2.0 - 1.0) * random_spacing * instance_spacing * 0.5;
	pos.z += (r.z * 2.0 - 1.0) * random_spacing * instance_spacing * 0.5;
	vec2 local = pos.xz - terrain_origin.xz;

	float dist = length(camera_position.xz - pos.xz);
	if (dist > max_dist + 1.5 || dist < min_dist - 1.5) {
		return false;
	}

	// the ground under it: height, normal, control, bilinear
	vec2 index_id = floor(local * _vertex_density);
	vec2 weight = fract(local * _vertex_density);
	vec2 invert = 1.0 - weight;
	vec4 weights = vec4(invert.x * weight.y, weight.x * weight.y, weight.x * invert.y, invert.x * invert.y);
	const vec3 o = vec3(0.0, 1.0, 2.0);
	ivec3 index[4];
	index[0] = get_index_coord(index_id + o.xy);
	index[1] = get_index_coord(index_id + o.yy);
	index[2] = get_index_coord(index_id + o.yx);
	index[3] = get_index_coord(index_id + o.xx);
	if (index[0].z < 0 || index[1].z < 0 || index[2].z < 0 || index[3].z < 0) {
		return false;
	}
	vec4 c0 = control_at(index[0]);
	vec4 c1 = control_at(index[1]);
	vec4 c2 = control_at(index[2]);
	vec4 c3 = control_at(index[3]);
	float grass = dot(vec4(c0.x, c1.x, c2.x, c3.x), weights) * density_scale;
	float patch = textureLod(patch_noise, pos.xz * patch_scale, 0.0).r;
	float amount = grass * smoothstep(patch_low, patch_high, patch + patch_bias);
	float covered = textureLod(grass_mask, (pos.xz - mask_min) / mask_size, 0.0).r;
	amount *= 1.0 - smoothstep(0.15, 0.5, covered);
	if (r.y >= amount) {
		return false;
	}
	float h[8];
	h[0] = texelFetch(_height_maps, index[0], 0).r;
	h[1] = texelFetch(_height_maps, index[1], 0).r;
	h[2] = texelFetch(_height_maps, index[2], 0).r;
	h[3] = texelFetch(_height_maps, index[3], 0).r;
	h[4] = texelFetch(_height_maps, get_index_coord(index_id + o.yz), 0).r;
	h[5] = texelFetch(_height_maps, get_index_coord(index_id + o.zy), 0).r;
	h[6] = texelFetch(_height_maps, get_index_coord(index_id + o.zx), 0).r;
	h[7] = texelFetch(_height_maps, get_index_coord(index_id + o.xz), 0).r;
	vec3 n0 = vec3(h[0] - h[1], _vertex_spacing, h[0] - h[7]);
	vec3 n1 = vec3(h[1] - h[5], _vertex_spacing, h[1] - h[4]);
	vec3 n2 = vec3(h[2] - h[6], _vertex_spacing, h[2] - h[1]);
	vec3 n3 = vec3(h[3] - h[2], _vertex_spacing, h[3] - h[0]);
	vec3 normal = normalize(n0 * weights[0] + n1 * weights[1] + n2 * weights[2] + n3 * weights[3]);
	// slopes thin it out, dithered so there is no hard line
	if (r.w * 0.12 + slope_min - 0.06 > normal.y) {
		return false;
	}
	pos.y = dot(vec4(h[0], h[1], h[2], h[3]), weights) + terrain_origin.y;

	// the ground's colour at the texel that weighs most
	vec4 near = c0;
	float best = weights[0];
	if (weights[1] > best) { near = c1; best = weights[1]; }
	if (weights[2] > best) { near = c2; best = weights[2]; }
	if (weights[3] > best) { near = c3; }
	ivec3 near_index = get_index_coord(local * _vertex_density);
	vec3 ground = mix(texture_colour(int(near.y), local), texture_colour(int(near.z), local), near.w);
	ground *= texelFetch(_color_maps, near_index, 0).rgb * macro_tint;
	float dry = textureLod(patch_noise, pos.xz * dry_scale + vec2(0.37, 0.71), 0.0).r;

	// taller in the lush patches, shorter where the grass thins out
	float height = mix(height_min, height_max, r.z) * mix(0.75, 1.2, patch) * mix(0.6, 1.0, grass);
	float width = width_scale * mix(0.85, 1.15, r.x);
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), normal, 0.4));
	mat3 basis = rotation_matrix(up, r.x * TAU) * align_to_vector(up);
	xform = mat4(basis);
	xform[0] *= width;
	xform[1] *= height;
	xform[2] *= width;
	xform[3] = vec4(pos, 1.0);
	colour = vec4(ground, dry);
	custom = vec4(r.x, r.w, 0.0, height);
	return true;
}

void start() {
	mat4 xform;
	vec4 colour;
	vec4 custom;
	if (place_tuft(INDEX, EMISSION_TRANSFORM[3].xz, xform, colour, custom)) {
		TRANSFORM = xform;
		COLOR = colour;
		CUSTOM = custom;
		// the upright axis as placed, for process() to lean from
		USERDATA1 = vec4(xform[1].xyz, 1.0);
	} else {
		// none here: collapsed to a point far below (no area to draw)
		TRANSFORM = mat4(0.0);
		TRANSFORM[3] = vec4(0.0, -100000.0, 0.0, 1.0);
		COLOR = vec4(0.0);
		CUSTOM = vec4(0.0);
		USERDATA1 = vec4(0.0);
	}
}

void process() {
	if (USERDATA1.w > 0.0) {
		// the gusts: noise drifting over the field, sampled per tuft
		vec3 origin = TRANSFORM[3].xyz;
		vec2 uv = origin.xz * wind_scale + TIME * wind_speed * normalize(wind_direction);
		CUSTOM.b = textureLod(patch_noise, uv, 0.0).r * wind_strength;
		// bodies close by part it: the tuft leans away from them and down
		vec2 lean = vec2(0.0);
		for (int i = 0; i < 8; i++) {
			vec4 a = actors[i];
			if (a.w <= 0.0) {
				continue;
			}
			vec2 away = origin.xz - a.xz;
			float dist = length(away);
			float near = (1.0 - smoothstep(a.w * 0.35, a.w, dist)) * (1.0 - step(2.2, abs(origin.y - a.y)));
			if (near > 0.0) {
				lean += (dist > 0.001 ? away / dist : normalize(wind_direction)) * near;
			}
		}
		float amount = min(length(lean), 1.0);
		lean = amount > 0.0 ? normalize(lean) * amount * part : vec2(0.0);
		vec3 up = USERDATA1.xyz;
		float len = length(up);
		TRANSFORM[1].xyz = up + vec3(lean.x, -amount * 0.4, lean.y) * len;
	}
}
