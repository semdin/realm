shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

// A cold light along a body's edges, laid over its own material (BossDress:
// the Morhal Well's Warden): brightest where the surface turns away from the
// eye, breathing slowly.

uniform vec4 tint : source_color = vec4(0.66, 0.84, 1.0, 1.0);
uniform float strength = 0.55;

void fragment() {
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	float breathe = 0.8 + 0.2 * sin(TIME * 1.3);
	ALBEDO = tint.rgb * rim * strength * breathe;
}
