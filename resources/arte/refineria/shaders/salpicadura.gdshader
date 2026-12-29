shader_type canvas_item;
render_mode unshaded, blend_add;
// Gotas que rebotan sobre el canto de arriba de cada superficie.
uniform vec2 tam = vec2(200.0, 8.0);
uniform float pixel = 2.0;
uniform float semilla = 0.0;
// Con enteros y no con seno: el seno pierde precision al repetirse entre celdas
// vecinas y el ruido queda con escalones rectangulares a la vista.
float h(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p))) * uvec2(1597334677u, 3812015801u);
	uint m = (q.x ^ q.y) * 1597334677u;
	return float(m ^ (m >> 15u)) / 4294967295.0;
}
void fragment() {
	vec2 q = floor(UV * tam / pixel);
	float alto = floor(tam.y / pixel);
	float celda = floor(q.x / 6.0);
	float r = h(vec2(celda, semilla));
	float t = TIME * (2.2 + r) + r * 17.0;
	float ciclo = floor(t);
	float f = fract(t);
	float cx = 1.0 + floor(h(vec2(celda + semilla, ciclo)) * 4.0);
	float dx = abs(q.x - celda * 6.0 - cx);
	float dy = alto - 1.0 - q.y;
	float a = 0.0;
	if (f < 0.12) { a = step(dx, 0.5) * step(dy, 2.5); }
	else if (f < 0.26) { a = step(abs(dx - 1.0), 0.1) * step(abs(dy - 1.0), 0.1) + step(dx, 1.1) * step(dy, 0.1) * 0.6; }
	else if (f < 0.36) { a = step(abs(dx - 2.0), 0.1) * step(dy, 0.1) * 0.6; }
	COLOR = vec4(vec3(0.42, 0.58, 0.66) * a * 0.34 * step(r, 0.7), 1.0);
}
