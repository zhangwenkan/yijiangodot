#[compute]
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D hdr_color;
layout(set = 0, binding = 1) uniform sampler3D film_lut;
layout(std430, set = 0, binding = 2) readonly buffer SourceConstants { vec4 cb[67]; } source;
layout(push_constant, std430) uniform Parameters {
    ivec2 size;
    float exposure_domain_scale;
    float vignette_intensity;
    int mode; // 0=legacy analytic diagnostic, 1=generated LUT, 2=captured outdoor LUT.
    int padding0;
    int padding1;
    int padding2;
} params;
#include "native_film_core.glslinc"
#include "native_film_color.glslinc"

float source_vignette_mask(ivec2 pixel) {
    vec2 viewport_pos = (vec2(pixel) + vec2(0.5)) / vec2(params.size) * 2.0 - 1.0;
    float aspect = float(params.size.y) / float(params.size.x);
    float circle_scale = sqrt(2.0) / sqrt(1.0 + aspect * aspect);
    vec2 circle_pos = viewport_pos * vec2(1.0, aspect) * circle_scale;
    circle_pos *= params.vignette_intensity;
    float inv = 1.0 / (dot(circle_pos, circle_pos) + 1.0);
    return inv * inv;
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(pixel, params.size))) return;
    vec4 original = imageLoad(hdr_color, pixel);
    vec3 exposed_hdr = original.rgb * params.exposure_domain_scale;
    if (params.vignette_intensity > 0.0) exposed_hdr *= source_vignette_mask(pixel);
    exposed_hdr = max(exposed_hdr, vec3(0.0)); // Preserve production input contract.
    vec3 result;
    if (params.mode == 0) {
        result = native_film_sdr(exposed_hdr);
    } else {
        vec3 encoded = textureLod(film_lut, native_film_lut_coordinate(exposed_hdr), 0.0).rgb;
        encoded *= uintBitsToFloat(0x3f866666u); // 1.05 exactly once after LUT sampling.
        result = native_film_decode_srgb(encoded);
    }
    // Alpha and following Godot LINEAR exposure=1 remain the production contract.
    imageStore(hdr_color, pixel, vec4(result, original.a));
}
