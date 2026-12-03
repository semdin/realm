shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

// The rime a Frost Grip blast leaves on the ground (FrostFX). Projected like
// the level-up's light and the boss warnings: the mesh is a box round the
// blast and the frost lands on whatever ground shows through it, so it lies
// over a slope, a kerb or a step instead of cutting into them.
//
// Nothing drawn: the frost is the spells' erosion cloud. It runs out from the
// heart to the blast's exact radius in `spread` seconds, its front ragged and
// bright with cold; inside, feathers of rime streak outward from the heart
// (the cloud stretched along the radius), crystalline veins run through it
// (one level of the cloud cut thin) and frost glitters here and there. It
// holds for `linger`, then melts from the rim inward and from its thin
// places first.
//
// Instance uniforms, so one material serves every blast: `age` (seconds),
// `reach` (metres), `seed`, `plane` (the ground's normal there: frost only
// lies within `band` metres of the ground's plane, never up a wall or on a
// body).

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_white;
uniform vec3 rime : source_color = vec3(0.74, 0.88, 0.97);
uniform vec3 vein : source_color = vec3(0.95, 0.99, 1.0);
uniform vec3 cold : source_color = vec3(0.3, 0.62, 0.9);
uniform float spread = 0.3;
uniform float linger = 1.5;
uniform float melt = 0.9;
uniform float band = 1.6;
instance uniform float age = 0.0;
instance uniform float reach = 7.0;
instance uniform float seed = 0.0;
instance uniform vec3 plane = vec3(0.0, 1.0, 0.0);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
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
	float around = atan(local.z, local.x) / 6.2831853;   // -0.5 .. 0.5
	vec2 s = vec2(seed * 0.37, seed * 0.61);

	// the front: out from the heart, fast then slowing, ragged all round
	float k = clamp(age / spread, 0.0, 1.0);
	float rag = textureLod(noise, vec2(around * 6.0, 0.31) + s, 1.0).r;
	float rag2 = textureLod(noise, vec2(around * 17.0, 0.77) + s, 1.0).r;
	float edge_r = reach * (1.0 + (rag - 0.5) * 0.16 + (rag2 - 0.5) * 0.07);
	float front_r = edge_r * (1.0 - pow(1.0 - k, 3.0));
	float inside = 1.0 - smoothstep(front_r - 0.5 - reach * 0.06, front_r, r);

	// the rime: feathers streaking out from the heart, veins, a thin veil
	// (angles sampled at a fixed detail level: a derivative across the seam
	// of the wrapped angle would draw a line)
	float feather = textureLod(noise, vec2(around * 12.0, r * 0.38) + s, 0.6).r;
	float cloud = texture(noise, local.xz * 0.21 + s).r;
	float fine = texture(noise, local.xz * 1.15 + s * 1.7).r;
	float veins = 1.0 - smoothstep(0.0, 0.045, abs(fine - 0.5));
	float plume = smoothstep(0.38, 0.85, feather * 0.65 + cloud * 0.5);
	// thicker toward the heart, thinning to the rim
	float body = mix(1.0, 0.55, smoothstep(0.0, reach, r));
	float cover = clamp(0.08 + plume * 0.62 + veins * 0.45 * cloud, 0.0, 1.0) * body;

	// melting: from the rim in and from the thin places first
	float m = clamp((age - spread - linger) / melt, 0.0, 1.0);
	float keep = cloud * 0.6 + (1.0 - r / max(reach, 0.01)) * 0.55;
	cover *= smoothstep(m * 1.15 - 0.05, m * 1.15 + 0.12, keep);

	// the cold racing out on the front while it spreads
	float front = exp(-abs(r - front_r) / (0.25 + reach * 0.03)) * pow(1.0 - k, 0.6) * smoothstep(0.0, 0.02, age);

	// frost glittering: a few cells of the ground catch the light in turn
	vec2 cell = floor(world.xz * 9.0);
	float h = hash(cell + seed);
	float glint = step(0.965, h) * pow(0.5 + 0.5 * sin(TIME * (3.0 + h * 5.0) + h * 40.0), 6.0) * (1.0 - m);

	vec3 colour = mix(cold, rime, smoothstep(0.1, 0.75, cover));
	colour = mix(colour, vein, veins * 0.6 * cover);
	colour += vein * (front * 0.9 + glint * 1.4);
	ALBEDO = colour;
	ALPHA = clamp(cover * 0.66 * inside + front * 0.55 + glint * inside, 0.0, 0.92) * ground * step(0.0, age);
}
