shader_type canvas_item;
render_mode unshaded, blend_add;
uniform float pixel = 2.0;
uniform vec2 tam = vec2(120.0, 160.0);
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
	vec2 u = floor(UV * tam / pixel) * pixel / tam;
	float y = 1.0 - u.y;
	float x = (u.x - 0.5) * 2.0 - y * y * 0.5 - (n(vec2(y * 4.0 - TIME * 3.0, TIME)) - 0.5) * y * 0.9;
	float ancho = 0.3 * (1.0 - y) * smoothstep(-0.05, 0.25, y) + 0.05;
	float f = 1.0 - abs(x) / ancho + (n(vec2(x * 5.0, y * 6.0 - TIME * 5.0)) - 0.6) * 1.1;
	f *= smoothstep(1.0, 0.6, y);
	vec3 c = f > 0.75 ? vec3(1.0, 0.86, 0.5) : f > 0.4 ? vec3(1.0, 0.5, 0.16) : f > 0.12 ? vec3(0.6, 0.17, 0.07) : vec3(0.0);
	float d = length((u - vec2(0.55, 0.62)) * vec2(1.0, 1.2));
	COLOR = vec4(c + vec3(0.5, 0.2, 0.07) * pow(max(0.0, 1.0 - d * 2.0), 2.0) * 0.7, 1.0);
}
