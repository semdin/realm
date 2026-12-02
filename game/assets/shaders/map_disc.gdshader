shader_type canvas_item;
// The minimap's disc (scripts/ui/hud_minimap.gd): a window onto the map's
// painted sheet (MapSheets) round the player, cut to a circle inside the
// steel ring. The sheet is a texture, not a second camera: the disc costs
// one textured quad a frame. "Lacivert Celik" grades the sheet a little
// cooler and firmer than the world map shows it (the prototype's
// saturate .78, contrast 1.18, brightness .82, hue -6 deg) and darkens it
// toward the rim, so the markers and the arrow stand off it.

uniform sampler2D sheet : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 centre_uv = vec2(0.5);   // the player on the sheet
uniform vec2 span_uv = vec2(0.1);     // the disc's width on the sheet
uniform vec4 outside : source_color = vec4(0.07, 0.065, 0.075, 1.0);
uniform float saturation = 0.78;
uniform float contrast = 1.18;
uniform float brightness = 0.82;
uniform float hue_deg = -6.0;

vec3 hue_rotate(vec3 c, float deg) {
	// the CSS / SVG hue-rotate matrix
	float a = radians(deg);
	float co = cos(a);
	float si = sin(a);
	mat3 m = mat3(
		vec3(0.213 + co * 0.787 - si * 0.213, 0.213 - co * 0.213 + si * 0.143, 0.213 - co * 0.213 - si * 0.787),
		vec3(0.715 - co * 0.715 - si * 0.715, 0.715 + co * 0.285 + si * 0.140, 0.715 - co * 0.715 + si * 0.715),
		vec3(0.072 - co * 0.072 + si * 0.928, 0.072 - co * 0.072 - si * 0.283, 0.072 + co * 0.928 + si * 0.072));
	return m * c;
}

void fragment() {
	vec2 p = UV - vec2(0.5);
	float d = length(p);
	float aa = max(fwidth(d), 0.002);
	float edge = 1.0 - smoothstep(0.5 - aa * 1.5, 0.5, d);
	vec2 uv = centre_uv + p * span_uv;
	vec4 c = texture(sheet, uv);
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		c = outside;
	}
	float luma = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
	c.rgb = mix(vec3(luma), c.rgb, saturation);
	c.rgb = (c.rgb - 0.5) * contrast + 0.5;
	c.rgb = clamp(hue_rotate(c.rgb * brightness, hue_deg), 0.0, 1.0);
	// clear in the middle, 60 % black at the rim (from 0.45 of the radius)
	c.rgb *= 1.0 - 0.6 * clamp((d - 0.225) / 0.275, 0.0, 1.0);
	c.a = edge;
	COLOR = c;
}
