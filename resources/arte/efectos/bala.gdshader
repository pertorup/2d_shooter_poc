shader_type canvas_item;
render_mode unshaded, blend_add;
// Trazador: punta blanca y cola que se enfria. La punta esta en UV.x = 1.
uniform vec3 punta : source_color = vec3(1.0, 0.97, 0.82);
uniform vec3 cola : source_color = vec3(1.0, 0.5, 0.15);

void fragment() {
	float x = floor(UV.x * 13.0) / 12.0;
	float y = abs(UV.y - 0.5) * 2.0;
	float nucleo = step(y, 0.34) * x * x;
	float halo = (1.0 - y) * x * x * x * 0.45;
	vec3 c = mix(cola, punta, smoothstep(0.6, 0.95, x)) * nucleo + cola * halo;
	COLOR = vec4(c * COLOR.a, 1.0);
}
