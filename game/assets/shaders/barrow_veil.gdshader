shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// The way into the Morhal Well (the Warden's barrow, grounds_barrow.gd): the
// dark of the passage gone to a pale, slowly turning mist, as if the passage
// went down into cold water. Layers of cloud map turning against each other
// round a point low in the doorway (a drain), brightest there, a pale rim of
// light where the mist meets the stone, nothing at the edges. Mesh UVs: the
// doorway's quad (0, 0 its top left).

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 tint : source_color = vec4(0.6, 0.78, 1.0, 1.0);
uniform float strength = 0.9;
// the drain the mist turns round, in UV
uniform vec2 eye = vec2(0.5, 0.62);

void fragment() {
	vec2 p = UV - eye;
	p.x *= 0.85;
	float r = length(p);
	float a = atan(p.y, p.x) / 6.2832;
	float t = TIME;
	// two broad layers turning against each other, sinking toward the drain
	float l1 = texture(noise, vec2(a * 1.0 + t * 0.025 + r * 0.5, r * 0.8 + t * 0.05)).b;
	float l2 = texture(noise, vec2(a * 2.0 - t * 0.018 - r * 0.7, r * 1.2 + t * 0.07)).r;
	float l3 = texture(noise, UV * vec2(0.8, 1.0) + vec2(0.0, -t * 0.03)).b;
	float mist = smoothstep(0.25, 0.8, l1 * 0.6 + l2 * 0.4) * (0.6 + l3 * 0.6);
	float core = exp(-r * r * 7.0);
	// the doorway's edges fade to nothing; a pale seam just inside them
	float ex = min(UV.x, 1.0 - UV.x);
	float ey = min(UV.y, 1.0 - UV.y);
	float edge = smoothstep(0.0, 0.18, ex) * smoothstep(0.0, 0.14, ey);
	float breathe = 0.85 + 0.15 * sin(t * 0.9);
	vec3 c = tint.rgb * (mist * (0.18 + core * 0.7) + core * 0.22) * breathe;
	ALBEDO = c * edge * strength;
}
