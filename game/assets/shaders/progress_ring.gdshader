shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// A ring laid on the floor that fills clockwise from twelve as something
// takes its time (the Morhal Well's cells opening): a faint full ring, the
// filled arc bright, a soft glow just inside it. Mesh UVs: a quad (0.5, 0.5
// its middle).

uniform vec4 tint : source_color = vec4(0.66, 0.84, 1.0, 1.0);
uniform float fill : hint_range(0.0, 1.0) = 0.0;
uniform float strength = 1.0;

void fragment() {
	vec2 p = UV - 0.5;
	float r = length(p) * 2.0;
	float band = smoothstep(0.78, 0.84, r) * (1.0 - smoothstep(0.92, 0.98, r));
	float glow = smoothstep(0.55, 0.84, r) * (1.0 - smoothstep(0.84, 0.9, r)) * 0.35;
	float a = fract(atan(p.x, -p.y) / 6.2831853 + 1.0);
	float done = step(a, fill);
	float lit = band * (0.18 + done * 0.95) + glow * done;
	ALBEDO = tint.rgb * lit * strength;
}
