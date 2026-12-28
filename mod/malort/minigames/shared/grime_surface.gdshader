shader_type spatial;
// A texture tiled in world space (triplanar), so walls, floors and counters of any size take the
// game's grimy textures without UVs. Only for things that don't move. `uv_rect` picks the part of
// the texture to tile, for textures that hold other things too.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float tile = 1.0; // metres per repeat
uniform vec4 uv_rect = vec4(0.0, 0.0, 1.0, 1.0); // x, y, width, height
uniform float roughness_value = 0.85;
uniform float metallic_value = 0.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 plane(vec2 p) {
	vec2 uv = p / tile;
	// Gradients from the unwrapped coordinates, so mipmaps don't break at the tile seams.
	vec2 dx = dFdx(uv) * uv_rect.zw;
	vec2 dy = dFdy(uv) * uv_rect.zw;
	return textureGrad(albedo_tex, uv_rect.xy + fract(uv) * uv_rect.zw, dx, dy).rgb;
}

void fragment() {
	vec3 w = pow(abs(world_normal), vec3(4.0));
	w /= (w.x + w.y + w.z);
	vec3 c = plane(vec2(world_pos.z, -world_pos.y)) * w.x
		+ plane(world_pos.xz) * w.y
		+ plane(vec2(world_pos.x, -world_pos.y)) * w.z;
	ALBEDO = c * tint.rgb;
	ROUGHNESS = roughness_value;
	METALLIC = metallic_value;
}
