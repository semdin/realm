shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

// The still black water under the Morhal Well's floor (well_mirror.gd): a
// dark glass the well's reflection shows through, the more steeply it is
// looked into the more; slow swells catch the torches and rings spread where
// something broke its surface (up to eight at once). Mesh UVs: a plane
// 2 x radius across, its middle at (0.5, 0.5).

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 tint : source_color = vec4(0.008, 0.013, 0.022, 1.0);
uniform vec4 sheen : source_color = vec4(0.5, 0.68, 0.9, 1.0);
uniform float radius = 21.0;
// x, z (metres from the middle), the clock when it began, its strength
uniform vec4 ripples[8];
uniform float clock = 0.0;

void fragment() {
	vec2 p = (UV - 0.5) * 2.0 * radius;
	if (length(p) > radius) {
		discard;
	}
	float t = clock;
	vec2 g1 = texture(noise, p * 0.035 + vec2(t * 0.006, t * 0.004)).rg;
	vec2 g2 = texture(noise, p * 0.08 - vec2(t * 0.01, -t * 0.007)).gb;
	vec2 slope = (g1 - 0.5) * 0.1 + (g2 - 0.5) * 0.05;
	float ring = 0.0;
	for (int i = 0; i < 8; i++) {
		vec4 r = ripples[i];
		float age = t - r.z;
		if (r.w <= 0.0 || age < 0.0 || age > 3.0) {
			continue;
		}
		vec2 d = p - r.xy;
		float dist = length(d);
		float w = exp(-pow((dist - age * 4.0) * 1.6, 2.0)) * (1.0 - age / 3.0) * r.w;
		slope += d / (dist + 0.001) * w * 0.35 * sin(dist * 6.0 - age * 10.0);
		ring += w;
	}
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - facing, 4.0);
	ALBEDO = tint.rgb;
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.9;
	EMISSION = sheen.rgb * (fres * 0.12 + ring * 0.03);
	ALPHA = clamp(0.3 + fres * 0.6 + ring * 0.05, 0.0, 0.95);
}
