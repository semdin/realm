shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

// The ground a Frost Grip blast freezes (FrostFX). Projected like the
// level-up's light and the boss warnings: the mesh is a box round the blast
// and the frost lands on whatever ground shows through it, lying over a
// slope, a kerb or a step instead of cutting into them.
//
// Nothing drawn: it is built from the erosion cloud and a cell pattern.
//   * the front runs out from the heart to the blast's exact radius in
//     `spread` seconds, ragged all round and white with cold as it goes;
//   * behind it the ground is sheeted in ice plates (cells, their seams a
//     fine bright crack, each plate its own shade of cold blue) under a
//     powder of rime that streaks out from the heart in feathers;
//   * frost glitters, a few specks at a time;
//   * just outside it the ground is darkened, wet, where the cold bit;
// It holds for `linger`, then melts from the rim inward and from its thin
// places first, the plates going last.
//
// Instance uniforms, so one material serves every blast: `age` (seconds),
// `reach` (metres), `seed`, `plane` (the ground's normal there: it lies only
// within `band` metres of the ground's plane, never up a wall or a body).

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_white;
// The ice plates (assets/vfx/tex/ice_cells_512.png, a tileable 12 x 12 cell
// pattern made once offline: R the distance to the nearest seam, G the cell's
// own random): read, not worked out per pixel.
uniform sampler2D cells_tex : repeat_enable, filter_linear_mipmap, hint_default_white;
uniform vec3 rime : source_color = vec3(0.8, 0.9, 0.97);
uniform vec3 plate : source_color = vec3(0.42, 0.66, 0.86);
uniform vec3 seam : source_color = vec3(0.96, 1.0, 1.0);
uniform vec3 wet : source_color = vec3(0.05, 0.08, 0.1);
uniform float spread = 0.3;
uniform float linger = 1.6;
uniform float melt = 1.0;
uniform float band = 1.6;
instance uniform float age = 0.0;
instance uniform float reach = 7.0;
instance uniform float seed = 0.0;
instance uniform vec3 plane = vec3(0.0, 1.0, 0.0);

float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	float depth_raw = texture(depth_texture, SCREEN_UV).r;
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_raw, 1.0);
	view_pos.xyz /= view_pos.w;
	vec3 world = (INV_VIEW_MATRIX * vec4(view_pos.xyz, 1.0)).xyz;
	vec3 local = world - MODEL_MATRIX[3].xyz;
	vec3 facing = normalize(cross(dFdx(world), dFdy(world)));
	float ground = smoothstep(0.4, 0.7, abs(facing.y))
		* (1.0 - smoothstep(band * 0.6, band, abs(dot(local, normalize(plane)))));

	float r = length(local.xz);
	// nothing to draw past the frost and its wet halo, or off the ground:
	// out before any of the work below (the box covers much of the screen)
	if (ground < 0.001 || r > reach * 1.12 + 1.4) {
		discard;
	}
	float around = atan(local.z, local.x) / 6.2831853;   // -0.5 .. 0.5
	vec2 s = vec2(seed * 0.37, seed * 0.61);

	// the front: out from the heart, fast then slowing, ragged all round
	// (angles sampled at a fixed detail level: a derivative across the seam
	// of the wrapped angle would draw a line)
	float k = clamp(age / spread, 0.0, 1.0);
	float rag = textureLod(noise, vec2(around * 6.0, 0.31) + s, 1.0).r;
	float rag2 = textureLod(noise, vec2(around * 17.0, 0.77) + s, 1.0).r;
	float edge_r = reach * (1.0 + (rag - 0.5) * 0.14 + (rag2 - 0.5) * 0.06);
	float front_r = edge_r * (1.0 - pow(1.0 - k, 3.0));
	float inside = 1.0 - smoothstep(front_r - 0.35 - reach * 0.04, front_r, r);
	if (r > max(front_r, edge_r + 1.3)) {
		discard;
	}

	// ice plates: cells with a fine crack along their seams
	vec4 c = texture(cells_tex, (local.xz * 1.05 + s * 9.0) / 12.0);
	float crack = 1.0 - smoothstep(0.0, 0.09, c.r);
	// rime: feathers streaking out from the heart over a broken veil
	float feather = textureLod(noise, vec2(around * 12.0, r * 0.38) + s, 0.6).r;
	float cloud = texture(noise, local.xz * 0.21 + s).r;
	float grit = texture(noise, local.xz * 2.3 + s * 1.7).r;
	float powder = smoothstep(0.42, 0.85, feather * 0.6 + cloud * 0.45 + (grit - 0.5) * 0.3);
	float body = mix(1.0, 0.6, smoothstep(0.0, reach, r));

	// melting: from the rim in, the thin places first, the plates last
	float m = clamp((age - spread - linger) / melt, 0.0, 1.0);
	float keep = cloud * 0.55 + (1.0 - r / max(reach, 0.01)) * 0.6;
	float powder_left = smoothstep(m * 1.25 - 0.05, m * 1.25 + 0.1, keep);
	float plates_left = smoothstep(m * 1.05 - 0.05, m * 1.05 + 0.12, keep + 0.12);

	vec3 plate_colour = plate * mix(0.78, 1.12, c.g) * mix(0.9, 1.05, grit);
	vec3 colour = mix(plate_colour, rime, powder * powder_left);
	colour = mix(colour, seam, crack * 0.85 * plates_left);
	float cover = (0.32 + crack * 0.38) * plates_left + powder * 0.55 * powder_left;
	cover *= body * inside;

	// the cold racing out on the front while it spreads
	float front = exp(-abs(r - front_r) / (0.22 + reach * 0.025)) * pow(1.0 - k, 0.6) * smoothstep(0.0, 0.02, age);

	// wet ground just outside the frost
	float halo = smoothstep(edge_r - 0.2, edge_r + 0.2, r) * (1.0 - smoothstep(edge_r + 0.3, edge_r + 1.2, r));
	float wet_a = halo * smoothstep(spread * 0.6, spread, age) * (1.0 - m) * 0.32;

	// frost glittering: a few cells of the ground catch the light in turn
	vec2 cell = floor(world.xz * 10.0);
	float h = hash(cell + seed);
	float glint = step(0.955, h) * pow(0.5 + 0.5 * sin(TIME * (2.5 + h * 4.0) + h * 40.0), 8.0) * (1.0 - m) * inside;

	colour += seam * (front * 0.9 + glint * 1.6);
	float alpha = clamp(cover * 0.8 + front * 0.55 + glint, 0.0, 0.95);
	// the wet halo darkens what lies under it
	colour = mix(wet, colour, alpha / max(alpha + wet_a, 0.0001));
	alpha = clamp(alpha + wet_a, 0.0, 0.95);
	ALBEDO = colour;
	ALPHA = alpha * ground * step(0.0, age);
}
