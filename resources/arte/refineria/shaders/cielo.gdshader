shader_type canvas_item;
render_mode unshaded;
uniform vec2 tam = vec2(2600.0, 1300.0);
uniform float pixel = 2.0;
uniform vec3 alto : source_color = vec3(0.018, 0.03, 0.06);
uniform vec3 medio : source_color = vec3(0.05, 0.1, 0.15);
uniform vec3 bajo : source_color = vec3(0.23, 0.38, 0.42);
uniform vec3 fuego : source_color = vec3(0.75, 0.3, 0.12);
uniform vec2 foco = vec2(0.448, 0.36);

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
float fbm(vec2 p) {
	float a = 0.5; float s = 0.0;
	for (int i = 0; i < 5; i++) { s += a * n(p); p = p * 2.03 + 7.1; a *= 0.5; }
	return s;
}
void fragment() {
	vec2 q = floor(UV * tam / (pixel * 2.0)) * pixel * 2.0;
	vec2 u = q / tam;
	float t = TIME * 0.012;
	float nube = fbm(vec2(u.x * 5.0 + t, u.y * 9.0) + fbm(vec2(u.x * 3.0 - t, u.y * 5.0)) * 1.6);
	float y = u.y + (nube - 0.5) * 0.22;
	vec3 c = mix(alto, medio, smoothstep(0.05, 0.45, y));
	c = mix(c, bajo, smoothstep(0.4, 0.85, y));
	c *= 0.72 + nube * 0.62;
	float d = length((u - foco) * vec2(1.5, 2.3));
	float lat = 0.9 + 0.1 * sin(TIME * 5.0 + sin(TIME * 2.3) * 2.0);
	c += fuego * exp(-d * 4.2) * (0.25 + nube * 0.8) * lat * 0.55;
	// bandas con tramado, para que el degrade sea de pixel art y no de aerografo
	float b = (h(q) - 0.5) * 0.55;
	COLOR = vec4(floor(c * 56.0 + 0.5 + b) / 56.0, 1.0);
}
