shader_type canvas_item;
// The minimap's frame (scripts/ui/hud_minimap.gd), "Lacivert Celik": a dark
// steel ring lit from the top left, a fine gold line inside it with a notch
// every 15 degrees (longer at the four quarters), a pale rim and a soft
// shadow outside, and the north plate on top. Drawn in the approved
// prototype's own 236-unit box (plans/ui/minimap.html, centre 118, the map
// disc r 90), so the numbers below are the prototype's; the quad is the
// whole frame and every edge is antialiased from the pixel's footprint.

const float C = 118.0;

uniform vec4 steel_a : source_color = vec4(0.290, 0.337, 0.424, 1.0);
uniform vec4 steel_b : source_color = vec4(0.102, 0.133, 0.196, 1.0);
uniform vec4 steel_c : source_color = vec4(0.173, 0.216, 0.298, 1.0);
uniform vec4 steel_d : source_color = vec4(0.047, 0.067, 0.106, 1.0);
uniform vec4 gold : source_color = vec4(0.788, 0.639, 0.353, 1.0);
uniform vec4 rim : source_color = vec4(0.545, 0.592, 0.678, 0.7);
uniform vec4 plate_fill : source_color = vec4(0.059, 0.090, 0.149, 1.0);

// Coverage of a line of width `w` centred on `at`, `d` from it.
float line(float d, float w, float aa) {
	return 1.0 - smoothstep(w * 0.5 - aa, w * 0.5 + aa, abs(d));
}

vec4 over(vec4 under, vec3 colour, float alpha) {
	float a = alpha + under.a * (1.0 - alpha);
	vec3 c = (colour * alpha + under.rgb * under.a * (1.0 - alpha)) / max(a, 1e-4);
	return vec4(c, a);
}

vec3 steel(vec2 p) {
	// the prototype's diagonal gradient over the ring's box (22..214)
	float t = clamp(((p.x - 22.0) + (p.y - 22.0)) / 384.0, 0.0, 1.0);
	vec3 c = mix(steel_a.rgb, steel_b.rgb, smoothstep(0.0, 0.35, t));
	c = mix(c, steel_c.rgb, smoothstep(0.35, 0.6, t));
	c = mix(c, steel_d.rgb, smoothstep(0.6, 1.0, t));
	return c;
}

void fragment() {
	vec2 p = UV * 236.0;
	float aa = max(fwidth(p.x), 0.35) * 0.75;
	vec2 q = p - vec2(C);
	float r = length(q);
	vec4 o = vec4(0.0);

	// the shadow the ring throws, a little down
	float rs = length(q - vec2(0.0, 1.2));
	o = over(o, vec3(0.02, 0.027, 0.043), 0.8 * (1.0 - smoothstep(100.0, 105.0, rs)) * step(88.0, rs));

	// the steel band (90.5 .. 101.5), rounded across its width
	float band = line(r - 96.0, 11.0, aa);
	float s = clamp((r - 90.5) / 11.0, 0.0, 1.0);
	vec3 metal = steel(p) * (0.78 + 0.34 * sin(PI * s));
	o = over(o, metal, band);
	// the pale outer rim and the gold line inside
	o = over(o, rim.rgb, rim.a * line(r - 101.5, 0.8, aa));
	o = over(o, gold.rgb, line(r - 90.6, 1.1, aa));

	// a notch every 15 degrees, longer and heavier at the quarters
	float deg = degrees(atan(q.x, -q.y));
	float near = round(deg / 15.0) * 15.0;
	float big = 1.0 - step(0.5, abs(mod(near + 360.0, 90.0)));
	float r0 = 92.5;
	float r1 = mix(95.5, 97.5, big);
	float w = mix(1.0, 1.6, big);
	float da = radians(deg - near);
	vec2 local = vec2(r * sin(da), r * cos(da));
	float along = max(max(r0 - local.y, local.y - r1), 0.0);
	float tick = line(length(vec2(local.x, along)), w, aa);
	o = over(o, gold.rgb, 0.8 * tick * step(80.0, r));

	// the north plate seated on the ring (its letter is a label over it)
	float dn = length(p - vec2(C, 22.0));
	o = over(o, vec3(0.02, 0.027, 0.043), 0.6 * (1.0 - smoothstep(7.5, 10.5, length(p - vec2(C, 23.0)))));
	o = over(o, plate_fill.rgb, 1.0 - smoothstep(8.0 - aa, 8.0 + aa, dn));
	o = over(o, gold.rgb, line(dn - 8.0, 1.2, aa));

	COLOR = o;
}
