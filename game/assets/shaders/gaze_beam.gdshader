shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// The Gaze's beam (the Morhal Well): an open cone from the lantern down to
// where its light falls, drawn as light in a damp, dusty air. Brightest at
// the lantern and thinning along its reach, soft at its sides (it is
// brightest where the eye looks across its middle), with slow haze from the
// cloud map drifting down it and a finer dust glinting through it. The cone's
// mesh runs along -Y from its apex: UV.y 0 at the lantern, 1 at its reach.

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform vec4 tint : source_color = vec4(0.72, 0.86, 1.0, 1.0);
uniform float strength = 0.09;
// 0 at rest .. 1 when it has someone in its light (a flare)
uniform float flare = 0.0;

varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	float v = UV.y;
	// out of the lantern's glass, then thinning with distance
	float along = smoothstep(0.0, 0.06, v) * mix(1.0, 0.18, pow(v, 0.8));
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	// soft at its sides, and thin where the eye looks down its length
	float soft = pow(facing, 2.6) * (1.0 - pow(facing, 12.0) * 0.6);
	float a = atan(local.z, local.x) / 6.2831853;
	float haze = texture(noise, vec2(a * 2.0, v * 1.3 - TIME * 0.05)).r;
	haze *= texture(noise, vec2(a * 5.0 + 0.37, v * 2.6 - TIME * 0.09)).r * 1.8;
	float dust = texture(noise, vec2(a * 23.0, v * 17.0 - TIME * 0.21)).r;
	dust = smoothstep(0.72, 0.95, dust) * 1.6;
	float lit = along * soft * (0.35 + haze * 0.8 + dust * 0.45);
	ALBEDO = tint.rgb * lit * strength * (1.0 + flare * 1.6);
}
