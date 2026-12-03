shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// The cold wave of a Frost Grip blast (FrostFX): a ring wall (an open
// cylinder FrostFX scales out with the rime's front) that bends what is
// behind it, as cold air does, streaked with frost blown outward and
// thinning to nothing at its top and its foot. It is over in a third of a
// second. `strength` (instance) fades it; UV.x runs round it, UV.y up it.

uniform sampler2D noise : repeat_enable, filter_linear_mipmap, hint_default_white;
// read without mipmaps: a mipmapped screen read rebuilds the whole chain every frame
uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform vec3 frost : source_color = vec3(0.85, 0.95, 1.0);
instance uniform float strength = 1.0;
instance uniform float seed = 0.0;

void fragment() {
	float up = UV.y;
	float shape = smoothstep(0.0, 0.25, 1.0 - up) * smoothstep(0.0, 0.15, up);
	float streak = textureLod(noise, vec2(UV.x * 9.0 + seed, up * 0.6 - strength * 0.4), 0.0).r;
	float wisps = smoothstep(0.45, 0.85, streak) * shape;
	vec2 bend = (NORMAL.xy * 0.05 + (streak - 0.5) * 0.02) * shape * strength;
	vec3 behind = texture(screen_texture, SCREEN_UV + bend).rgb;
	float facing = abs(dot(NORMAL, VIEW));
	float rim = pow(1.0 - facing, 2.0);
	ALBEDO = mix(behind, frost, wisps * 0.6 + rim * 0.25);
	ALPHA = clamp(shape * strength * (0.75 + wisps * 0.25), 0.0, 1.0);
}
