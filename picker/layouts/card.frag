#version 440
// Bake alongside this file with the qsb command in docs/DEVELOPMENT.md.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float corner;
    vec2 extent;
    vec2 crop;
    float mirror;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    vec2 uv = qt_TexCoord0;
    // Signed distance to a rounded rectangle, measured in device pixels.
    float r = clamp(corner, 0.0, 0.5 * min(extent.x, extent.y));
    vec2 q = (abs(uv - 0.5) - 0.5) * extent + r;
    float distanceToEdge = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
    float alpha = clamp(0.5 - distanceToEdge, 0.0, 1.0);
    if (mirror > 0.5) {
        // Original reflection stops at 0%, 35% and 70% of the card.
        float t = uv.y / 0.35;
        float fade = mix(115.0, 38.0, min(1.0, t)) * clamp(2.0 - t, 0.0, 1.0);
        alpha *= fade / 255.0;
        uv.y = 1.0 - uv.y;
    }
    fragColor = texture(source, (uv - 0.5) * crop + 0.5) * (alpha * qt_Opacity);
}
