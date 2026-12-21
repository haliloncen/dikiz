import SwiftHighlight

/// GDScript and Godot's text resource format (.tscn/.tres/.godot/.import/.gdextension/.uid).
enum GodotGrammars {
    static let builtinTypes = [
        "bool", "int", "float", "String", "StringName", "NodePath", "Vector2", "Vector2i", "Vector3", "Vector3i",
        "Vector4", "Vector4i", "Rect2", "Rect2i", "Transform2D", "Transform3D", "Plane", "Quaternion", "AABB", "Basis",
        "Projection", "Color", "RID", "Object", "Callable", "Signal", "Dictionary", "Array", "PackedByteArray",
        "PackedInt32Array", "PackedInt64Array", "PackedFloat32Array", "PackedFloat64Array", "PackedStringArray",
        "PackedVector2Array", "PackedVector3Array", "PackedVector4Array", "PackedColorArray", "Variant", "void",
    ]

    static let gdscript = GK.make(GK.Spec(
        name: "GDScript", id: "gdscript", aliases: ["gd", "godot-script"], extensions: ["gd"],
        lineComment: ["##", "#"],
        doubleQuote: true, singleQuoteString: true, tripleQuotes: true,
        control: ["if", "elif", "else", "for", "while", "match", "when", "break", "continue", "pass", "return",
                  "await", "yield", "breakpoint"],
        declarations: ["func", "class", "class_name", "extends", "var", "const", "enum", "signal", "static"],
        modifiers: ["onready", "export", "tool", "setget", "remote", "master", "puppet", "remotesync", "mastersync",
                    "puppetsync"],
        operators: ["and", "or", "not", "in", "is", "as"],
        constants: ["true", "false", "null", "self", "super", "PI", "TAU", "INF", "NAN"],
        types: builtinTypes,
        builtins: ["preload", "load", "print", "prints", "printt", "print_debug", "push_error", "push_warning",
                   "assert", "len", "range", "str", "typeof", "is_instance_valid", "get_node", "emit_signal",
                   "instance_from_id", "weakref", "char", "convert"],
        preRules: [
            .match(#"@[A-Za-z_]\w*"#, .attribute),
            .match(#"\$"(?:[^"\\]|\\.)*"|\$[A-Za-z_][\w/]*"#, .variable),     // $Node, $"Path/To"
            .match(#"%[A-Za-z_]\w*"#, .variable),                                // %UniqueName
            .match(#"[&^]"(?:[^"\\]|\\.)*""#, .stringSpecial),                  // &"StringName", ^"NodePath"
            .match(#"r"[^"]*"|r'[^']*'"#, .string),
            .match(#"\b(func)[ \t]+([A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .function]),
            .match(#"\b(class_name|extends|class)[ \t]+([A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .type]),
            .match(#"\b(signal)[ \t]+([A-Za-z_]\w*)"#, captures: [1: .keywordDeclaration, 2: .function]),
            .match(#"->"#, .operator),
        ]
    ))

    /// Values shared by section headers and key = value lines.
    static let valueRules: [Rule] = [
        .match(#"&"(?:[^"\\]|\\.)*""#, .stringSpecial),
        .match(#"\^"(?:[^"\\]|\\.)*""#, .stringSpecial),
        .push("\"", "string"),
        .match(#"\b(ExtResource|SubResource|Resource)(?=\()"#, .functionBuiltin),
        .match(#"\b[A-Z][A-Za-z0-9]*(?=\()"#, .type),
        .match(#"\buid://[A-Za-z0-9]+"#, .constantOther),
        .match(#"(?<![\w.])[-+]?(?:\d+\.?\d*(?:e[-+]?\d+)?|\.\d+|inf|nan)(?![\w.])"#, .number),
        .words(["true", "false", "null"], .constant),
    ]

    static let resource = Grammar(
        name: "Godot Resource", id: "godot-resource",
        aliases: ["tscn", "tres", "godot", "gdresource", "escn"],
        fileExtensions: ["tscn", "tres", "escn", "godot", "import", "gdextension", "uid", "remap", "gdnlib", "gdns"],
        fileNames: ["project.godot", "export_presets.cfg", "override.cfg"],
        states: [
            "root": GrammarState(rules: [
                .match(#"^[ \t]*[;#].*"#, .commentLine),
                .push(#"^(\[)([A-Za-z_][\w./-]*)"#, "section", captures: [1: .punctuation, 2: .tag]),
                .match(#"^[ \t]*([A-Za-z_][\w./:-]*(?:/[\w./:-]+)*)[ \t]*(=)"#, captures: [1: .key, 2: .operator]),
                .match(#"^uid://[A-Za-z0-9]+"#, .constantOther),
            ] + valueRules),
            "section": GrammarState(rules: [
                .pop(#"\]"#, scope: .punctuation),
                .match(#"([A-Za-z_][\w]*)(=)"#, captures: [1: .tagAttribute, 2: .operator]),
            ] + valueRules),
            "string": GrammarState(scope: .string, rules: [.match(#"\\."#, .escape), .pop("\"")]),
        ]
    )
}
