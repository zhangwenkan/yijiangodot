// Isolated reflection diagnostic. These are NOT replacement water/material inputs.
uniform int water_brdf_mode = 0;
uniform bool water_brdf_enabled = true;
uniform bool water_brdf_capture_suppressed = false;
uniform samplerCube water_brdf_capture : filter_linear;
uniform vec3 water_brdf_linear_gain = vec3(1.0);

// Water_Material-43996-ps_5_0.asm.txt lines 602-612, with saturated NoV.
vec3 water_native_env_brdf(vec3 f0, float roughness, float nov) {
    vec4 r = roughness * vec4(-1.0, -0.0275, -0.572, 0.022)
        + vec4(1.0, 0.0425, 1.04, -0.04);
    float a004 = min(r.x * r.x, exp2(-9.28 * nov)) * r.x + r.y;
    vec2 ab = vec2(-1.04, 1.04) * a004 + r.zw;
    return f0 * ab.x + vec3(clamp(50.0 * f0.g, 0.0, 1.0) * ab.y);
}

// Reproduce the EXISTING Godot occlusion in mode 2, so mode 1 vs 2 isolates
// BRDF rather than accidentally removing another engine lighting operation.
// Validated scope: no SSAO/SSIL/GI/lightmap/bent normal; AO=1; source SH9 mode1.
float water_existing_specular_occlusion(vec3 sky_irradiance, float roughness, float metallic) {
    float occlusion = min(dot(sky_irradiance, vec3(0.3, 0.59, 0.11)) * 8.0, 1.0);
    float reflective = (1.0 - roughness) * metallic;
    return max(min(reflective * occlusion * 10.0, 1.0), occlusion);
}

// DXBC op536..540: consecutive MADs form this linear compensation, not a cubic.
vec3 water_native_reflection_compensation(vec3 f0) {
    return max(vec3(1.0), vec3(0.9996) + 0.0005 * f0);
}
