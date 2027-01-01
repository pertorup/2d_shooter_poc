shader_type canvas_item;
render_mode unshaded;
// La figura entera pasada a pixeles gruesos, despues de armada e iluminada.
// Pixelar cada parte por separado dejaria una grilla distinta por miembro, girada
// con el; asi el brazo que apunta a 37 grados cae en la misma grilla que el torso.
// La grilla va pegada al personaje: al caminar no le hierven los bordes.
uniform sampler2D pantalla : hint_screen_texture, repeat_disable, filter_nearest;
uniform float pixel = 2.0;
uniform vec4 contorno : source_color = vec4(0.02, 0.035, 0.055, 0.85);
uniform float realce = 0.36;
// De 0 a 1: el que murio quemado queda negro, sin perder del todo el relieve.
uniform float quemado = 0.0;
varying vec2 pos;

void vertex() {
	pos = VERTEX;
}

vec4 leer(vec2 celda, vec2 aca, vec2 uv, mat2 a_pantalla, vec2 tam) {
	// El cuarto de pixel evita caer justo entre dos texeles, donde el redondeo parpadea.
	return textureLod(pantalla, uv + (a_pantalla * ((celda + 0.5) * pixel - aca) + 0.25) * tam, 0.0);
}

// Un pixel grueso: el color si hay cuerpo, y si no, el contorno cuando toca a uno.
vec4 celda_en(vec2 c, vec2 aca, vec2 uv, mat2 m, vec2 tam) {
	vec4 v = leer(c, aca, uv, m, tam);
	if (v.a > 0.45) {
		// Levanta las sombras sin tocar el tono: de noche los colores se iban a gris y
		// no se sabia quien era quien.
		vec3 rgb = v.rgb / v.a;
		float brillo = max(max(rgb.r, rgb.g), max(rgb.b, 0.02));
		rgb *= pow(brillo, -realce);
		float gris = dot(rgb, vec3(0.3, 0.59, 0.11));
		vec3 vivo = max(mix(vec3(gris), rgb, 1.2), vec3(0.0));
		return vec4(mix(vivo, vec3(0.055, 0.045, 0.04) + gris * 0.1, quemado), 1.0);
	}
	float vecino = max(
		max(leer(c + vec2(1.0, 0.0), aca, uv, m, tam).a, leer(c - vec2(1.0, 0.0), aca, uv, m, tam).a),
		max(leer(c + vec2(0.0, 1.0), aca, uv, m, tam).a, leer(c - vec2(0.0, 1.0), aca, uv, m, tam).a));
	return vecino > 0.45 ? vec4(contorno.rgb * contorno.a, contorno.a) : vec4(0.0);
}

void fragment() {
	mat2 m = inverse(mat2(dFdx(pos), dFdy(pos)));
	vec2 g = pos / pixel;
	// Pixel plano por dentro y borde de un pixel de pantalla, igual que pixel.gdshader.
	vec2 borde = floor(g + 0.5);
	vec2 mezcla = clamp((g - borde) / max(fwidth(g), vec2(1e-5)) + 0.5, 0.0, 1.0);
	vec4 a = celda_en(borde - vec2(1.0, 1.0), pos, SCREEN_UV, m, SCREEN_PIXEL_SIZE);
	vec4 b = celda_en(borde - vec2(0.0, 1.0), pos, SCREEN_UV, m, SCREEN_PIXEL_SIZE);
	vec4 c = celda_en(borde - vec2(1.0, 0.0), pos, SCREEN_UV, m, SCREEN_PIXEL_SIZE);
	vec4 d = celda_en(borde, pos, SCREEN_UV, m, SCREEN_PIXEL_SIZE);
	vec4 v = mix(mix(a, b, mezcla.x), mix(c, d, mezcla.x), mezcla.y);
	COLOR *= vec4(v.rgb / max(v.a, 0.0001), v.a);
}
