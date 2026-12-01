
// Mode 0 leaves the complete production fragment result intact.
if (water_brdf_mode != 0 && audit_view == 0 && !water_brdf_capture_suppressed
        && source_transparent_sky_mode == 1 && source_sh9_enabled) {
    vec3 water_brdf_n = normalize(NORMAL);
    vec3 water_brdf_v = normalize(VIEW);
    vec3 water_brdf_world_r = normalize((INV_VIEW_MATRIX * vec4(reflect(-water_brdf_v, water_brdf_n), 0.0)).xyz);
    vec3 water_brdf_radiance = water_brdf_enabled
        ? textureLod(water_brdf_capture, water_brdf_world_r, 0.0).rgb * water_brdf_linear_gain
        : vec3(0.0);
    if (water_brdf_mode == 1) {
        // The same RAW cube as mode 2. Godot still applies occlusion and DFG.
        RADIANCE = vec4(water_brdf_radiance, 1.0);
    } else {
        // Source BRDF must not pass through Godot DFG a second time.
        RADIANCE = vec4(0.0, 0.0, 0.0, 1.0);
        if (water_brdf_mode == 2) {
            vec3 water_brdf_f0 = mix(vec3(0.16 * SPECULAR * SPECULAR), ALBEDO, METALLIC);
            float water_brdf_nov = clamp(dot(water_brdf_n, water_brdf_v), 0.0, 1.0);
            vec3 water_brdf_world_n = normalize((INV_VIEW_MATRIX * vec4(water_brdf_n, 0.0)).xyz);
            vec3 water_brdf_sky = source_sh9_enabled ? source_sh9_evaluate(water_brdf_world_n) : vec3(0.0);
            float water_brdf_occlusion = water_existing_specular_occlusion(water_brdf_sky, ROUGHNESS, METALLIC);
            EMISSION += water_brdf_radiance * water_native_env_brdf(water_brdf_f0, ROUGHNESS, water_brdf_nov) * water_native_reflection_compensation(water_brdf_f0) * water_brdf_occlusion;
        }
    }
}
