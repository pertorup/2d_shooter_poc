shader_type canvas_item;
render_mode unshaded;
// Una bocanada del lanzallamas. Se dibujan muchas encimadas, cada una en su cuadrado, y lo
// que cambia de una a otra viene en COLOR: r cuanto de su vida paso, g semilla, b lado / 128.
uniform float pixel = 2.0;

// Con enteros y no con seno, igual que fuego.gdshader.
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
	float vida = COLOR.r;
	float lado = COLOR.b * 128.0;
	vec2 p = (floor(UV * lado / pixel) + 0.5) * pixel - lado * 0.5;
	float d = length(p) / (lado * 0.5);
	vec2 q = p + vec2(COLOR.g * 900.0 + 300.0, COLOR.g * 400.0 + 300.0);
	float r = n(q * 0.11 + vec2(0.0, TIME * 7.0)) * 0.6 + n(q * 0.26 + vec2(0.0, TIME * 11.0)) * 0.4;
	float f = (1.0 - d) * 1.5 + (r - 0.5) * 1.3 - vida * vida * 0.85;
	f *= step(d, 1.0);
	vec3 c = f > 0.95 ? vec3(1.0, 0.93, 0.66) : f > 0.58 ? vec3(1.0, 0.6, 0.18) : f > 0.3 ? vec3(0.9, 0.3, 0.07) : vec3(0.36, 0.08, 0.03);
	float a = f > 0.58 ? 0.95 : f > 0.3 ? 0.8 : f > 0.16 ? 0.4 : 0.0;
	COLOR = vec4(c, a);
}
