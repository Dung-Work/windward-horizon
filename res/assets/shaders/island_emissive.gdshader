shader_type spatial;
// Vật liệu tự phát sáng của đảo (đèn lồng, cửa sổ, hải đăng, nấm phát quang, đèn đường băng, lửa trại).
// Ban ngày giảm còn ~15% để không sáng chói vô lý giữa trời nắng.
uniform float energy : hint_range(0.0, 6.0) = 1.6;
uniform float day_factor : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	ALBEDO = COLOR.rgb * 0.65;
	EMISSION = COLOR.rgb * energy * mix(0.15, 1.0, day_factor);
	ROUGHNESS = 0.45;
	SPECULAR = 0.3;
}
