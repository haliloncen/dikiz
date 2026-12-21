cbuffer Camera : register(b0) { float4x4 viewProj; };
Texture2D albedo : register(t0);
SamplerState samp : register(s0);

struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };

float4 PSMain(VSOut i) : SV_TARGET {
    return albedo.Sample(samp, i.uv) * 0.5f;
}
