shader_type canvas_item;
render_mode unshaded, blend_add;
// Fuego de una tobera, hacia abajo. `COLOR.a` trae el desvanecido del personaje: sin
// el, el fuego delata a un rival escondido.
uniform vec2 tam = vec2(28.0, 44.0);
uniform float fuerza = 0.0;
uniform float viento = 0.0;
uniform float semilla = 0.0;
// Con enteros y no con seno: ver niebla.gdshader.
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
	vec2 q = (floor(UV * tam / 2.0) + 0.5) * 2.0;
	float y = q.y / tam.y;
	float x = q.x - tam.x * 0.5 - viento * y * y * tam.x * 0.42;
	x += (n(vec2(y * 3.5 - TIME * 11.0 + 200.0, semilla)) - 0.5) * y * 7.0;
	float largo = fuerza * (0.8 + 0.2 * n(vec2(TIME * 17.0, semilla + 3.0)));
	float k = y / max(largo, 0.01);
	// dardo: sale angosto de la boca, engorda y termina en punta
	float ancho = mix(3.6, 6.0, smoothstep(0.0, 0.25, k)) * pow(max(1.0 - k, 0.0), 0.6);
	float f = 1.0 - abs(x) / max(ancho, 0.1);
	f += (n(vec2(x * 0.35 + 30.0, y * 8.0 - TIME * 20.0 + 500.0)) - 0.5) * 0.45 * k;
	f *= step(k, 1.0) * step(abs(x), ancho);
	vec3 c = vec3(0.0);
	if (f > 0.08) c = vec3(0.62, 0.16, 0.06);
	if (f > 0.28) c = vec3(1.0, 0.45, 0.12);
	if (f > 0.5) c = vec3(1.0, 0.78, 0.34);
	if (f > 0.52 && k < 0.36) c = vec3(0.72, 0.9, 1.0);
	float brillo = pow(max(0.0, 1.0 - length(vec2(x / 14.0, (y - 0.22) * 2.2))), 2.0) * 0.4 * fuerza;
	COLOR = vec4((c + vec3(1.0, 0.45, 0.16) * brillo) * COLOR.a, 1.0);
}
