shader_type canvas_item;
render_mode unshaded;
// Plantas lejanas: cuanto mas atras, menos detalle propio y mas color de aire.
uniform vec3 aire : source_color = vec3(0.1, 0.2, 0.26);
uniform vec3 bruma : source_color = vec3(0.16, 0.3, 0.35);
uniform float detalle = 0.35;
uniform sampler2D emision : source_color, filter_linear, repeat_disable;
void fragment() {
	vec2 tam = 1.0 / TEXTURE_PIXEL_SIZE;
	vec2 p = UV * tam;
	vec2 borde = floor(p + 0.5);
	vec2 uv = (borde + clamp((p - borde) / max(fwidth(p), vec2(1e-5)), -0.5, 0.5)) / tam;
	vec4 t = texture(TEXTURE, uv);
	vec3 c = mix(aire, t.rgb * aire * 3.2, detalle);
	c = mix(c, bruma, smoothstep(0.35, 1.0, UV.y) * 0.85);
	c += texture(emision, uv).rgb * 0.8;
	COLOR = vec4(c, t.a);
}
