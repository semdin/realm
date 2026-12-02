shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

// A grass tuft (maps/grounds/grounds_grass.gd builds the mesh: a few curved,
// tapering blades, UV.y running 0 at the root to 1 at the tip; its normals
// lean up, so a tuft lights like the ground it grows from). The particle
// (assets/shaders/grass_particles.gdshader) gives its colour, the ground's
// own (COLOR), its height (INSTANCE_CUSTOM.a), two randoms (.rg) and the
// gust on it (.b). Darker at the root, a lighter, warmer tip, light through
// the blades from behind; the gust bends the upper blade downwind with a
// slow sway of its own. Opaque geometry: no alpha test, so the depth
// prepass keeps the shading to one pass on the Intel iGPU.

uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float bend = 0.32;
uniform float sway = 0.07;
uniform float root_shade = 0.62;
uniform vec3 tip_tint = vec3(1.14, 1.1, 0.82);
uniform float translucency = 0.4;
uniform float roughness = 0.82;

varying float v_t;
varying vec3 v_colour;

void vertex() {
	float t = UV.y;
	v_t = t;
	v_colour = COLOR.rgb * mix(0.92, 1.08, INSTANCE_CUSTOM.g);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float height = INSTANCE_CUSTOM.a;
	vec2 dir = normalize(wind_direction);
	float gust = INSTANCE_CUSTOM.b;
	float swing = sin(TIME * (1.4 + INSTANCE_CUSTOM.r) + INSTANCE_CUSTOM.r * TAU) * sway;
	// the blade bends from the root, most at the tip, and drops as it bends
	float lean = (gust * bend + swing) * t * t * height;
	w.xz += dir * lean + vec2(-dir.y, dir.x) * swing * 0.5 * t * height;
	w.y -= lean * lean / max(height, 0.05) * 0.6;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	// both faces light as the authored (up-leaning) normal, not a flipped one
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 c = v_colour * mix(root_shade, 1.0, smoothstep(0.0, 0.75, v_t));
	c = mix(c, v_colour * tip_tint, smoothstep(0.55, 1.0, v_t));
	ALBEDO = clamp(c, vec3(0.0), vec3(1.0));
	ROUGHNESS = roughness;
	SPECULAR = 0.25;
	BACKLIGHT = ALBEDO * translucency;
}
