shader_type canvas_item;
render_mode unshaded;
// Piso mojado: espeja lo que ya se dibujo arriba. No revela a nadie que no se vea,
// porque copia la pantalla y no el mundo.
uniform sampler2D pantalla : hint_screen_texture, filter_linear, repeat_disable;
uniform vec2 tam = vec2(512.0, 26.0);
uniform float origen_x = 0.0;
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
	vec2 q = (floor(UV * tam / pixel) + 0.5) * pixel;
	vec2 m = vec2(origen_x + q.x, q.y);
	float esc = dFdy(SCREEN_UV.y) / dFdy(UV.y);
	float escx = dFdx(SCREEN_UV.x) / dFdx(UV.x);
	float arriba = SCREEN_UV.y - (UV.y + q.y * 3.2 / tam.y) * esc;
	float onda = sin(q.y * 1.1 + TIME * 3.0 + m.x * 0.05) * 1.6 + (n(vec2(m.x * 0.1, q.y * 0.6 + TIME * 2.0)) - 0.5) * 5.0;
	float sx = SCREEN_UV.x + ((q.x + onda) / tam.x - UV.x) * escx;
	vec3 c = vec3(0.0);
	for (int i = -1; i <= 1; i++) c += texture(pantalla, vec2(sx, arriba + float(i) * esc * 0.09)).rgb;
	c /= 3.0;
	float agua = smoothstep(0.4, 0.56, n(vec2(m.x * 0.011, m.y * 0.06)) * 0.75 + n(m * vec2(0.05, 0.2)) * 0.25);
	// anillos de gota
	vec2 cel = floor(m / vec2(26.0, 13.0));
	float r = h(cel);
	float t = fract(TIME * (0.7 + r * 0.5) + r * 9.0);
	vec2 d = (m - (cel + vec2(0.5)) * vec2(26.0, 13.0)) * vec2(1.0, 2.4);
	float anillo = smoothstep(1.6, 0.4, abs(length(d) - t * 11.0)) * (1.0 - t);
	COLOR = vec4(c * 1.6 + vec3(0.2, 0.3, 0.34) * anillo * 0.5, mix(0.3, 0.92, agua));
}
