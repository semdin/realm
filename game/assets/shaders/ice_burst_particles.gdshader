shader_type particles;
// Bursts out of the crystal clusters of a Frost Grip blast (FrostFX), each at
// its cluster's own moment: snow powder and ice chips thrown up as a cluster
// erupts out of the ground, ice fragments flung out of it as it breaks.
// `spots` holds the clusters (xyz where, w the blast-time it goes off) and
// FrostFX sets `age` (seconds since the blast) every frame; a particle waits
// at its cluster, unseen, until its moment, is thrown out of a sphere of
// `spot_radius` round it into a cone round `dir`, tumbles under gravity and
// air drag, skids and bounces on the floor, and ends (CUSTOM.y its life 0..1,
// read by the draw shader: ice_body melts a fragment, frost_fog thins a
// puff). With `upright`, the particle keeps its scale and no spin (a puff).
render_mode disable_velocity, disable_force;

uniform vec4 spots[16];
uniform int spot_count = 1;
uniform float age = 0.0;
uniform float spot_radius = 0.35;
uniform float spot_height = 0.4;
uniform vec3 dir = vec3(0.0, 1.0, 0.0);
uniform float spread_deg = 60.0;
uniform float speed_min = 2.0;
uniform float speed_max = 6.0;
uniform float gravity = 14.0;
uniform float drag = 0.6;
uniform float floor_y = -100000.0;
uniform float bounce = 0.3;
uniform float friction = 0.55;
uniform float size_min = 0.06;
uniform float size_max = 0.18;
uniform float life_min = 0.6;
uniform float life_max = 1.2;
uniform float spin_max = 14.0;
uniform float grow = 1.0;
uniform bool upright = false;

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
	uint s = NUMBER * 7919u + RANDOM_SEED * 104729u + 977u;
	step_rng(s);
	int spot = int(NUMBER % uint(max(spot_count, 1)));
	CUSTOM.x = rand(s);                                     // seed
	CUSTOM.y = 0.0;                                         // life
	CUSTOM.z = mix(size_min, size_max, pow(rand(s), 1.6));  // size
	CUSTOM.w = mix(life_min, life_max, rand(s));            // seconds
	// x: spin so far, y: its cluster, z: 0 waiting / 1 thrown
	USERDATA1 = vec4(CUSTOM.x * 6.2831853, float(spot), 0.0, 0.0);
	vec3 off = cone(vec3(0.0, 1.0, 0.0), 180.0, s) * spot_radius * pow(rand(s), 0.5);
	off.y = abs(off.y) * spot_height / max(spot_radius, 0.001);
	USERDATA2 = vec4(off, 0.0);
	VELOCITY = cone(dir, spread_deg, s) * mix(speed_min, speed_max, rand(s));
	TRANSFORM = mat4(0.0);
	TRANSFORM[3] = vec4(spots[spot].xyz, 1.0);
	COLOR = vec4(1.0);
}

void process() {
	vec4 spot = spots[int(USERDATA1.y)];
	float since = age - spot.w;
	if (since < 0.0) {
		// not its moment yet: waiting, unseen, at its cluster
		TRANSFORM = mat4(0.0);
		TRANSFORM[3] = vec4(spot.xyz, 1.0);
		CUSTOM.y = 0.0;
	} else {
		vec3 p = TRANSFORM[3].xyz;
		vec3 v = VELOCITY;
		if (USERDATA1.z < 0.5) {
			USERDATA1.z = 1.0;
			p = spot.xyz + USERDATA2.xyz;
		}
		CUSTOM.y = clamp(since / CUSTOM.w, 0.0, 1.0);
		if (CUSTOM.y >= 1.0) {
			ACTIVE = false;
		}
		v.y -= gravity * DELTA;
		v /= 1.0 + drag * DELTA;
		p += v * DELTA;
		float r = CUSTOM.z;
		bool resting = false;
		if (p.y < floor_y + r * 0.35) {
			p.y = floor_y + r * 0.35;
			if (v.y < 0.0) {
				v.y = -v.y * bounce;
				v.xz *= friction;
				if (v.y < 0.6) {
					v.y = 0.0;
					v.xz *= 0.75;
					resting = true;
				}
			}
		}
		VELOCITY = v;
		float size = r * mix(1.0, grow, CUSTOM.y);
		if (upright) {
			TRANSFORM = mat4(vec4(size, 0.0, 0.0, 0.0), vec4(0.0, size, 0.0, 0.0), vec4(0.0, 0.0, size, 0.0), vec4(p, 1.0));
		} else {
			float seed = CUSTOM.x;
			vec3 axis = normalize(vec3(sin(seed * 91.7), cos(seed * 37.3), sin(seed * 53.1 + 1.0)) + vec3(0.0, 0.001, 0.0));
			float spin = spin_max * (0.4 + 0.6 * fract(seed * 13.7)) * min(1.0, length(v) * 0.25 + (resting ? 0.0 : 0.3));
			USERDATA1.x += spin * DELTA;
			mat3 basis = axis_angle(axis, USERDATA1.x);
			// a sliver: long along its own axis, thin across
			TRANSFORM[0] = vec4(basis[0] * size * 0.8, 0.0);
			TRANSFORM[1] = vec4(basis[1] * size * 1.5, 0.0);
			TRANSFORM[2] = vec4(basis[2] * size * 0.8, 0.0);
			TRANSFORM[3] = vec4(p, 1.0);
		}
	}
}
