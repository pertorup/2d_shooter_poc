shader_type canvas_item;
render_mode unshaded;
uniform vec2 tam = vec2(3400.0, 300.0);
uniform vec3 color : source_color = vec3(0.17, 0.31, 0.36);
uniform float fuerza = 0.5;
uniform float pixel = 2.0;
// Con enteros y no con seno: el seno pierde precision al repetirse entre celdas
// vecinas y el ruido queda con escalones rectangulares a la vista.
float h(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p))) * uvec2(1597334677u, 3812015801u);
	uint m = (q.x ^ q.y) * 1597334677u;
	return float(m ^ (m >> 15u)) / 4294967295.0;
}
float n(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 q = floor(UV * tam / (pixel * 2.0)) * pixel * 2.0;
	float a = n(q * vec2(0.004, 0.012) + vec2(TIME * 0.06, 0.0)) * 0.6
			+ n(q * vec2(0.013, 0.03) + vec2(-TIME * 0.05, TIME * 0.02)) * 0.4;
	float y = q.y / tam.y;
	a = smoothstep(0.25, 0.85, a) * smoothstep(0.0, 0.75, y);
	COLOR = vec4(color, floor(a * 12.0) / 12.0 * fuerza);
}
