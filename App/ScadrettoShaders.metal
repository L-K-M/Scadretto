// Scadretto viewport shaders.
//
// Compiled into the app's .metallib at build time; the ScadrettoViewport
// package looks the entry points up by name in the supplied MTLLibrary and
// never compiles source at runtime (plan/04-macOS-Editor.md). Entry point
// names must match ScadrettoViewport's `ViewportShader` constants.
//
// Vertex layout (buffer 0, stride 24): float3 position in render space,
// float3 normal-or-color. Uniform block (buffer 1): `ViewportUniforms`,
// shared verbatim with the Swift side.

#include <metal_stdlib>
using namespace metal;

struct ViewportUniforms {
    float4x4 viewProjection;
    float4 baseColor;
    float4 edgeColor;
    float4 lightDirection; // xyz = direction toward the key light, render space
    float staleDim;        // 1 normal, <1 dims a scene superseded by a pending evaluation
    float3 _padding;
};

struct MeshVertex {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
};

struct MeshOut {
    float4 clip [[position]];
    float3 position;
    float3 normal [[centroid_perspective]];
};

vertex MeshOut scadrettoVertex(MeshVertex in [[stage_in]],
                               constant ViewportUniforms &uniforms [[buffer(1)]]) {
    MeshOut out;
    out.clip = uniforms.viewProjection * float4(in.position, 1.0);
    out.position = in.position;
    out.normal = in.normal;
    return out;
}

// Shade each CAD face with its own flat normal, computed per triangle on the CPU and looked up
// by primitive ID, so long sliver triangles shade exactly under multisampling. The worker's
// meshes are consistently wound; the centroid-interpolated vertex normal only rescues a face
// whose winding plainly points into the solid.
static float3 faceNormal(float3 face, float3 interpolated) {
    float3 outward = normalize(interpolated);
    float3 normal = normalize(face);
    return dot(normal, outward) < -0.5 ? -normal : normal;
}

fragment float4 scadrettoFragment(MeshOut in [[stage_in]],
                                  uint primitive [[primitive_id]],
                                  constant ViewportUniforms &uniforms [[buffer(1)]],
                                  const device float4 *faceNormals [[buffer(2)]]) {
    float3 normal = faceNormal(faceNormals[primitive].xyz, in.normal);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float diffuse = max(dot(normal, light), 0.0);
    // Hemisphere fill keyed to the Z-up world: warm sky above, dark ground
    // below, so undersides read without a second light source.
    float sky = 0.5 + 0.5 * normal.z;
    float ambient = mix(0.26, 0.46, sky);
    float3 color = uniforms.baseColor.rgb * (ambient + 0.60 * diffuse);
    return float4(color * uniforms.staleDim, uniforms.baseColor.a);
}

// Flat dark triangles for the Show Edges wireframe pass, drawn with
// triangleFillMode = lines over the depth-biased fill.
fragment float4 scadrettoEdgeFragment(MeshOut in [[stage_in]],
                                      constant ViewportUniforms &uniforms [[buffer(1)]]) {
    return float4(uniforms.edgeColor.rgb * uniforms.staleDim, uniforms.edgeColor.a);
}

// Line pass for the world-axis overlay: attribute 1 carries RGB instead of a
// normal.
struct LineOut {
    float4 clip [[position]];
    float3 color;
};

vertex LineOut scadrettoLineVertex(MeshVertex in [[stage_in]],
                                   constant ViewportUniforms &uniforms [[buffer(1)]]) {
    LineOut out;
    out.clip = uniforms.viewProjection * float4(in.position, 1.0);
    out.color = in.normal;
    return out;
}

fragment float4 scadrettoLineFragment(LineOut in [[stage_in]],
                                      constant ViewportUniforms &uniforms [[buffer(1)]]) {
    return float4(in.color * uniforms.staleDim, 1.0);
}

// Knockouts: subtracted operands lifted out of the part as smoked mint glass. Each draw places
// one operand's local mesh with its own model matrix (lift, proposed radius and travel already
// applied in render space), so one buffer serves every occurrence of a cutter.
struct KnockoutUniforms {
    float4x4 viewProjection;
    float4x4 model;
    float4x4 normalMatrix;  // inverse transpose of the model's upper 3x3
    float4 tint;           // rgb glass color, a = body opacity
    float4 lightDirection; // xyz toward the key light
    float4 eye;            // xyz eye in render space; w = 1 perspective, 0 orthographic
    float4 forward;        // xyz view direction for orthographic shading
    float emphasis;        // 0 passive, about 0.5 affected, 1 held or hovered
    float opacity;         // appearance fade
    float staleDim;
    float _padding;
};

struct KnockoutOut {
    float4 clip [[position]];
    float3 position;
    float3 normal [[centroid_perspective]];
};

vertex KnockoutOut scadrettoKnockoutVertex(MeshVertex in [[stage_in]],
                                           constant KnockoutUniforms &uniforms [[buffer(1)]]) {
    KnockoutOut out;
    float4 world = uniforms.model * float4(in.position, 1.0);
    out.clip = uniforms.viewProjection * world;
    out.position = world.xyz;
    out.normal = (uniforms.normalMatrix * float4(in.normal, 0.0)).xyz;
    return out;
}

fragment float4 scadrettoKnockoutFragment(KnockoutOut in [[stage_in]],
                                          uint primitive [[primitive_id]],
                                          constant KnockoutUniforms &uniforms [[buffer(1)]],
                                          const device float4 *faceNormals [[buffer(2)]]) {
    float3 face = (uniforms.normalMatrix * float4(faceNormals[primitive].xyz, 0.0)).xyz;
    float3 normal = faceNormal(face, in.normal);
    float3 toEye = uniforms.eye.w > 0.5 ? normalize(uniforms.eye.xyz - in.position)
                                        : -normalize(uniforms.forward.xyz);
    float3 light = normalize(uniforms.lightDirection.xyz);
    float facing = clamp(abs(dot(normal, toEye)), 0.0, 1.0);
    // Glass reads at its silhouette: the grazing edge brightens and thickens.
    float fresnel = pow(1.0 - facing, 2.6);
    float diffuse = max(dot(normal, light), 0.0);
    float specular = pow(max(dot(normal, normalize(light + toEye)), 0.0), 64.0);
    float3 body = uniforms.tint.rgb * (0.22 + 0.38 * diffuse);
    float3 edge = mix(uniforms.tint.rgb, float3(1.0), 0.6) * fresnel * (0.55 + 0.6 * uniforms.emphasis);
    float3 color = body + edge + specular * 0.7;
    float alpha = uniforms.tint.a + (0.42 + 0.3 * uniforms.emphasis) * fresnel + 0.5 * specular;
    return float4(color * uniforms.staleDim, clamp(alpha, 0.0, 0.95) * uniforms.opacity);
}

// A knockout's soft contact shadow on the stock. Attribute 1 carries x = radius fraction from the
// center (0) to the outer edge (1), y = darkness, z = fraction where the fade begins.
fragment float4 scadrettoShadowFragment(LineOut in [[stage_in]],
                                        constant ViewportUniforms &uniforms [[buffer(1)]]) {
    float t = in.color.x;
    float alpha = in.color.y * (1.0 - smoothstep(in.color.z, 1.0, t));
    return float4(0.02, 0.03, 0.04, alpha);
}
