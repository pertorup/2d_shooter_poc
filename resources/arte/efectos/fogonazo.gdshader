shader_type canvas_item;
render_mode unshaded, blend_add;
// Estrella del disparo. La grilla queda derecha y lo que gira es la forma.
uniform float lado = 64.0;
uniform float angulo = 0.0;
uniform float escala = 8.0;
uniform float t = 0.0;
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
	vec2 p = (floor(UV * lado / 2.0) + 0.5) * 2.0 - lado * 0.5;
	p = vec2(cos(angulo) * p.x + sin(angulo) * p.y, -sin(angulo) * p.x + cos(angulo) * p.y) / escala;
	float vida = 1.0 - t;
	float largo = (2.5 + h(vec2(semilla, 1.0)) * 1.1) * (0.45 + 0.55 * vida);
	// lengua principal, dos laterales y el nucleo
	float f = 1.0 - abs(p.y) / max(0.62 * (1.0 - p.x / largo), 0.01);
	f = p.x < -0.2 || p.x > largo ? 0.0 : f;
	vec2 l = vec2(p.x * 0.6 + abs(p.y) * 0.8, abs(p.y) * 0.6 - p.x * 0.8);
	float lat = 1.4 * vida;
	f = max(f, l.x < 0.0 || l.x > lat ? 0.0 : 1.0 - abs(l.y) / max(0.3 * (1.0 - l.x / lat), 0.01));
	f = max(f, 1.1 - length(p) / 0.75);
	f *= 0.55 + 0.6 * vida;
	vec3 c = vec3(0.0);
	if (f > 0.05) c = vec3(0.8, 0.28, 0.08);
	if (f > 0.25) c = vec3(1.0, 0.62, 0.2);
	if (f > 0.5) c = vec3(1.0, 0.94, 0.7);
	COLOR = vec4(c * COLOR.a, 1.0);
}
