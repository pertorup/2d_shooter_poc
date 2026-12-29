shader_type canvas_item;
render_mode unshaded;
// Bola de fuego en pixeles de 2: estalla blanca, se enfria a naranja y rojo, y deja
// humo. El anillo pasa por el radio exacto que hace dano: ver explosion.gd.
uniform float lado = 300.0;
uniform float radio = 110.0;
uniform float t = 0.0;   // segundos desde que estallo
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
	float d = length(p) / radio;
	float ang = atan(p.y, p.x);
	vec2 s = p / radio + semilla * 7.3 + 40.0;
	float ruido = n(s * 5.0 - vec2(0.0, -t * 2.5)) * 0.6 + n(s * 12.0 + t * 3.0) * 0.4;

	// fuego: crece de golpe y se come desde adentro
	float crece = 0.86 * (1.0 - exp(-t * 14.0));
	float hueco = smoothstep(0.1, 0.5, t) * 1.15;
	// los gajos se separan a medida que se enfria, asi termina en jirones y no en bola
	float jiron = n(s * 3.2 + vec2(0.0, t * 1.5)) * 0.6 + n(s * 8.0 + 9.0) * 0.4;
	float calor = (crece - d) * mix(2.6, 0.9, hueco / 1.15) + (ruido - 0.45) * 1.7 - hueco * (0.1 + jiron * 2.6) + 0.35 * exp(-t * 9.0);
	calor *= step(t, 0.55);
	vec4 c = vec4(0.0);
	// humo, siempre translucido: no puede tapar a nadie
	vec2 sube = vec2(p.x, p.y + t * 34.0) / radio;
	float hd = length(sube);
	float humo = n(sube * 4.0 + semilla * 3.0 + 20.0) * 0.7 + n(sube * 9.0 + t + 20.0) * 0.3;
	float hm = smoothstep(0.95, 0.4, hd) * smoothstep(0.3, 0.55, humo) * smoothstep(0.06, 0.25, t) * smoothstep(1.1, 0.4, t);
	hm = floor(hm * 4.0 + h(p) * 0.6) / 4.0;
	c = vec4(mix(vec3(0.10, 0.09, 0.11), vec3(0.46, 0.41, 0.4), step(0.6, humo)), hm * 0.6);

	if (calor > 0.05) c = vec4(0.36, 0.09, 0.06, 0.8);
	if (calor > 0.2) c = vec4(0.78, 0.2, 0.07, 1.0);
	if (calor > 0.45) c = vec4(1.0, 0.48, 0.12, 1.0);
	if (calor > 0.8) c = vec4(1.0, 0.8, 0.32, 1.0);
	if (calor > 1.25) c = vec4(1.0, 0.98, 0.86, 1.0);

	// onda: llega al borde del dano y ahi se corta en gajos
	float onda = min(1.0, 1.0 - pow(1.0 - min(t / 0.16, 1.0), 3.0));
	float grosor = 2.6 / radio;
	float gajo = step(0.32 + t * 1.3, h(vec2(floor(ang * 9.0) + 50.0, semilla * 100.0)));
	if (abs(d - onda * (1.0 - grosor)) < grosor && t < 0.34 && gajo > 0.5) c = vec4(1.0, 0.86, 0.6, 0.95 - t * 1.8);
	COLOR = vec4(c.rgb, c.a * COLOR.a);
}
