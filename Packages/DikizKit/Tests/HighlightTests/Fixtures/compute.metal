#include <metal_stdlib>
using namespace metal;

kernel void scale(device float *data [[buffer(0)]],
                  constant float &k [[buffer(1)]],
                  uint i [[thread_position_in_grid]]) {
    data[i] *= k;
}
