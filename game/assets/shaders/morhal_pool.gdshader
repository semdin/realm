shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// The black pool at the bottom of the Morhal Well, the gate itself: a still
// mirror of dark water (a glossy surface the lights glint in, slow rings
// crossing it from the noise) and, far down in it, a pale light turning like
// mist round a drain, as if the water went on below the floor. Strongest at
// the middle, nothing at the rim. Mesh UVs: a disc (0.5, 0.5 the middle).

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 deep : source_color = vec4(0.55, 0.72, 1.0, 1.0);
uniform float depth_glow = 0.35;

void fragment() {
	vec2 p = UV - 0.5;
	float r = length(p) * 2.0;
	if (r > 1.0) {
		discard;
	}
	float a = atan(p.y, p.x);
	// slow rings over the surface
	vec2 q = p * 6.0;
	float n1 = texture(noise, q * 0.35 + vec2(TIME * 0.011, -TIME * 0.007)).r;
	float n2 = texture(noise, q * 0.6 - vec2(TIME * 0.009, TIME * 0.013)).r;
	vec2 slope = vec2(n1 - 0.5, n2 - 0.5) * 0.35;
	NORMAL_MAP = normalize(vec3(slope, 1.0)) * 0.5 + 0.5;
	// the light far down: mist turning round the middle
	float swirl = texture(noise, vec2(a / 6.2832 * 3.0 + TIME * 0.02 + r * 0.6, r * 0.8 - TIME * 0.03)).r;
	swirl *= texture(noise, vec2(a / 6.2832 * 5.0 - TIME * 0.015, r * 1.7 + TIME * 0.02)).r * 1.9;
	float centre = 1.0 - smoothstep(0.0, 0.95, r);
	ALBEDO = vec3(0.01, 0.012, 0.016);
	METALLIC = 0.7;
	ROUGHNESS = 0.04 + n1 * 0.05;
	SPECULAR = 0.9;
	EMISSION = deep.rgb * swirl * centre * centre * depth_glow;
}
