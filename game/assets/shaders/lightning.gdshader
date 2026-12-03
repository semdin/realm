shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;

// Lightning (LightningBolts): every bolt one instance of a strip of segments
// (UV.x 0..1 along it, UV.y 0/1 across) turned to face the eye. The
// instance's transform carries the bolt: origin = where it starts, basis.x =
// the span to where it ends, basis.y / basis.z = the two ways it may bend,
// scaled by how far. The bend is a gentle one worked out here from the
// strike's seed; the strike itself - its kinks, its branches and twigs, its
// glow - is one of the eight bolts baked into lightning_atlas.png
// (tools/art/vfx/lightning_atlas.py), picked (and maybe mirrored) by the
// seed, so a new strike is a new number and nothing is rebuilt on the CPU.
//
// Drawn as light that also covers what is behind it (premultiplied): the
// white-hot core hides the ground and its crimson glow mostly does, so the
// bolt stays red over bright grass and sky (additive alone turned it pale
// pink there); a wide soft halo in the bolt's colour round all of it, in
// metres, so it carries at any size. Each strike draws itself across from
// its start in a blink (the leader, its tip brighter), and as the bolt dies
// its core thins and cools from white to crimson.
//   INSTANCE_CUSTOM: x strike seed, y core half-width in units of the baked
//                    channel's own, z halo half-width (m),
//                    w leader progress (0..1) + 2 for a branch (frays to its tip)
//   COLOR (the instance colour): r heat (1 white-hot core, 0 crimson),
//                                a the strike's brightness

uniform sampler2D atlas : filter_linear_mipmap, repeat_disable;
uniform vec3 hot : source_color = vec3(1.0, 0.97, 0.96);
uniform vec3 glow_colour : source_color = vec3(1.0, 0.13, 0.09);
// the dark the halo leaves round the bolt (how much of the ground it covers)
uniform float halo_cover = 0.14;

const float ROWS = 8.0;
const float ROW_TEXELS = 128.0;
// the bolt's baked band is a quarter of its length across
const float BAND = 0.25;

varying vec2 v_uv;
varying float v_across;
varying flat float v_len;
varying flat float v_core;
varying flat float v_halo;
varying flat float v_lead;
varying flat float v_branch;
varying flat float v_row;
varying flat float v_mirror;
varying flat float v_seed;
varying flat vec4 v_col;

uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float h1(uint a, uint b) {
	return float(pcg(a ^ pcg(b))) / 4294967295.0;
}

// The gentle bend (along the two bend directions, about -1..1) at t: two
// octaves of smooth hashed points, pinned at both ends (a branch only at
// its start).
vec2 bend(float t, uint s, float branch) {
	vec2 o = vec2(0.0);
	float amp = 1.0;
	float n = 2.0;
	for (int k = 0; k < 2; k++) {
		float x = t * n;
		float i = floor(x);
		float f = x - i;
		f = f * f * (3.0 - 2.0 * f);
		uint ia = uint(i) * 3u + uint(k) * 1013u;
		vec2 a = vec2(h1(ia, s), h1(ia + 7919u, s)) * 2.0 - 1.0;
		vec2 b = vec2(h1(ia + 3u, s), h1(ia + 7922u, s)) * 2.0 - 1.0;
		o += mix(a, b, f) * amp;
		amp *= 0.45;
		n *= 2.0;
	}
	float pin = branch > 0.5 ? smoothstep(0.0, 0.3, t) : sin(3.14159265 * t);
	return o * pin;
}

vec3 point_at(mat4 bolt, float t, uint s, float branch) {
	vec2 o = bend(t, s, branch);
	return (bolt * vec4(t, o.x, o.y, 1.0)).xyz;
}

