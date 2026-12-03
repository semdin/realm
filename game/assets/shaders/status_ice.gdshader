shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, shadows_disabled, specular_schlick_ggx;

// A frozen body (StatusFX overlay): the body encased in ice. The overlay
// shell stands off the skin, thicker toward the feet and lumpy (the cloud
// pushing it out in clumps), and through it the body is seen bent and
// blurred (the screen behind, offset by the shell's normal) and tinted the
// deep blue of thick ice; frost streaks and cracks run through it, its rim
// is bright, specks glitter. It climbs from the feet to `ice_cover` metres as
// it forms, a band of light (`ice_sweep`, metres up) runs up it once formed,
// and before it thaws veins of light open in it (`thaw` 0..1). Patterns live
// in the body's own space, so they ride with it.

uniform sampler2D noise : filter_linear_mipmap, repeat_enable, hint_default_white;
// read without mipmaps: a mipmapped screen read rebuilds the whole chain every frame
uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform float grow = 0.03;
uniform float lumps = 0.06;
uniform float ice_cover = 100.0;
uniform float ice_sweep = -10.0;
uniform float thaw = 0.0;
uniform vec3 thick_tint : source_color = vec3(0.3, 0.6, 0.9);
uniform vec3 thin_tint : source_color = vec3(0.8, 0.95, 1.0);
uniform vec3 pale : source_color = vec3(0.9, 0.97, 1.0);

varying vec3 v_body;

float field(vec3 p) {
	float a = texture(noise, p.xz * 0.9 + vec2(p.y * 0.37, p.y * 0.21)).r;
	float b = texture(noise, p.xy * 1.7 + vec2(0.31, 0.17) + p.z * 0.29).r;
	return a * 0.6 + b * 0.4;
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void vertex() {
	vec3 b = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - NODE_POSITION_WORLD;
	float clump = smoothstep(0.45, 0.8, field(b * 2.2));
	float feet = 1.0 - smoothstep(0.0, 0.7, b.y);
	VERTEX += NORMAL * (grow + lumps * clump + feet * 0.035);
	v_body = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - NODE_POSITION_WORLD;
}

void fragment() {
	float n = field(v_body * 1.4);
	float edge = ice_cover + (n - 0.5) * 0.3;
	float formed = 1.0 - smoothstep(edge - 0.12, edge, v_body.y);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - facing, 2.2);

	// the body seen through the ice: bent, blurred, tinted deep
	vec2 bend = NORMAL.xy * 0.045;
	vec3 behind = texture(screen_texture, SCREEN_UV - bend).rgb;
	vec3 tint = mix(thin_tint, thick_tint, pow(facing, 0.8));
	vec3 colour = behind * tint * 1.08;

	// frost streaks, cracks, a bright rim, glitter
	float streak = smoothstep(0.55, 0.82, field(v_body * vec3(3.0, 0.8, 3.0)));
	float crack = 1.0 - smoothstep(0.0, 0.028, abs(n - 0.5));
	colour = mix(colour, pale, streak * 0.45 + crack * 0.55);
	colour += pale * rim * 0.6;
	float h = hash13(floor(v_body * 45.0));
	float glint = step(0.94, h) * pow(0.5 + 0.5 * sin(dot(VIEW, vec3(11.0, 17.0, 13.0)) * 6.0 + h * 50.0), 14.0);
	colour += pale * glint * 2.2;
	// the shine running up it once formed
	colour += pale * exp(-abs(v_body.y - ice_sweep) / 0.09) * 0.9;
	// veins of light opening before it breaks
	float vein = 1.0 - smoothstep(0.0, 0.04 + thaw * 0.05, abs(field(v_body * 2.6 + vec3(1.3)) - 0.5));
	colour += pale * vein * thaw * 2.0;

	ALBEDO = vec3(0.03, 0.06, 0.09);
	ROUGHNESS = 0.06 + streak * 0.35;
	SPECULAR = 0.8;
	EMISSION = colour;
	ALPHA = formed * clamp(0.82 + rim * 0.18, 0.0, 1.0);
}
