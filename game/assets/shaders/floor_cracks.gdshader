shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

// Cold light through cracks opening in the Morhal Well's floor before it
// gives way (well_mirror.gd): the ridges of two noise fields (never ruled
// lines), opening outward from the pool as `progress` runs 0..1, brighter
// and quicker to pulse toward the end. Mesh UVs: a plane 2 x radius across,
// its middle at (0.5, 0.5).

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 tint : source_color = vec4(0.6, 0.82, 1.0, 1.0);
uniform float progress = 0.0;
uniform float radius = 21.0;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0 * radius;
	float r = length(p);
	if (r > radius) {
		discard;
	}
	float n1 = texture(noise, p * 0.045).r;
	float n2 = texture(noise, p * 0.11 + vec2(3.1, 1.7)).g;
	float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
	float ridge2 = 1.0 - abs(n2 * 2.0 - 1.0);
	float crack = smoothstep(0.93, 0.985, ridge) + smoothstep(0.95, 0.99, ridge2) * 0.6;
	float reach = progress * radius * 1.15;
	float open = smoothstep(reach, reach - 3.0, r);
	float pulse = 0.75 + 0.25 * sin(TIME * (6.0 + progress * 10.0) + r * 0.8);
	ALBEDO = tint.rgb * crack * open * (0.5 + progress * 1.3) * pulse;
}
