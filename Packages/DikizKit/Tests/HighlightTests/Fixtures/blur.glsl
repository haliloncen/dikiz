#version 330 core
in vec2 vUV;
out vec4 fragColor;
uniform sampler2D uTex;
uniform vec2 uTexel;

void main() {
    vec4 sum = vec4(0.0);
    for (int i = -2; i <= 2; ++i) {
        sum += texture(uTex, vUV + vec2(float(i), 0.0) * uTexel);
    }
    fragColor = sum / 5.0;
}
