shader_type canvas_item;
render_mode unshaded;
// Una cortina de fuego del ancho que haga falta. Nace del borde de abajo o, contra una
// pared, del costado que diga `pared`.
uniform float pixel = 2.0;
uniform vec2 tam = vec2(120.0, 64.0);
uniform float fuerza = 1.0;
uniform float semilla = 0.0;
uniform float pared = 0.0;
// Cuanto tapa lo que tiene atras. Encima de un cuerpo, menos: se lo tiene que ver arder.
uniform float opaco = 1.0;
// De 0 a 1: no hay piso abajo. La base deja de ser recta y se cierra en punta.
uniform float suelto = 0.0;

// Con enteros y no con seno, igual que llama.gdshader.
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
	vec2 p = floor(UV * tam / pixel) * pixel;
	vec2 q = p + vec2(semilla * 700.0, semilla * 300.0);
	// Lo que sube: el mismo dibujo corrido hacia arriba con el tiempo.
	float sube = n(vec2(q.x * 0.09, q.y * 0.06 + TIME * 6.0)) * 0.6 + n(vec2(q.x * 0.2, q.y * 0.13 + TIME * 9.0)) * 0.4;
	float lejos, largo, borde;
	// Por donde empieza cuando no hay piso: mas abajo en el medio, y despareja.
	float u = (p.x - tam.x * 0.5) / (tam.x * 0.5);
	float alto = min(tam.y * 0.4, 30.0);
	float base = alto * (u * u * 0.9 + 0.4 * n(vec2(q.x * 0.16, TIME * 7.0 + semilla * 9.0)));
	if (pared == 0.0) {
		lejos = max(tam.y - p.y - base * suelto, 0.0) / tam.y;
		largo = 0.35 + 0.12 * suelto + 0.6 * n(vec2(q.x * 0.06, TIME * 2.2 + semilla * 9.0));
		borde = smoothstep(0.0, 18.0, min(p.x, tam.x - p.x));
	} else {
		lejos = (pared > 0.0 ? p.x : tam.x - p.x) / tam.x;
		largo = 0.3 + 0.55 * n(vec2(q.y * 0.07 + TIME * 5.0, semilla * 9.0));
		borde = smoothstep(0.0, 22.0, min(p.y, tam.y - p.y));
	}
	float f = (1.0 - lejos / max(largo * fuerza, 0.02)) * 1.15 + (sube - 0.5) * 1.3 - (1.0 - borde) * 1.1;
	f *= smoothstep(1.0, 0.7, lejos);
	f -= suelto * 1.5 * (1.0 - smoothstep(0.0, alto * 0.4, tam.y - p.y - base));
	vec3 c = f > 0.85 ? vec3(1.0, 0.88, 0.55) : f > 0.5 ? vec3(1.0, 0.55, 0.16) : f > 0.22 ? vec3(0.85, 0.27, 0.07) : f > 0.06 ? vec3(0.36, 0.08, 0.03) : vec3(0.0);
	float a = f > 0.5 ? 1.0 : f > 0.22 ? 0.85 : f > 0.06 ? 0.5 : 0.0;
	// COLOR trae el desvanecido de quien lo lleva.
	COLOR = vec4(c, a * opaco * COLOR.a * clamp(fuerza * 3.0, 0.0, 1.0));
}
