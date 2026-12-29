shader_type canvas_item;
// Pixel art a cualquier escala sin que tiemble. La camara usa una escala no entera
// (0,8 por el estirado de la ventana), asi que con filtro "nearest" unos pixeles
// miden dos de pantalla y otros tres, y al moverse titilan. Esto deja cada pixel
// plano por dentro y suaviza solo el borde, lo justo para que mida siempre igual.
uniform vec3 tinte : source_color = vec3(1.0);

vec2 afinar(vec2 uv, vec2 tam) {
	vec2 p = uv * tam;
	vec2 borde = floor(p + 0.5);
	return (borde + clamp((p - borde) / max(fwidth(p), vec2(1e-5)), -0.5, 0.5)) / tam;
}

// El modulate llega por el color del vertice. Hay que arrastrarlo a mano: al pisar
// COLOR se pierde, y el jetpack de un rival escondido quedaba a la vista.
varying vec4 modulado;

void vertex() {
	modulado = COLOR;
}

void fragment() {
	vec2 uv = afinar(UV, 1.0 / TEXTURE_PIXEL_SIZE);
	COLOR = texture(TEXTURE, uv) * modulado;
	COLOR.rgb *= tinte;
	NORMAL_MAP = texture(NORMAL_TEXTURE, uv).rgb;
	NORMAL_MAP_DEPTH = 1.0;
}
