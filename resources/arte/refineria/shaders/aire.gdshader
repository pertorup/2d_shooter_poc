shader_type canvas_item;
render_mode blend_add;
// El aire humedo entre la lampara y los ojos. Es casi negro por si solo: lo que se
// ve es la luz del nivel pegandole, con sus sombras. Asi el haz visible y el
// escondite salen de la misma lampara y no pueden contradecirse.
uniform vec2 tam = vec2(512.0);
uniform vec2 origen = vec2(0.0);
uniform float densidad = 0.17;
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
	vec2 p = floor((origen + UV * tam) / 3.0) * 3.0;
	float a = n(p * vec2(0.006, 0.012) + vec2(TIME * 0.09, 0.0));
	a = a * 0.6 + 0.4 * n(p * vec2(0.017, 0.03) - vec2(TIME * 0.13, TIME * 0.03));
	COLOR = vec4(vec3(densidad * (0.45 + a)), 1.0);
}
