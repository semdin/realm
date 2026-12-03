shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, skip_vertex_transform, fog_disabled;

// Lightning (LightningBolts): every bolt one instance of a strip of segments
// (UV.x 0..1 along it, UV.y 0/1 across). The instance's transform carries the
// bolt: origin = where it starts, basis.x = the span to where it ends,
// basis.y / basis.z = the two directions it may wander, scaled by how far.
// Its path is worked out here from its strike's seed (INSTANCE_CUSTOM.x):
// three octaves of hashed offsets joined by straight lines - kinks at every
// scale, the shape of a discharge - pinned at its start (and its end unless
// it is a branch, which frays out to a free tip); a new seed is a new strike,
// so the CPU only changes a number per strike. The strip turns to face the
// eye round that path.
//
// Drawn as light: a white-hot filament a pixel or two wide at any range, a
// coloured glow round it and a faint wide haze, brightness wavering along it.
//   INSTANCE_CUSTOM: x strike seed, y glow half-width (m), z waver phase,
//                    w 1 for a branch (tapers and frays to its tip)
//   COLOR (the instance colour): rgb tint, a the strike's brightness

uniform vec3 hot : source_color = vec3(1.0, 0.96, 0.95);
uniform vec3 glow_colour : source_color = vec3(1.0, 0.14, 0.1);
uniform float core_px = 1.25;

varying vec2 v_uv;
varying vec4 v_col;
varying float v_waver;
varying float v_branch;

uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float h1(uint a, uint b) {
	return float(pcg(a ^ pcg(b))) / 4294967295.0;
}

// The offset (along the two wander directions, about -1..1) at t of a
// strike: three octaves of hashed points joined by straight lines.
vec2 path(float t, uint s) {
	vec2 o = vec2(0.0);
	float amp = 1.0;
	float n = 3.0;
	for (int k = 0; k < 3; k++) {
		float x = t * n;
		float i = floor(x);
		float f = x - i;
		uint ia = uint(i) * 3u + uint(k) * 1013u;
		vec2 a = vec2(h1(ia, s), h1(ia + 7919u, s)) * 2.0 - 1.0;
		vec2 b = vec2(h1(ia + 3u, s), h1(ia + 7922u, s)) * 2.0 - 1.0;
		o += mix(a, b, f) * amp;
		amp *= 0.42;
		n *= 3.0;
	}
	return o;
}

vec3 point_at(mat4 bolt, float t, uint s, float branch) {
	// pinned at its start; a main bolt at its end too, a branch frays free
	float pin = branch > 0.5 ? smoothstep(0.0, 0.25, t) : sin(3.14159265 * t);
	vec2 o = path(t, s) * pin;
	return (bolt * vec4(t, o.x, o.y, 1.0)).xyz;
}

void vertex() {
	float t = UV.x;
	uint s = uint(INSTANCE_CUSTOM.x);
	float branch = INSTANCE_CUSTOM.w;
	vec3 p = point_at(MODEL_MATRIX, t, s, branch);
	float dt = 1.0 / 48.0;
	vec3 q = t + dt <= 1.0 ? point_at(MODEL_MATRIX, t + dt, s, branch) : p;
	vec3 r = t + dt <= 1.0 ? p : point_at(MODEL_MATRIX, t - dt, s, branch);
	vec3 tangent = normalize(t + dt <= 1.0 ? q - p : p - r);
	vec3 eye = normalize(CAMERA_POSITION_WORLD - p);
	vec3 side = cross(tangent, eye);
	side = length(side) > 0.0001 ? normalize(side) : vec3(0.0, 1.0, 0.0);
	float width = INSTANCE_CUSTOM.y * mix(1.0, 1.0 - t * 0.8, branch);
	p += side * width * (UV.y - 0.5) * 2.0;
	VERTEX = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	v_uv = UV;
	v_col = COLOR;
	v_branch = branch;
	// brightness wavering along it, different every strike
	v_waver = 0.7 + 0.3 * sin(t * 37.0 + INSTANCE_CUSTOM.z + float(s % 97u));
}

void fragment() {
	float f = v_uv.y - 0.5;
	float px = abs(f) / max(fwidth(f), 0.00001);
	float core = exp(-pow(px / core_px, 2.0));
	float glow = exp(-f * f * 60.0);
	float haze = exp(-f * f * 9.0) * 0.28;
	// soft at its start, a branch fading to its tip
	float ends = smoothstep(0.0, 0.05, v_uv.x) * mix(1.0 - smoothstep(0.93, 1.0, v_uv.x), 1.0 - smoothstep(0.5, 1.0, v_uv.x), v_branch);
	float b = v_col.a * v_waver * ends;
	ALBEDO = hot * core * 2.4 + glow_colour * v_col.rgb * (glow * 1.7 + haze);
	ALPHA = clamp((core + glow * 0.85 + haze) * b, 0.0, 1.0);
}
