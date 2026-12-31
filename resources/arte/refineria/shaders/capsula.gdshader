shader_type canvas_item;
render_mode unshaded;
// El liquido verde de la capsula: remolino que sube, burbujas y borde de vidrio.
// Sin iluminar: tiene que leerse a oscuras.
uniform vec2 tam = vec2(48.0, 80.0);
uniform float pixel = 2.0;
uniform float pulso = 0.0;
float h(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p))) * uvec2(1597334677u, 3812015801u);
	uint m = (q.x ^ q.y) * 1597334677u;
	return float(m ^ (m >> 15u)) / 4294967295.0;
}
float n(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}
float burbujas(vec2 q, float columna, float velocidad, float radio) {
	float c = floor(q.x / columna);
	float azar = h(vec2(c, 91.0));
	float y = mod(q.y + TIME * velocidad * (0.7 + azar * 0.6) + azar * 200.0, 44.0);
	vec2 d = vec2(mod(q.x, columna) - columna * 0.5 + sin(TIME * 2.0 + azar * 6.0) * 1.5, y - 22.0);
	return step(length(d), radio);
}
void fragment() {
	vec2 q = (floor(UV * tam / pixel) + 0.5) * pixel;
	float lado = abs(q.x / tam.x - 0.5) * 2.0;
	// El remolino: el ruido se tuerce con la altura y sube.
	float giro = sin(q.y * 0.09 + TIME * 2.4) * 7.0;
	float a = n(vec2((q.x + giro) * 0.09, q.y * 0.055 + TIME * 1.5)) * 0.62
			+ n(vec2((q.x - giro) * 0.17, q.y * 0.11 + TIME * 2.5)) * 0.38;
	a = smoothstep(0.2, 0.82, a);
	// Se oscurece hacia los costados: eso lo hace ver redondo.
	a *= 1.0 - 0.6 * lado * lado;
	a = clamp(a + pulso * 0.8, 0.0, 1.0);
	a = floor(a * 6.0 + 0.5) / 6.0;
	vec3 c = a < 0.5 ? mix(vec3(0.01, 0.13, 0.08), vec3(0.05, 0.62, 0.27), a * 2.0)
			: mix(vec3(0.05, 0.62, 0.27), vec3(0.62, 1.0, 0.62), a * 2.0 - 1.0);
	c += vec3(0.25, 0.5, 0.3) * max(burbujas(q, 12.0, 34.0, 2.2), burbujas(q + 5.0, 16.0, 22.0, 3.0));
	// Reflejo del vidrio.
	c += vec3(0.16, 0.24, 0.2) * step(abs(q.x - tam.x * 0.2), 1.5);
	COLOR = vec4(c, 0.92);
}
