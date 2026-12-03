shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, specular_schlick_ggx;

// Ice as a solid (FrostFX, StatusFX): Frost Grip's crystal, the crystal
// clusters its blast throws up, the fragments they shatter into and the
// crystals a freeze grows. The meshes are faceted quartz-like crystals built
// by FrostFX: flat normals, every triangle carrying its barycentric corner in
// COLOR (an edge shared by two triangles of one flat face is lifted out of
// it), and for a cluster each crystal's foot, axis and length in CUSTOM0/1.
//
// Drawn in the transparent pass (after the opaque world is copied) so the
// world behind is seen THROUGH it, bent by the facets:
//   * the screen behind, offset along the facet's normal, absorbed toward a
//     deep navy where the ice is thick (facing the eye) and a pale cyan at
//     its thin, grazing edges;
//   * the facets' edges drawn as crisp lines of light (barycentric distance,
//     a pixel or two wide at any distance) - the read of cut crystal;
//   * cracks and clouding INSIDE (noise along the eye's ray, two depths),
//     light gathered in the heart;
//   * frost powder on the facets that face up, glittering;
//   * the sky and the sun on its glossy faces (lit specular; Fresnel), and
//     glints that flick on and off as the eye moves.
// It writes depth, so crystals of one cluster hide each other properly.
//
// `mode`: 0 a placed crystal (instance uniforms glow, cracks, gone);
//         1 a fragment drawn by particles (INSTANCE_CUSTOM.y its life 0..1:
//           it melts into frost at the end);
//         2 a cluster of a blast (instance uniform `age` = the blast's;
//           INSTANCE_CUSTOM: x its delay, y when it breaks, z a seed): each
//           crystal bursts up out of its foot overshooting, a beat after the
//           one before, stands, cracks with light and breaks (the fragments
//           are particles; the crystal is gone the frame it breaks).

uniform int mode = 0;
uniform sampler2D noise : hint_default_white, filter_linear_mipmap, repeat_enable;
// read without mipmaps: a mipmapped screen read rebuilds the whole chain every frame
uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform vec3 thin_tint : source_color = vec3(0.78, 0.95, 1.0);
uniform vec3 thick_tint : source_color = vec3(0.12, 0.38, 0.66);
uniform vec3 deep : source_color = vec3(0.02, 0.09, 0.2);
uniform vec3 pale : source_color = vec3(0.88, 0.97, 1.0);
uniform vec3 core : source_color = vec3(0.45, 0.85, 1.0);
uniform float refraction = 0.075;
uniform float edge_width = 1.1;
uniform float edge_light = 1.6;
uniform float noise_scale = 2.2;
uniform float rise_time = 0.16;
uniform float crack_lead = 0.25;
instance uniform float glow = 1.0;
instance uniform float cracks = 0.0;
instance uniform float gone = 0.0;
instance uniform float age = 0.0;

varying vec3 v_obj;
varying vec3 v_eye;
varying vec3 v_bary;
varying vec3 v_world_n;
varying float v_crack;
varying float v_melt;
varying float v_along;

float ease_out_back(float x) {
	float c1 = 2.2;
	float c3 = c1 + 1.0;
	return 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0);
}

