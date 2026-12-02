shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

// A grass tuft (maps/grounds/grounds_grass.gd builds the meshes: tapering
// blades, UV.y running 0 at the root to 1 at the tip; a wildflower's petals
// have UV.x >= 2). The particle (assets/shaders/grass_particles.gdshader)
// gives the ground's colour under it (COLOR.rgb), how dry the field is there
// (COLOR.a), two randoms (INSTANCE_CUSTOM.r, .g), the gust on it (.b) and its
// height (.a).
//
// Every frame, from the camera: the tuft shrinks into the ground toward the
// layer's reach (a little noise on the distance, so there is no ring) and
// widens and flattens toward the ground's own colour with distance, so thin
// far blades neither shimmer (there is no TAA) nor stand out where the grass
// ends. The wind is a slow wave rolling over the field plus the gusts, and
// the blades it bends catch a sheen (bodies walking through part it: the
// placing leans the tuft). Lighting: normals lean to the ground's, so the grass lights like the
// terrain it grows from; darker at the root (and its ambient occluded),
// light through the blades from behind. Opaque geometry, no alpha test.

uniform float reach = 20.0;
uniform float fade_start = 0.55;
uniform float fade_noise = 3.0;
// How much wider a tuft is at the reach than by the camera, and from where.
uniform float widen = 0.8;
uniform float widen_from = 4.0;
// How far toward the ground's own colour the blades go at the reach.
uniform float flatten = 0.65;
uniform float colour_gain = 1.26;
uniform float colour_saturation = 1.18;
uniform float root_shade = 0.64;
uniform vec3 tip_fresh = vec3(1.12, 1.18, 0.82);
uniform vec3 tip_dry = vec3(1.45, 1.22, 0.62);
uniform float dry_amount = 0.75;
uniform float translucency = 0.45;
uniform float normal_to_ground = 0.65;
uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float bend = 0.3;
uniform float sway = 0.06;
uniform float wave_length = 9.0;
uniform float wave_speed = 1.6;
uniform float wave_strength = 0.5;
uniform float sheen = 0.25;
// A wildflower layer: petals (UV.x >= 2) take a colour by the tuft's random.
uniform bool flowers = false;
uniform vec3 petal_a : source_color = vec3(0.86, 0.85, 0.79);
uniform vec3 petal_b : source_color = vec3(0.9, 0.74, 0.24);
uniform vec3 petal_c : source_color = vec3(0.64, 0.52, 0.82);
uniform vec3 petal_eye : source_color = vec3(0.86, 0.62, 0.14);

varying float v_t;
varying vec3 v_colour;
varying float v_far;
varying float v_bent;
varying float v_dry;
varying float v_petal;
varying vec3 v_petal_colour;
varying float v_petal_run;

void vertex() {
	float t = UV.y;
	v_t = t;
	v_petal = 0.0;
	v_petal_colour = vec3(0.0);
	v_petal_run = UV2.x;
	v_far = 0.0;
	v_bent = 0.0;
	v_dry = 0.0;
	v_colour = vec3(0.0);
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = length(CAMERA_POSITION_WORLD.xz - origin.xz);
	float fade = 1.0 - smoothstep(reach * fade_start, reach, d + (INSTANCE_CUSTOM.r - 0.5) * fade_noise);
	if (INSTANCE_CUSTOM.a <= 0.0 || fade <= 0.0) {
		// no tuft here (collapsed by the placing, or past the reach): skip
		VERTEX = (VIEW_MATRIX * vec4(origin, 1.0)).xyz;
	} else {
	v_far = smoothstep(reach * 0.25, reach, d);
	float wide = 1.0 + widen * smoothstep(widen_from, reach, d);
	vec3 local = VERTEX;
	local.y *= fade;
	local.xz *= wide;
	vec3 w = (MODEL_MATRIX * vec4(local, 1.0)).xyz;

	// the ground's colour, a touch brighter and greener for the blades
	vec3 g = COLOR.rgb;
	float luma = dot(g, vec3(0.2126, 0.7152, 0.0722));
	v_colour = max(mix(vec3(luma), g, colour_saturation), vec3(0.0)) * colour_gain * mix(0.9, 1.1, INSTANCE_CUSTOM.g);
	v_dry = smoothstep(0.42, 0.72, COLOR.a) * dry_amount;

	// wind: a wave rolling downwind over the field, plus the tuft's gust
	float height = INSTANCE_CUSTOM.a * fade;
	vec2 dir = normalize(wind_direction);
	float wave = sin(dot(origin.xz, dir) * (TAU / wave_length) - TIME * wave_speed) * 0.5 + 0.5;
	float push = INSTANCE_CUSTOM.b * 0.75 + wave * wave_strength;
	float swing = sin(TIME * (1.3 + INSTANCE_CUSTOM.r) + INSTANCE_CUSTOM.r * TAU) * sway;
	float lean = (push * bend + swing) * t * t * height;
	w.xz += dir * lean + vec2(-dir.y, dir.x) * swing * 0.5 * t * height;
	w.y -= lean * lean / max(height, 0.05) * 0.6;
	v_bent = clamp(push - 0.35, 0.0, 1.0);

	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;

	// lit like the ground it grows from
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	vec3 n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	n = normalize(mix(n, up, normal_to_ground));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	if (flowers && UV.x >= 2.0) {
		v_petal = 1.0;
		float pick = INSTANCE_CUSTOM.g;
		v_petal_colour = pick < 0.5 ? petal_a : (pick < 0.8 ? petal_b : petal_c);
	}
	}
}

void fragment() {
	// both faces light as the authored normal, not a flipped one
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	float t = v_t;
	vec3 base = v_colour;
	vec3 tip = base * mix(tip_fresh, tip_dry, v_dry);
	vec3 c = base * mix(root_shade, 1.0, smoothstep(0.0, 0.7, t));
	c = mix(c, tip, smoothstep(0.45, 1.0, t));
	c += tip * sheen * v_bent * t;
	// far blades go toward the ground's own colour
	c = mix(c, base / colour_gain, v_far * flatten);
	if (v_petal > 0.5) {
		// the eye at the heart, the petal paling out to its tip
		c = mix(petal_eye, v_petal_colour, smoothstep(0.12, 0.42, v_petal_run)) * mix(0.82, 1.0, v_petal_run);
	}
	ALBEDO = clamp(c, vec3(0.0), vec3(1.0));
	AO = mix(0.45, 1.0, smoothstep(0.0, 0.6, t));
	AO_LIGHT_AFFECT = 0.25;
	ROUGHNESS = mix(0.82, 0.55, v_bent * t);
	SPECULAR = 0.3;
	BACKLIGHT = ALBEDO * translucency;
}
