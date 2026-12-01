#[compute]
#version 450
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(rgba32f, set = 0, binding = 0) uniform writeonly image3D lut_target;
layout(std430, set = 0, binding = 1) readonly buffer SourceConstants { vec4 cb[67]; } source;
#include "native_film_core.glslinc"
#include "native_film_color.glslinc"

void main() {
    ivec3 texel = ivec3(gl_GlobalInvocationID.xyz);
    if (any(greaterThanEqual(texel, ivec3(32)))) return;
    // Do not clamp each native grid input before the copied grading core.
    vec3 linear_color = native_film_sdr(native_film_grid_hdr(texel));
    imageStore(lut_target, texel, vec4(native_film_store_rgb10(linear_color), 0.0));
}
