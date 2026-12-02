shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// A layer of mist in the Morhal Well's void: a flat sheet whose cloud map
// turns slowly round the shaft (`turn` sets the way; layers turn against each
// other), thin and torn, fading out toward its rim and where it meets the
// stone (soft against the depth buffer), and fading as the eye comes close.
// Mesh UVs: a disc (0.5, 0.5 the middle), `size` metres across.

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform vec4 tint : source_color = vec4(0.62, 0.72, 0.86, 1.0);
uniform float strength = 0.35;
uniform float turn = 1.0;
uniform float size = 26.0;
uniform float rim = 0.92;

void fragment() {
	vec2 p = (UV - 0.5) * size;
	float r = length(p) / (size * 0.5);
	float a = atan(p.y, p.x) / 6.2832 + TIME * 0.006 * turn;
	// broad, soft clouds: two low-frequency reads, never a blotch
	// the cloud map's broad (b) and middle (r) octaves
	float n = texture(noise, vec2(a * 1.5, r * 0.55 - TIME * 0.01)).b;
	n = n * 0.6 + texture(noise, p * 0.03 + vec2(TIME * 0.003 * turn, -TIME * 0.002)).r * 0.4;
	n = smoothstep(0.3, 0.75, n);
	float edge = 1.0 - smoothstep(rim - 0.3, rim, r);
	// soft where it meets the stone
	float scene = texture(depth_tex, SCREEN_UV).r;
	vec4 world = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene, 1.0);
	float behind = -world.z / world.w;
	float soft = clamp((behind - (-VERTEX.z)) / 2.5, 0.0, 1.0);
	float near = smoothstep(2.0, 9.0, -VERTEX.z);
	// a sheet looked at face-on is thin air; edge-on it is a bank of mist
	float grazing = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))) * 0.8;
	ALBEDO = tint.rgb;
	ALPHA = clamp(n * edge * soft * near * grazing * strength, 0.0, 1.0);
}