float noise3(vec3 p) {
	float a = texture(noise, p.xy * noise_scale).r;
	float b = texture(noise, p.zy * noise_scale + vec2(0.37, 0.11)).r;
	float c = texture(noise, p.xz * noise_scale + vec2(0.71, 0.53)).r;
	return (a + b + c) * (1.0 / 3.0);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

void vertex() {
	v_crack = cracks;
	v_melt = 0.0;
	v_bary = COLOR.rgb;
	v_obj = VERTEX;
	// how far up its own crystal this point is (0 its foot, 1 its tip)
	v_along = clamp(dot(VERTEX - CUSTOM0.xyz, CUSTOM1.xyz) / max(CUSTOM1.w, 0.001), 0.0, 1.0);
	vec3 local = VERTEX;
	if (mode == 1) {
		v_melt = smoothstep(0.7, 1.0, INSTANCE_CUSTOM.y);
	} else if (mode == 2) {
		// this crystal: its foot, axis, length and its own delay in the cluster
		vec3 foot = CUSTOM0.xyz;
		vec3 axis = CUSTOM1.xyz;
		float t = age - INSTANCE_CUSTOM.x - CUSTOM0.w;
		float k = clamp(t / rise_time, 0.0, 1.0);
		float grow = t <= 0.0 ? 0.0 : ease_out_back(k);
		vec3 rel = VERTEX - foot;
		float along = dot(rel, axis);
		vec3 across = rel - axis * along;
		// a burst: thin and long first, filling out as it lands
		float girth = mix(0.25, 1.0, smoothstep(0.0, 1.0, k));
		local = foot + axis * along * grow + across * girth * min(grow, 1.0);
		float breaks = INSTANCE_CUSTOM.y + CUSTOM0.w * 0.6;
		v_crack = smoothstep(breaks - crack_lead, breaks, age);
		if (age >= breaks) {
			local = foot;
		}
	}
	VERTEX = local;
	v_eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	v_world_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = pow(1.0 - facing, 2.5);
	float tip = smoothstep(0.55, 1.0, v_along);
	float foot = 1.0 - smoothstep(0.0, 0.35, v_along);

	// the world behind, bent by the facet and absorbed by the ice: deep and
	// dark at the foot and where it is thick, clear through the middle, pale
	// and lit toward the point, where the light it gathers comes out
	float thick = mix(0.25, 1.0, pow(facing, 0.7));
	vec2 bend = NORMAL.xy * refraction * (0.6 + thick);
	vec3 behind = texture(screen_texture, SCREEN_UV - bend).rgb;
	vec3 absorb = mix(thin_tint, thick_tint, thick * mix(1.0, 0.45, tip));
	absorb = mix(absorb, thick_tint * 0.55, foot * 0.6);
	vec3 through = behind * absorb + deep * thick * 0.3 * (1.0 - tip);

	// inside: a few clean sheets of cracks a little way in
	vec3 ray = normalize(v_obj - v_eye);
	float inner_a = noise3(v_obj * 1.1 + ray * 0.06);
	float inner_cracks = 1.0 - smoothstep(0.0, 0.022, abs(inner_a - 0.5));
	float bubbles = smoothstep(0.78, 0.9, noise3(v_obj * 3.0 + ray * 0.15 + vec3(0.3)));
	through = mix(through, pale * 0.85, inner_cracks * 0.5 + bubbles * 0.25);

	// the cut edges: a crisp line of light with a soft glow inside it,
	// brightest toward the point
	float e = min(min(v_bary.x, v_bary.y), v_bary.z);
	float w = fwidth(e);
	float edge_core = 1.0 - smoothstep(0.0, w * edge_width, e);
	float edge_glow = 1.0 - smoothstep(0.0, w * edge_width * 5.0, e);
	float edge = edge_core + edge_glow * 0.3;

	// frost crusted on its foot, where the cold came up out of the ground
	float crust = foot * smoothstep(0.35, 0.7, noise3(v_obj * 5.0 + vec3(1.7)) + foot * 0.25);

	// glints: specks of the ice that flash as the eye moves over them
	vec3 cell = floor(v_obj * 34.0);
	float h = hash13(cell);
	float twinkle = pow(0.5 + 0.5 * sin(dot(VIEW, vec3(11.0, 17.0, 13.0)) * 6.0 + h * 50.0 + TIME * 1.5), 16.0);
	float glint = step(0.95, h) * twinkle * (0.5 + tip);

	// light gathered in the heart and at the point, building up in the last
	// moment before it breaks
	float heart = (pow(facing, 2.0) * 0.3 + tip * 0.55) * glow + v_crack * v_crack * 1.4;

	// cracking before it breaks: a few lines of light running up it from
	// its foot
	float vein = 1.0 - smoothstep(0.0, 0.02, abs(noise3(v_obj * 1.35 + vec3(2.3)) - 0.5));
	float climbed = 1.0 - smoothstep(v_crack * 1.3 - 0.15, v_crack * 1.3, v_along);
	float crack_light = vein * climbed * step(0.001, v_crack);

	// a broken piece is clouded white where it fractured
	if (mode == 1) {
		through = mix(through, pale * 0.9, 0.22 + rim * 0.3);
	}
	vec3 light = through;
	light += pale * edge * edge_light * (0.4 + rim * 0.6 + tip * 0.8);
	light += core * heart * 0.6;
	light += pale * glint * 3.0;
	light += pale * crack_light * 2.2;
	light = mix(light, pale * 0.88, crust * 0.75);

	// a fragment melting away at the end of its life
	if (v_melt > 0.0 && noise3(v_obj * 3.0) < v_melt * 1.1) {
		discard;
	}
	if (gone > 0.0 && noise3(v_obj * 2.0 + vec3(0.13)) < gone * 1.1) {
		discard;
	}

	ALBEDO = mix(vec3(0.02, 0.05, 0.08), vec3(0.85, 0.92, 0.98), crust * 0.8);
	ROUGHNESS = mix(0.03, 0.55, crust);
	SPECULAR = 0.75;
	METALLIC = 0.0;
	EMISSION = light;
	ALPHA = 1.0;
}
