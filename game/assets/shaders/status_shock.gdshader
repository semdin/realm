shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

// A stunned body (StatusFX overlay): the charge left in it. A crimson rim
// that crackles (its brightness jumping `strikes` times a second), a faint
// web of veins under it, and the whole body lighting up for a moment when it
// discharges (`burst`, tweened by StatusFX). The arcs crawling over the body
// are real lightning (ShockFX.crawl); this is only the glow they leave on
// it. Additive: light on the body, never a coat of paint.

uniform sampler2D noise : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec3 colour : source_color = vec3(1.0, 0.13, 0.09);
uniform vec3 hot : source_color = vec3(1.0, 0.9, 0.88);
uniform float strikes = 14.0;
uniform float grow = 0.008;
uniform float burst = 0.0;

varying vec3 v_body;

float field(vec3 p) {
	float a = texture(noise, p.xz * 0.9 + vec2(p.y * 0.37, p.y * 0.21)).r;
	float b = texture(noise, p.xy * 1.7 + vec2(0.31, 0.17) + p.z * 0.29).r;
	return a * 0.6 + b * 0.4;
}

float hash11(float x) {
	return fract(sin(x * 12.9898) * 43758.5453);
}

void vertex() {
	VERTEX += NORMAL * grow;
	v_body = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - NODE_POSITION_WORLD;
}

void fragment() {
	float strike = floor(TIME * strikes);
	vec3 jump = vec3(hash11(strike), hash11(strike + 3.1), hash11(strike + 7.7)) * 4.0;
	// a few long veins across the body, a finer web faint between them
	float n = field(v_body * 1.15 + jump);
	float fine_n = field(v_body * 2.6 + jump.zxy);
	float vein = 1.0 - smoothstep(0.0, 0.022, abs(n - 0.5));
	float fine = (1.0 - smoothstep(0.0, 0.018, abs(fine_n - 0.5))) * 0.3;
	float flicker = 0.55 + 0.45 * hash11(strike + 11.0);
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	// light on the body, not a coat of paint: the rim carries it, the veins
	// only show in a flicker, and a discharge lights the rim up
	float light = (vein * 0.08 + fine * 0.04) * flicker + rim * (0.16 + 0.16 * flicker) + burst * rim * 0.9;
	vec3 c = colour * light * 1.4 + hot * rim * burst * 0.35;
	ALBEDO = c;
	ALPHA = clamp(light, 0.0, 1.0);
}
