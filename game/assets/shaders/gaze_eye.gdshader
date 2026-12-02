shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;

// The Gaze's eye (the Morhal Well): a pale orb burning in its lantern, a
// milky white veined with cold, a ring of icy iris and a black slit of a
// pupil that looks the way the beam does (the lantern turns with it: the
// mesh's +z). `flare` widens the iris and brightens it when its light falls
// on someone.

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 white : source_color = vec4(0.5, 0.56, 0.64, 1.0);
uniform vec4 iris : source_color = vec4(0.36, 0.66, 0.95, 1.0);
uniform float flare = 0.0;

varying vec3 n_obj;

void vertex() {
	n_obj = NORMAL;
}

void fragment() {
	vec3 n = normalize(n_obj);
	float look = n.z;
	// the slit: narrow across, tall up and down
	float slit = smoothstep(0.12 + flare * 0.05, 0.05, abs(n.x) / max(look, 0.05)) * smoothstep(0.7, 0.85, look);
	float ring = smoothstep(0.6, 0.78, look) * (1.0 - smoothstep(0.9, 0.98, look) * 0.3);
	float veins = texture(noise, vec2(atan(n.y, n.x) * 0.8, look * 2.0 + TIME * 0.01)).g;
	vec3 c = white.rgb * (0.75 + veins * 0.35);
	c = mix(c, iris.rgb * (1.1 + flare * 1.0), ring);
	c = mix(c, vec3(0.01, 0.015, 0.03), slit);
	float pulse = 1.0 + 0.08 * sin(TIME * 2.2);
	ALBEDO = c * pulse * (0.95 + flare * 0.9);
}
