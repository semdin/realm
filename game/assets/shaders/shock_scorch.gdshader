shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

// The burn a Stun Bolt's discharge leaves on the ground (ShockFX): a
// Lichtenberg figure, the branching track a strike burns into what it runs
// over. Projected like the Frost Grip rime: a box round the hit, the burn
// landing on whatever ground shows through it.
//
// The figure is assets/vfx/tex/lichtenberg_512.png (made once offline: R the
// branch, G its glow, B how far along the branches from the strike each
// point is). The charge runs out along the branches in `spread` seconds; each
// point then cools from white-hot through the bolt's crimson to a dark char,
// the fine twigs first, and the char fades over `linger`.
// Instance uniforms: `age` (seconds), `reach` (metres), `seed` (its turn),
// `plane` (the ground's normal: it lies only near the ground's plane).

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D figure : repeat_disable, filter_linear_mipmap, hint_default_black;
uniform vec3 white_hot : source_color = vec3(1.0, 0.95, 0.92);
uniform vec3 ember : source_color = vec3(1.0, 0.16, 0.08);
uniform vec3 char : source_color = vec3(0.045, 0.03, 0.03);
uniform float spread = 0.12;
uniform float cool = 0.5;
uniform float linger = 2.2;
uniform float band = 1.2;
instance uniform float age = 0.0;
instance uniform float reach = 2.4;
instance uniform float seed = 0.0;
instance uniform vec3 plane = vec3(0.0, 1.0, 0.0);

void fragment() {
	float depth_raw = texture(depth_texture, SCREEN_UV).r;
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth_raw, 1.0);
	view_pos.xyz /= view_pos.w;
	vec3 world = (INV_VIEW_MATRIX * vec4(view_pos.xyz, 1.0)).xyz;
	vec3 local = world - MODEL_MATRIX[3].xyz;
	vec3 facing = normalize(cross(dFdx(world), dFdy(world)));
	float ground = smoothstep(0.4, 0.7, abs(facing.y))
		* (1.0 - smoothstep(band * 0.6, band, abs(dot(local, normalize(plane)))));
	if (ground < 0.001 || length(local.xz) > reach) {
		discard;
	}
	float a = seed * 6.2831853;
	vec2 turned = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * local.xz;
	vec2 uv = turned / (2.0 * reach) + 0.5;
	vec4 f = texture(figure, uv);
	float branch = f.r;
	float glow = f.g;
	// when the charge got here, and how long it has been burning since
	float reached = f.b * spread;
	float since = age - reached;
	if (since < 0.0 || (branch < 0.02 && glow < 0.02)) {
		discard;
	}
	// thin twigs cool first
	float heat = exp(-since / (cool * mix(0.4, 1.0, branch)));
	vec3 hot_colour = mix(ember, white_hot, smoothstep(0.55, 0.95, heat));
	vec3 colour = mix(char, hot_colour * (1.0 + heat), smoothstep(0.04, 0.35, heat));
	float fade = 1.0 - smoothstep(linger * 0.55, linger, age);
	float burn = branch * fade * 0.85;
	float halo = glow * heat * 0.55;
	ALBEDO = colour;
	ALPHA = clamp(max(burn, halo) * ground, 0.0, 0.95);
}
