shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

// Ice as a solid (FrostFX, StatusFX): the Frost Grip crystal, the spikes its
// blast throws up, the shards it bursts into and the crystals a freeze grows.
// The meshes are faceted (flat normals, FrostFX builds them), drawn opaque so
// they sort and take light like solids. The look is in the shading:
//   * a dark teal body paling where frost clouds it, whitest at a spike's
//     foot where the cold rose from the ground;
//   * cracks and bubbles seen INSIDE the ice: the erosion noise sampled along
//     the eye's ray into the crystal at two depths, in the crystal's own
//     space, so they ride with it and shift with the view (parallax);
//   * light gathered in its heart (glow), strongest where the eye looks
//     straight through it, and light through it from behind (BACKLIGHT);
//   * a cold rim where the facets turn away, and glossy facets that throw
//     the sun back as glints.
// It breaks up through the same noise (dissolve), its edge burning pale.
//
// `mode`: 0 a placed crystal (instance uniforms glow, dissolve);
//         1 a shard drawn by particles (INSTANCE_CUSTOM.y = its life 0..1);
//         2 a spike of a blast (INSTANCE_CUSTOM: x its delay in seconds, y
//           its height in metres, z a seed; the instance uniform `age` is
//           the blast's): it bursts up out of the ground overshooting,
//           stands, then cracks away from `sink_from` on.

uniform int mode = 0;
uniform sampler2D noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 deep : source_color = vec3(0.03, 0.14, 0.24);
uniform vec3 body_colour : source_color = vec3(0.2, 0.55, 0.8);
uniform vec3 pale : source_color = vec3(0.85, 0.96, 1.0);
uniform vec3 core : source_color = vec3(0.5, 0.86, 1.0);
uniform float noise_scale = 2.4;
uniform float rise_time = 0.13;
uniform float sink_from = 1.3;
uniform float sink_time = 0.55;
instance uniform float glow = 1.0;
instance uniform float dissolve = 0.0;
instance uniform float age = 0.0;

varying vec3 v_obj;
varying vec3 v_eye;
varying float v_dissolve;
varying float v_foot;

float ease_out_back(float x) {
	float c1 = 1.9;
	float c3 = c1 + 1.0;
	return 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0);
}

float noise3(vec3 p) {
	float a = texture(noise, p.xy * noise_scale).r;
	float b = texture(noise, p.zy * noise_scale + vec2(0.37, 0.11)).r;
	float c = texture(noise, p.xz * noise_scale + vec2(0.71, 0.53)).r;
	return (a + b + c) * (1.0 / 3.0);
}

void vertex() {
	v_dissolve = dissolve;
	v_foot = 0.0;
	if (mode == 1) {
		v_dissolve = smoothstep(0.72, 1.0, INSTANCE_CUSTOM.y);
	} else if (mode == 2) {
		float t = age - INSTANCE_CUSTOM.x;
		float grow = t <= 0.0 ? 0.0 : ease_out_back(clamp(t / rise_time, 0.0, 1.0));
		float height = INSTANCE_CUSTOM.y;
		v_foot = 1.0 - smoothstep(0.0, 0.35, VERTEX.y);
		VERTEX.y *= grow * height;
		VERTEX.xz *= mix(0.35, 1.0, clamp(grow, 0.0, 1.0)) * mix(0.8, 1.15, INSTANCE_CUSTOM.z);
		// cracking away: it sinks a little as it breaks up
		float gone = smoothstep(sink_from, sink_from + sink_time, t);
		VERTEX.y -= gone * height * 0.18;
		v_dissolve = gone;
	}
	v_obj = VERTEX;
	v_eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

void fragment() {
	vec3 ray = normalize(v_obj - v_eye);
	float surface = noise3(v_obj * 1.3);
	// inside: a sheet of cracks a little way in, bubbles and clouding deeper
	float inner_a = noise3(v_obj + ray * 0.07);
	float inner_b = noise3(v_obj * 1.7 + ray * 0.18 + vec3(0.3));
	float cracks = 1.0 - smoothstep(0.0, 0.035, abs(inner_a - 0.5));
	float cloud = smoothstep(0.45, 0.8, inner_b);
	float frost = smoothstep(0.55, 0.85, surface) * 0.7 + v_foot * 0.6;

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - facing, 3.0);

	vec3 colour = mix(deep, body_colour, 0.35 + 0.45 * facing + cloud * 0.2);
	colour = mix(colour, pale, clamp(frost + cracks * 0.55, 0.0, 1.0));

	// light gathered in the heart, through the cracks and the clouding
	float heart = pow(facing, 1.6) * (0.25 + cloud * 0.35 + cracks * 0.9);
	vec3 light = core * heart * glow + pale * rim * 0.55;

	// breaking up: holes eaten out of it by the noise, their edges burning
	float cut = noise3(v_obj * 2.1 + vec3(0.13));
	if (v_dissolve > 0.0) {
		if (cut < v_dissolve * 1.08) {
			discard;
		}
		light += pale * (1.0 - smoothstep(0.0, 0.07, cut - v_dissolve * 1.08)) * 1.6;
	}

	ALBEDO = colour;
	ROUGHNESS = mix(0.06, 0.42, frost);
	SPECULAR = 0.85;
	METALLIC = 0.0;
	EMISSION = light;
	BACKLIGHT = body_colour * 0.55;
	RIM = 0.25;
	RIM_TINT = 0.6;
}
