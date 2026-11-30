// Scadretto viewport shaders.
//
// Compiled into the app's .metallib at build time; the ScadrettoViewport
// package looks the entry points up by name in the supplied MTLLibrary and
// never compiles source at runtime (plan/04-macOS-Editor.md). Entry point
// names must match ScadrettoViewport's `ViewportShader` constants.
//
// Vertex layout (buffer 0, stride 24): float3 position in render space,
// float3 normal-or-color. Uniform block (buffer 1): `ViewportUniforms`,
// shared verbatim with the Swift side. Every pipeline renders into the
// view's multisampled targets; the background pass needs no vertex buffer.

#include <metal_stdlib>
using namespace metal;

struct ViewportUniforms {
    float4x4 viewProjection;
    float4 baseColor;
    float4 edgeColor;
    float4 lightDirection;   // xyz = direction toward the key light, render space
    float4 fillDirection;    // xyz = direction toward the softer fill light
    float4 viewer;           // perspective: eye in render space, w = 1; orthographic: direction toward it, w = 0
    float4 backgroundTop;    // gradient color at the top of the view
    float4 backgroundBottom; // gradient color at the bottom of the view
    float staleDim;          // 1 normal, <1 dims a scene superseded by a pending evaluation
    float3 _padding;
};

struct MeshVertex {
    float3 position [[attribute(0)]];
    float3 normal [[attribute(1)]];
};

struct MeshOut {
    float4 clip [[position]];
    float3 position;
    float3 normal;
};

vertex MeshOut scadrettoVertex(MeshVertex in [[stage_in]],
                               constant ViewportUniforms &uniforms [[buffer(1)]]) {
    MeshOut out;
    out.clip = uniforms.viewProjection * float4(in.position, 1.0);
    out.position = in.position;
    out.normal = in.normal;
    return out;
}

fragment float4 scadrettoFragment(MeshOut in [[stage_in]], bool frontFacing [[front_facing]],
                                  constant ViewportUniforms &uniforms [[buffer(1)]]) {
    // Shade each CAD face with its geometric normal. The screen derivatives
    // give the plane exactly even where multisampling shades a partly covered
    // pixel outside its triangle; extrapolated vertex normals do not, so they
    // no longer choose the side. Turn the normal toward the viewer, then away
    // again on a back face: every mesh is wound counterclockwise outward.
    float3 view = uniforms.viewer.w > 0.5 ? normalize(uniforms.viewer.xyz - in.position)
                                          : normalize(uniforms.viewer.xyz);
    float3 face = cross(dfdx(in.position), dfdy(in.position));
    float3 normal = dot(face, face) > 1e-16 ? normalize(face) : normalize(in.normal);
    if (dot(normal, view) < 0.0) normal = -normal;
    if (!frontFacing) normal = -normal;
    // Key and fill lights travel with the camera, as upstream OpenSCAD's do,
    // so every face turned toward the viewer reads at any orbit.
    float3 key = normalize(uniforms.lightDirection.xyz);
    float3 fill = normalize(uniforms.fillDirection.xyz);
    float keyDiffuse = max(dot(normal, key), 0.0);
    float fillDiffuse = max(dot(normal, fill), 0.0);
    // Hemisphere ambient keyed to the Z-up world: sky above, ground below,
    // so the model's up direction stays legible.
    float sky = 0.5 + 0.5 * normal.z;
    float ambient = mix(0.22, 0.36, sky);
    // A restrained highlight and rim separate planar faces and the
    // silhouette from the background without turning the part glossy.
    float3 halfway = normalize(key + view);
    float specular = keyDiffuse > 0.0 ? 0.20 * pow(max(dot(normal, halfway), 0.0), 48.0) : 0.0;
    float rim = 0.10 * pow(1.0 - max(dot(normal, view), 0.0), 3.0);
    float3 color = uniforms.baseColor.rgb * (ambient + 0.58 * keyDiffuse + 0.20 * fillDiffuse)
        + specular + rim;
    return float4(color * uniforms.staleDim, uniforms.baseColor.a);
}

// Flat dark triangles for the Show Edges wireframe pass, drawn with
// triangleFillMode = lines over the depth-biased fill.
fragment float4 scadrettoEdgeFragment(MeshOut in [[stage_in]],
                                      constant ViewportUniforms &uniforms [[buffer(1)]]) {
    return float4(uniforms.edgeColor.rgb * uniforms.staleDim, uniforms.edgeColor.a);
}

// Full-screen background: one oversized triangle generated from the vertex
// index, shaded as a vertical gradient with a soft vignette. Drawn first,
// without depth writes, so the cleared depth still belongs to the model.
struct BackgroundOut {
    float4 clip [[position]];
    float2 uv;
};

vertex BackgroundOut scadrettoBackgroundVertex(uint vertexID [[vertex_id]]) {
    float2 uv = float2((vertexID << 1) & 2, vertexID & 2);
    BackgroundOut out;
    out.clip = float4(uv * 2.0 - 1.0, 0.5, 1.0);
    out.uv = uv;
    return out;
}

fragment float4 scadrettoBackgroundFragment(BackgroundOut in [[stage_in]],
                                            constant ViewportUniforms &uniforms [[buffer(1)]]) {
    float3 color = mix(uniforms.backgroundBottom.rgb, uniforms.backgroundTop.rgb, saturate(in.uv.y));
    float2 offset = in.uv - 0.5;
    float vignette = 1.0 - 0.22 * smoothstep(0.25, 0.75, dot(offset, offset) * 2.0);
    return float4(color * vignette, 1.0);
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