void vertex() {
	float t = UV.x;
	uint s = uint(INSTANCE_CUSTOM.x);
	float branch = INSTANCE_CUSTOM.w >= 1.5 ? 1.0 : 0.0;
	vec3 p = point_at(MODEL_MATRIX, t, s, branch);
	float dt = 1.0 / 32.0;
	vec3 q = t + dt <= 1.0 ? point_at(MODEL_MATRIX, t + dt, s, branch) : p;
	vec3 r = t + dt <= 1.0 ? p : point_at(MODEL_MATRIX, t - dt, s, branch);
	vec3 tangent = normalize(t + dt <= 1.0 ? q - p : p - r);
	vec3 eye = normalize(CAMERA_POSITION_WORLD - p);
	vec3 side = cross(tangent, eye);
	side = length(side) > 0.0001 ? normalize(side) : vec3(0.0, 1.0, 0.0);
	float len = length(MODEL_MATRIX[0].xyz);
	// wide enough for the baked band and for the halo round it
	float half_width = max(len * BAND * 0.5, INSTANCE_CUSTOM.z * 2.6);
	float across = (UV.y - 0.5) * 2.0 * half_width;
	p += side * across;
	VERTEX = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	v_uv = UV;
	v_across = across;
	v_len = len;
	v_core = INSTANCE_CUSTOM.y;
	v_halo = INSTANCE_CUSTOM.z;
	v_lead = INSTANCE_CUSTOM.w - branch * 2.0;
	v_branch = branch;
	v_row = float(s % 8u);
	v_mirror = float((s / 8u) % 2u);
	v_seed = float(s % 1009u);
	v_col = COLOR;
}

void fragment() {
	float u = v_uv.x;
	// where in the baked band this is (0..1 across it), with a faint crawl
	// of the channel between strikes
	float crawl = sin(u * 91.0 + TIME * 73.0 + v_seed) * sin(u * 37.0 - TIME * 41.0 + v_seed * 0.3);
	float tv = v_across / (v_len * BAND) + 0.5 + crawl * 0.01;
	float inside = step(0.0, tv) * step(tv, 1.0);
	float vv = mix(tv, 1.0 - tv, v_mirror);
	vv = clamp(vv, 0.5 / ROW_TEXELS, 1.0 - 0.5 / ROW_TEXELS);
	vec4 baked = texture(atlas, vec2(u, (v_row + vv) / ROWS));
	baked = mix(vec4(1.0, 0.0, 1.0, 0.0), baked, inside);

	// the leader: a point lights once the strike has reached it
	float lead = v_lead;
	float reached = lead >= 1.0 ? 1.0 : 1.0 - smoothstep(lead - 0.015, lead + 0.015, baked.b);
	float tip = lead < 1.0 ? exp(-abs(baked.b - lead) * 45.0) : 0.0;

	// the core, cut out of the distance field at its width, never thinner
	// than about a pixel (wider then and dimmer to match)
	float dn = baked.r * 8.0;
	float aa = max(fwidth(dn), 0.0001);
	float k = max(v_core, aa * 0.85);
	float core = (1.0 - smoothstep(k - aa * 0.5, k + aa * 0.5, dn)) * min(1.0, v_core / k) * baked.a;
	float glow = baked.g * baked.g;
	// soft where it starts and ends; a branch frays out towards its tip
	float ends = smoothstep(0.0, 0.03, u) * mix(1.0 - smoothstep(0.96, 1.0, u), 1.0 - smoothstep(0.35, 1.0, u), v_branch);
	// the halo hugs the bolt and falls off fast, a breath of light round it
	float halo = v_halo > 0.0 ? exp(-pow(abs(v_across) / v_halo, 1.4) * 1.6) : 0.0;
	halo *= smoothstep(0.0, 0.12, u) * (1.0 - smoothstep(0.85, 1.0, u)) * smoothstep(u - 0.08, u, lead);

	float b = v_col.a * ends;
	float heat = v_col.r;
	vec3 core_colour = mix(glow_colour * 1.7 + vec3(0.25, 0.05, 0.04), hot * 2.6, heat);
	vec3 inner = mix(glow_colour, vec3(1.0), 0.42);
	vec3 glow_colour_here = mix(glow_colour, inner, smoothstep(0.55, 1.0, glow) * heat);
	float lit_core = core * reached * (1.0 + tip * 1.5);
	float lit_glow = glow * reached;
	ALBEDO = (core_colour * lit_core + glow_colour_here * lit_glow * 1.5 + glow_colour * halo * 0.42) * b;
	ALPHA = clamp((lit_core * 0.95 + lit_glow * 0.8 + halo * halo_cover) * b, 0.0, 1.0);
}
