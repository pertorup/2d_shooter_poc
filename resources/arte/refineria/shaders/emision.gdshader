shader_type canvas_item;
render_mode blend_add, unshaded;
// Lo que brilla por si mismo: no lo apaga la penumbra ni lo prende otra lampara.
uniform float fuerza = 1.0;
uniform vec3 tinte = vec3(1.0);
void fragment() {
	COLOR = vec4(texture(TEXTURE, UV).rgb * fuerza * tinte, 1.0);
}
