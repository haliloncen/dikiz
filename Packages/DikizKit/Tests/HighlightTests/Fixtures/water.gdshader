shader_type canvas_item;

uniform float speed : hint_range(0.0, 5.0) = 1.0;
uniform vec4 tint : source_color = vec4(0.2, 0.5, 1.0, 1.0);

void fragment() {
	vec2 uv = UV + vec2(sin(TIME * speed + UV.y * 10.0) * 0.01, 0.0);
	COLOR = texture(TEXTURE, uv) * tint;
}
