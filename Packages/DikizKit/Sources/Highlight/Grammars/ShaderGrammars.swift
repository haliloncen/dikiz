import SwiftHighlight

/// Godot shading language, GLSL, HLSL, Metal Shading Language and WGSL.
enum ShaderGrammars {
    static let preprocessor: [Rule] = [
        .match(#"^[ \t]*(#[ \t]*include)[ \t]*(<[^>]*>|"[^"]*")"#, captures: [1: .preprocessor, 2: .string]),
        .match(#"^[ \t]*#[ \t]*[A-Za-z_]\w*"#, .preprocessor),
    ]

    static let glslTypes: [String] = {
        var t = ["void", "bool", "int", "uint", "float", "double", "atomic_uint"]
        for p in ["", "i", "u", "b", "d"] { for n in 2...4 { t.append("\(p)vec\(n)") } }
        for p in ["", "d"] {
            for n in 2...4 { t.append("\(p)mat\(n)"); for m in 2...4 { t.append("\(p)mat\(n)x\(m)") } }
        }
        for p in ["", "i", "u"] {
            for s in ["sampler1D", "sampler2D", "sampler3D", "samplerCube", "sampler2DRect", "sampler1DArray",
                      "sampler2DArray", "samplerCubeArray", "samplerBuffer", "sampler2DMS", "sampler2DMSArray",
                      "image1D", "image2D", "image3D", "imageCube", "image2DArray", "imageBuffer", "texture2D",
                      "texture3D", "textureCube", "texture2DArray"] {
                t.append(p + s)
            }
        }
        t += ["sampler1DShadow", "sampler2DShadow", "samplerCubeShadow", "sampler2DArrayShadow", "sampler", "samplerShadow"]
        return t
    }()

    static let glslQualifiers = ["uniform", "varying", "attribute", "in", "out", "inout", "layout", "const", "precision",
                                 "highp", "mediump", "lowp", "flat", "smooth", "noperspective", "centroid", "sample",
                                 "patch", "invariant", "precise", "buffer", "shared", "coherent", "volatile",
                                 "restrict", "readonly", "writeonly", "subroutine", "struct"]
    static let control = ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue",
                          "return", "discard"]

    static let glsl = GK.make(GK.Spec(
        name: "GLSL", id: "glsl", aliases: ["glslang", "vert", "frag", "comp", "geom", "tesc", "tese"],
        extensions: ["glsl", "vert", "frag", "vs", "fsh", "vsh", "comp", "geom", "tesc", "tese", "rgen", "rchit", "rmiss"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#),
        control: control, declarations: glslQualifiers,
        constants: ["true", "false"], types: glslTypes,
        preRules: preprocessor + [.match(#"\bgl_[A-Za-z]\w*"#, .variableBuiltin)]
    ))

    static let gdshader = GK.make(GK.Spec(
        name: "Godot Shader", id: "gdshader", aliases: ["godot-shader", "gdshaderinc"],
        extensions: ["gdshader", "gdshaderinc", "shader"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#),
        control: control,
        declarations: glslQualifiers + ["shader_type", "render_mode", "group_uniforms", "global", "instance",
                                        "varying", "stencil_mode"],
        constants: ["true", "false", "PI", "TAU", "E"],
        types: glslTypes,
        preRules: preprocessor + [
            .match(#"\b(?:source_color|hint_range|hint_normal|hint_default_white|hint_default_black|hint_default_transparent|hint_anisotropy|hint_roughness_[a-z]+|hint_screen_texture|hint_depth_texture|hint_normal_roughness_texture|filter_[a-z_]+|repeat_(?:enable|disable)|instance_index)\b"#,
                   .attribute),
            .match(#"\b(?:VERTEX|NORMAL|TANGENT|BINORMAL|UV2?|COLOR|ALBEDO|ALPHA(?:_SCISSOR_THRESHOLD)?|METALLIC|ROUGHNESS|SPECULAR|EMISSION|NORMAL_MAP(?:_DEPTH)?|RIM(?:_TINT)?|CLEARCOAT(?:_ROUGHNESS)?|AO(?:_LIGHT_AFFECT)?|TIME|FRAGCOORD|SCREEN_UV|SCREEN_PIXEL_SIZE|TEXTURE(?:_PIXEL_SIZE)?|POINT_SIZE|POINT_COORD|MODEL_MATRIX|VIEW_MATRIX|PROJECTION_MATRIX|INV_VIEW_MATRIX|MODELVIEW_MATRIX|INSTANCE_ID|VERTEX_ID|LIGHT(?:_COLOR|_ENERGY)?|ATTENUATION|DIFFUSE_LIGHT|SPECULAR_LIGHT|VIEW|DEPTH|SKY_COORDS|EYEDIR|POSITION|CUSTOM\d?|INDEX|ACTIVE|RESTART|LIFETIME|DELTA|NUMBER|TRANSFORM|VELOCITY|MASS)\b"#,
                   .variableBuiltin),
            .match(#"\b(vertex|fragment|light|start|process|sky|fog)(?=[ \t]*\()"#, .function),
        ]
    ))

    static let hlslTypes: [String] = {
        var t = ["void", "bool", "int", "uint", "dword", "half", "float", "double", "min16float", "min10float",
                 "min16int", "min12int", "min16uint", "string", "vector", "matrix"]
        for b in ["bool", "int", "uint", "half", "float", "double", "min16float", "min16int", "min16uint"] {
            for n in 1...4 { t.append("\(b)\(n)"); for m in 1...4 { t.append("\(b)\(n)x\(m)") } }
        }
        t += ["Texture1D", "Texture2D", "Texture3D", "TextureCube", "Texture2DArray", "Texture2DMS", "TextureCubeArray",
              "RWTexture2D", "RWTexture3D", "Buffer", "RWBuffer", "StructuredBuffer", "RWStructuredBuffer",
              "ByteAddressBuffer", "RWByteAddressBuffer", "AppendStructuredBuffer", "ConsumeStructuredBuffer",
              "SamplerState", "SamplerComparisonState", "ConstantBuffer", "RaytracingAccelerationStructure"]
        return t
    }()

    static let hlsl = GK.make(GK.Spec(
        name: "HLSL", id: "hlsl", aliases: ["fx", "cginc"], extensions: ["hlsl", "hlsli", "fx", "fxh", "cginc", "compute"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#),
        control: control + ["clip"],
        declarations: ["struct", "cbuffer", "tbuffer", "typedef", "class", "interface", "namespace", "technique",
                       "technique11", "pass", "register", "packoffset"],
        modifiers: ["static", "const", "uniform", "extern", "volatile", "inline", "in", "out", "inout", "groupshared",
                    "nointerpolation", "linear", "centroid", "noperspective", "sample", "precise", "row_major",
                    "column_major", "shared", "globallycoherent"],
        constants: ["true", "false", "NULL"], types: hlslTypes,
        preRules: preprocessor + [
            .match(#"(?<=:)[ \t]*(SV_[A-Za-z]+\d*|[A-Z]+\d*)\b"#, captures: [1: .attribute]),
            .match(#"\[[ \t]*(?:numthreads|unroll|loop|branch|flatten|earlydepthstencil|domain|maxvertexcount|outputtopology|shader)\b[^\]]*\]"#, .attribute),
        ]
    ))

    static let metal = GK.make(GK.Spec(
        name: "Metal", id: "metal", aliases: ["msl", "metal-shading-language"], extensions: ["metal"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), charLiteral: true,
        control: control,
        declarations: ["struct", "class", "enum", "union", "typedef", "using", "namespace", "template", "typename",
                       "kernel", "vertex", "fragment", "visible", "intersection", "object", "mesh"],
        modifiers: ["device", "constant", "thread", "threadgroup", "threadgroup_imageblock", "ray_data", "object_data",
                    "static", "const", "constexpr", "inline", "volatile", "explicit", "extern"],
        operators: ["sizeof", "alignof", "static_cast", "reinterpret_cast", "as_type"],
        constants: ["true", "false", "nullptr"],
        types: {
            var t = ["void", "bool", "char", "uchar", "short", "ushort", "int", "uint", "long", "ulong", "half", "float",
                     "double", "size_t", "ptrdiff_t", "sampler", "atomic_int", "atomic_uint", "atomic_bool"]
            for b in ["bool", "char", "uchar", "short", "ushort", "int", "uint", "half", "float", "long", "ulong"] {
                for n in 2...4 { t.append("\(b)\(n)"); t.append("packed_\(b)\(n)") }
            }
            for b in ["half", "float"] { for n in 2...4 { for m in 2...4 { t.append("\(b)\(n)x\(m)") } } }
            t += ["texture1d", "texture2d", "texture3d", "texturecube", "texture2d_array", "texture2d_ms",
                  "depth2d", "depthcube", "depth2d_array", "texture_buffer", "array", "vec", "matrix"]
            return t
        }(),
        preRules: preprocessor + [.match(#"\[\[[^\]]*\]\]"#, .attribute)]
    ))

    static let wgsl = GK.make(GK.Spec(
        name: "WGSL", id: "wgsl", aliases: ["webgpu-shading-language"], extensions: ["wgsl"],
        lineComment: ["//"], block: (#"/\*"#, #"\*/"#), nestedBlock: true, doubleQuote: false,
        control: ["if", "else", "for", "while", "loop", "switch", "case", "default", "break", "continue", "continuing",
                  "return", "discard", "break_if"],
        declarations: ["fn", "let", "var", "const", "override", "struct", "alias", "enable", "requires", "diagnostic",
                       "const_assert"],
        modifiers: ["function", "private", "workgroup", "uniform", "storage", "read", "write", "read_write"],
        constants: ["true", "false"],
        types: {
            var t = ["bool", "i32", "u32", "f32", "f16", "vec2", "vec3", "vec4", "mat2x2", "mat2x3", "mat2x4", "mat3x2",
                     "mat3x3", "mat3x4", "mat4x2", "mat4x3", "mat4x4", "array", "atomic", "ptr", "sampler",
                     "sampler_comparison", "texture_1d", "texture_2d", "texture_2d_array", "texture_3d", "texture_cube",
                     "texture_cube_array", "texture_multisampled_2d", "texture_depth_2d", "texture_depth_cube",
                     "texture_storage_2d", "texture_external"]
            for n in 2...4 { for s in ["i", "u", "f", "h"] { t.append("vec\(n)\(s)") } }
            for n in 2...4 { for m in 2...4 { t.append("mat\(n)x\(m)f"); t.append("mat\(n)x\(m)h") } }
            return t
        }(),
        preRules: [
            .match(#"@[A-Za-z_]\w*"#, .attribute),
            .match(#"\b(fn)[ \t]+([A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .function]),
            .match(#"->"#, .operator),
        ]
    ))
}
