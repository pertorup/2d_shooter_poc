shader_type canvas_item;
render_mode unshaded, blend_add;
uniform vec2 tam = vec2(1000.0);
uniform vec3 color : source_color = vec3(0.45, 0.62, 0.7);
uniform float fuerza = 0.2;
uniform float columna = 7.0;
uniform float largo = 34.0;
uniform float velocidad = 1100.0;
uniform float densidad = 0.5;
uniform float inclinacion = 0.16;
// Con enteros y no con seno: el seno pierde precision al repetirse entre celdas
// vecinas y el ruido queda con escalones rectangulares a la vista.
float h(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p))) * uvec2(1597334677u, 3812015801u);
	uint m = (q.x ^ q.y) * 1597334677u;
	return float(m ^ (m >> 15u)) / 4294967295.0;
}
void fragment() {
	vec2 p = UV * tam;
	p.x += p.y * inclinacion;
	float c = floor(p.x / columna);
	float r = h(vec2(c, 3.0));
	float paso = largo * (5.0 + r * 9.0);
	float y = p.y - TIME * velocidad * (0.8 + r * 0.45) + r * 999.0;
	float fila = floor(y / paso);
	float f = fract(y / paso) * paso;
	float viva = step(h(vec2(c, fila)), densidad);
	float x = step(fract(p.x / columna) * columna, 1.3);
	float g = viva * x * smoothstep(0.0, largo, f) * step(f, largo);
	COLOR = vec4(color * g * fuerza, 1.0);
}
