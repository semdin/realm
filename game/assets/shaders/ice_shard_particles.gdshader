shader_type particles;
// Ice shards thrown off a Frost Grip blast or a thawing body (FrostFX): each
// a small faceted crystal (the draw pass, ice_body.gdshader mode 1) thrown
// into a cone round `dir`, tumbling about an axis of its own, falling under
// gravity, skidding and bouncing on the floor under the burst, and breaking
// up at the end of its life (CUSTOM.y = life 0..1 reaches the draw shader as
// INSTANCE_CUSTOM.y). All on the GPU.
render_mode disable_velocity, disable_force;

uniform vec3 dir = vec3(0.0, 1.0, 0.0);
uniform float spread_deg = 70.0;
uniform float speed_min = 3.0;
uniform float speed_max = 9.0;
uniform float gravity = 16.0;
uniform float drag = 0.4;
uniform float floor_y = -100000.0;
uniform float bounce = 0.3;
uniform float friction = 0.6;
uniform float size_min = 0.05;
uniform float size_max = 0.16;
uniform float emit_radius = 0.3;
// flat: thrown out sideways along the ground from a ring this wide
uniform float ring = 0.0;
uniform float spin_max = 14.0;

uint step_rng(inout uint s) {
	s = s * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}

float rand(inout uint s) {
	return float(step_rng(s)) / 4294967295.0;
}

vec3 cone(vec3 axis, float spread, inout uint s) {
	float c = mix(cos(radians(spread)), 1.0, rand(s));
	float sn = sqrt(max(0.0, 1.0 - c * c));
	float phi = rand(s) * 6.2831853;
	vec3 a = normalize(axis);
	vec3 t = normalize(abs(a.y) < 0.99 ? cross(a, vec3(0.0, 1.0, 0.0)) : vec3(1.0, 0.0, 0.0));
	vec3 b = cross(a, t);
	return a * c + (t * cos(phi) + b * sin(phi)) * sn;
}

mat3 axis_angle(vec3 axis, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	float t = 1.0 - c;
	vec3 n = normalize(axis);
	return mat3(
		vec3(t * n.x * n.x + c, t * n.x * n.y + n.z * s, t * n.x * n.z - n.y * s),
		vec3(t * n.x * n.y - n.z * s, t * n.y * n.y + c, t * n.y * n.z + n.x * s),
		vec3(t * n.x * n.z + n.y * s, t * n.y * n.z - n.x * s, t * n.z * n.z + c));
}

void start() {
	uint s = NUMBER * 7919u + RANDOM_SEED * 104729u + 31u;
	step_rng(s);
	CUSTOM.x = rand(s);                                   // seed
	CUSTOM.y = 0.0;                                       // life
	CUSTOM.z = mix(size_min, size_max, pow(rand(s), 1.8)); // size
	CUSTOM.w = mix(0.6, 1.0, rand(s));                    // life share
	vec3 out_dir = cone(dir, spread_deg, s);
	vec3 off = cone(vec3(0.0, 1.0, 0.0), 180.0, s) * emit_radius * rand(s);
	if (ring > 0.0) {
		float a = rand(s) * 6.2831853;
		vec3 radial = vec3(cos(a), 0.0, sin(a));
		off = radial * ring * mix(0.3, 1.0, sqrt(rand(s))) + vec3(0.0, 0.1, 0.0);
		out_dir = normalize(radial * mix(0.4, 1.0, rand(s)) + vec3(0.0, mix(0.5, 1.3, rand(s)), 0.0));
	}
	VELOCITY = out_dir * mix(speed_min, speed_max, rand(s));
	TRANSFORM = mat4(1.0);
	TRANSFORM[3].xyz = EMISSION_TRANSFORM[3].xyz + off;
	COLOR = vec4(1.0);
	USERDATA1 = vec4(CUSTOM.x * 6.2831853, 0.0, 0.0, 0.0);
}

void process() {
	CUSTOM.y += DELTA / max(0.01, LIFETIME * CUSTOM.w);
	if (CUSTOM.y >= 1.0) {
		ACTIVE = false;
	}
	vec3 p = TRANSFORM[3].xyz;
	vec3 v = VELOCITY;
	v.y -= gravity * DELTA;
	v /= 1.0 + drag * DELTA;
	p += v * DELTA;
	float r = CUSTOM.z;
	bool resting = false;
	if (p.y < floor_y + r * 0.4) {
		p.y = floor_y + r * 0.4;
		if (v.y < 0.0) {
			v.y = -v.y * bounce;
			v.xz *= friction;
			if (v.y < 0.6) {
				v.y = 0.0;
				v.xz *= 0.7;
				resting = true;
			}
		}
	}
	VELOCITY = v;
	// tumbling, slowing as it skids to a stop
	float seed = CUSTOM.x;
	vec3 axis = normalize(vec3(sin(seed * 91.7), cos(seed * 37.3), sin(seed * 53.1 + 1.0)) + vec3(0.0, 0.001, 0.0));
	float spin = spin_max * (0.4 + 0.6 * fract(seed * 13.7)) * min(1.0, length(v) * 0.25 + (resting ? 0.0 : 0.3));
	USERDATA1.x += spin * DELTA;
	mat3 basis = axis_angle(axis, USERDATA1.x);
	// stretched a little so a shard reads as a sliver, not a ball
	TRANSFORM[0] = vec4(basis[0] * r * 0.75, 0.0);
	TRANSFORM[1] = vec4(basis[1] * r * 1.5, 0.0);
	TRANSFORM[2] = vec4(basis[2] * r * 0.75, 0.0);
	TRANSFORM[3] = vec4(p, 1.0);
}
