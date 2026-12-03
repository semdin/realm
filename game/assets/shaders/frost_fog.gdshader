shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// Freezing fog and powder (FrostFX), drawn on particles instead of a smoke
// flipbook: a smoke sheet is one picture played on a card, pale smoke in the
// sun read as cotton balls. Each puff here is cloud: two levels of the
// erosion noise drifting past each other inside a soft, ragged outline,
// lit from above (pale where its top thins out, a cold blue-grey in its
// belly) and thinning wherever it meets the ground or a body (the depth
// behind it), so it hugs the ground with no hard line. The particle's colour
// alpha fades it (the process material's ramp); INSTANCE_CUSTOM.x (its
// spin) seeds it, .y (its life) drifts it.

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_white;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 lit : source_color = vec3(0.86, 0.93, 1.0);
uniform vec3 shade : source_color = vec3(0.38, 0.5, 0.63);
uniform float softness = 0.7;
uniform float density = 1.0;
// how ragged the outline is (0 a soft ball, 1 torn)
uniform float tear = 0.65;

varying float v_seed;
varying float v_life;

void vertex() {
	// face the camera, keeping the particle's size
	float size = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size,
		INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	v_seed = INSTANCE_CUSTOM.x;
	v_life = INSTANCE_CUSTOM.y;
}

void fragment() {
	vec2 uv = UV - 0.5;
	float a = v_seed * 6.2831853;
	uv = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * uv;
	float n1 = texture(noise, uv * 0.55 + vec2(v_seed * 0.37, v_life * 0.22)).r;
	float n2 = texture(noise, uv * 1.35 + vec2(-v_life * 0.35, v_seed * 0.53 + 0.4)).r;
	float cloud = n1 * 0.62 + n2 * 0.38;
	float r = length(UV - 0.5) * 2.0;
	float outline = 1.0 - smoothstep(0.3, 1.0, r + (cloud - 0.5) * tear);
	// in quickly, thinning away over the second half of its life
	float env = smoothstep(0.0, 0.12, v_life) * (1.0 - smoothstep(0.5, 1.0, v_life));
	float dens = smoothstep(0.28, 0.72, cloud) * outline * density * env;

	// lit from above: its top thin and bright, its belly a cold grey-blue
	float top = clamp(0.5 - (UV.y - 0.5) * 1.1 + (n2 - 0.5) * 0.6, 0.0, 1.0);
	vec3 colour = mix(shade, lit, top) * COLOR.rgb;

	// thinning where it meets what is behind it
	float raw = texture(depth_texture, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	float behind = -view.z / view.w;
	float soft = clamp((behind + VERTEX.z) / softness, 0.0, 1.0);
	// and close to the eye, so the camera never sits in a wall of it
	float near = smoothstep(0.4, 2.0, -VERTEX.z);

	ALBEDO = colour;
	ALPHA = clamp(dens * COLOR.a * soft * near, 0.0, 1.0);
}
