import XCTest
@testable import SecretSniff

/// References to values kept elsewhere, and the values written inside or next to them.
final class ReferencesTests: XCTestCase {
    private func shown(_ text: String, _ file: String, language: String? = nil, form: TextMasking.Form = .preview) -> String {
        TextMasking.mask(text, fileName: file, languageID: language, form: form)?.text ?? text
    }

    /// `FAKE…` may not be seen, whatever ends the lines.
    private func assertHidden(_ text: String, _ file: String, language: String? = nil, line: UInt = #line) {
        for ending in ["\n", "\r\n", "\r"] {
            for form in [TextMasking.Form.preview, .thumbnail, .strict] {
                let out = shown(text.replacingOccurrences(of: "\n", with: ending), file, language: language, form: form)
                XCTAssertFalse(out.contains("FAKE"), "\(file): \(out)", line: line)
            }
        }
    }

    private func assertShown(_ text: String, _ file: String, language: String? = nil, line: UInt = #line) {
        XCTAssertEqual(shown(text, file, language: language), text, line: line)
    }

    func testDefaultsInConfigFiles() {
        for value in ["${DB_PASS:-FAKE1}", "${DB_PASS-FAKE1}", "${DB_PASS:=FAKE1}", "${db.pass:FAKE1}", "${DB_PASS:FAKE1}", "${app.db-pass:FAKE1}",
                      "${A:-${B:-FAKE1}}", "${X}FAKE1", "FAKE1${X}", "${X:-FAKE1}${Y}", "$FAKE1a", "$A!FAKE1", "$$FAKE1x"] {
            assertHidden("db:\n  password: \(value)\n  port: 1\n", "a.yaml")
            assertHidden("db:\n  password: \"\(value)\"\n", "a.yaml")
            assertHidden("{\"password\": \"\(value)\"}\n", "a.json")
            assertHidden("[db]\npassword = \(value)\n", "a.ini")
            assertHidden("[db]\npassword = \"\(value)\"\n", "a.toml")
        }
        // The name inside the reference is the secret's.
        for text in ["a: ${DB_PASSWORD:-FAKE1}\n", "a:\n  - ${DB_PASSWORD:-FAKE1}\n", "url: jdbc:x?p=${DB_PASSWORD:FAKE1}\n", "environment:\n  - X=${API_TOKEN-FAKE1}\n"] {
            assertHidden(text, "docker-compose.yml")
        }
        assertHidden("X=1\nA=${DB_PASSWORD:-FAKE1}\n: \"${API_TOKEN:=FAKE2}\"\n", "a.sh")
        assertHidden("@Value(\"${app.jwt.secret:FAKE1}\")\nprivate String x;\n", "A.java", language: "java")
        assertHidden("app.x=${db.password:FAKE1}\n", "a.properties")
        XCTAssertEqual(shown("password: ${DB_PASS:-FAKE1}\n", "a.yaml"), "password: ${DB_PASS:-\(CredentialMasking.mask)}\n")
    }

    func testTemplateDefaults() {
        for value in ["{{ default \"FAKE1\" .Values.x }}", "{{ .Values.x | default \"FAKE1\" | quote }}", "{{ x | default('FAKE1') }}", "{{ \"FAKE1\" | b64enc }}",
                      "{{- default `FAKE1` .Values.x -}}", "${{ secrets.X || 'FAKE1' }}", "{{ .Values.a }}FAKE1",
                      "${encode('FAKE1')}"] {
            assertHidden("db:\n  password: \(value)\n", "a.yaml")
        }
        assertHidden("a: {{ .Values.db.password | default \"FAKE1\" }}\n", "a.yaml")
        assertHidden("{\"password\": \"{{ default \\\"FAKE1\\\" .x }}\"}\n", "a.json")
    }

    func testReferencesStay() {
        for value in ["${DB_PASS}", "${DB_PASS:-}", "${DB_PASS:?is not set}", "${DB_PASS:-${OTHER}}", "${DB_PASS:-changeme}", "$DB_PASS", "$$DB_PASS", "$(DB_PASS)", "$(cat /run/x)",
                      "${env:DB_PASS}", "${file(./x.yml):pw}", "${ssm:/a/b}", "${self:custom.x}", "${A}${B}", "${A}:${B}", "{{ .Values.x }}", "{{ .Values.x | default \"\" | quote }}",
                      "{{ required \"The password is missing\" .Values.x }}", "{{ lookup('env', 'X') }}", "${{ secrets.X }}", "%DB_PASS%", "%env(DB_PASS)%", "<your password>",
                      "{{ if .a }}{{ .b }}{{ else }}{{ .c }}{{ end }}", "*****",
                      "{{ playbook_dir }}/../conf/password.sh", "${HOME}/.ssh/id_x", "{% if x %}"] {
            assertShown("db:\n  password: '\(value.replacingOccurrences(of: "'", with: "''"))'\n", "a.yaml")
        }
        assertShown("a: ${IMAGE_TAG:-latest}\nb: {{ .Values.tag | default \"1.27\" }}\nc: ${server.port:8080}\nd: ${KEY_FILE:-/etc/x.pem}\n", "a.yaml")
        assertShown("A=${TOKEN:0:4}\nTOKEN=${TOKEN}\nTOKEN=${TOKEN:-}\nB=${#TOKEN}\nD=${API_KEY: -4}\nE=${TOKEN:offset}\nC=${TOKEN%%.*}\nPASSWORD=${PASSWORD:-$DEFAULT}\n", "a.sh")
        assertShown("const a = `${token}-${tokens - 1}-${ok ? token : 'none'}`\n", "a.js", language: "javascript")
    }

    func testRedis() {
        assertHidden("port 6379\nrequirepass FAKE1\nmasterauth \"FAKE2\"\nsentinel auth-pass mymaster FAKE3\n# requirepass FAKE4\n", "redis.conf")
        assertHidden("redis-cli -h db -a FAKE1 ping\n", "a.sh")
        assertHidden("services:\n  redis:\n    command: redis-server --requirepass FAKE1\n    healthcheck:\n      test: [\"CMD\", \"redis-cli\", \"-a\", \"FAKE2\", \"ping\"]\n", "docker-compose.yml")
        assertHidden("services:\n  redis:\n    healthcheck:\n      test: redis-cli -a FAKE2 ping\n", "docker-compose.yml")
        assertHidden("command:\n  - redis-cli\n  - -a\n  - FAKE1\n", "a.yaml")
        assertShown("port 6379\n# requirepass is the option for a password\nmasterauth ${REDIS_PASS}\nsentinel monitor mymaster 127.0.0.1 6379 2\n", "redis.conf")
        assertHidden("requirepass\tFAKE1\nsentinel sentinel-pass FAKE2\n", "redis.conf")
        assertShown("masterauth kullanılmaz\nrequirepass explained\n", "a.txt")
        assertShown("redis-cli -a \"$REDIS_PASSWORD\" ping\n", "a.sh")
        assertShown("test: [\"CMD\", \"ls\", \"-a\", \"/data\"]\n", "a.yaml")
    }

    func testTerraform() {
        assertHidden("variable \"db_password\" {\n  type        = string\n  description = \"The one of {x}\"\n  default     = \"FAKE1\"\n}\n", "a.tf", language: "hcl")
        assertHidden("variable \"db_password\" { default = \"FAKE1\" }\noutput \"api_token\" {\n  value = \"FAKE2\"\n}\n", "a.tf", language: "hcl")
        assertHidden("resource \"x\" \"y\" {\n  password = <<EOF\nFAKE1\n  FAKE2\nEOF\n  port = 1\n}\nvariable \"api_token\" {\n  default = <<-EOT\n    FAKE3\n  EOT\n}\n", "a.tf", language: "hcl")
        assertHidden("environment = { PORT = \"1\", DB_PASSWORD = \"FAKE1\", \"API_TOKEN\" = \"FAKE2\" }\ntags = {\n  \"DB_PASSWORD\" = \"FAKE3\"\n}\n", "a.tf", language: "hcl")
        assertHidden("environment = [{ name = \"DB_PASSWORD\", value = \"FAKE1\" }]\nset {\n  name  = \"auth.password\"\n  value = \"FAKE2\"\n}\n", "a.tf", language: "hcl")
        assertShown("env = [{ name = \"PORT\", value = \"80\" }]\nset {\n  name  = \"auth.password\"\n  value = var.x\n}\nset {\n  name  = \"image.tag\"\n  value = \"1.2\"\n}\n", "a.tf", language: "hcl")
        let rest = "variable \"region\" {\n  default = \"eu-west-1\"\n}\nvariable \"db_password\" {\n  type      = string\n  sensitive = true\n  default   = null\n}\nvariable \"size\" {\n  default = \"small\"\n}\noutput \"db_password\" {\n  value = var.db_password\n}\n"
        assertShown(rest, "a.tf", language: "hcl")
        assertHidden("{\"outputs\": {\"db\": {\"value\": \"FAKE1\", \"type\": \"string\", \"sensitive\": true}}, \"resources\": [{\"type\": \"random_password\", \"name\": \"db\", \"instances\": [{\"attributes\": {\"length\": 16, \"result\": \"FAKE2\", \"bcrypt_hash\": \"FAKE3\"}}]}]}\n", "state.json")
        assertShown("{\"outputs\": {\"db\": {\"value\": \"db.internal\", \"sensitive\": false}}, \"tests\": [{\"type\": \"unit\", \"result\": \"passed\"}]}\n", "state.json")
        // A schema whose shape is marked as sensitive.
        assertShown("{\"shapes\": {\"Map\": {\"type\": \"map\", \"value\": {\"shape\": \"String\"}, \"sensitive\": true}}}\n", "service.json")
    }

    func testOtherForms() {
        assertHidden("CREATE LOGIN app WITH PASSWORD = N'FAKE1';\nALTER ROLE app WITH PASSWORD\n'FAKE2';\n", "a.sql", language: "sql")
        assertHidden("ALTER USER app WITH PASSWORD\n    'FAKE1';\nALTER USER app PASSWORD E'FAKE2';\n", "a.sql", language: "sql")
        assertHidden("\u{FEFF}kind: Secret\ndata:\n  user: FAKE1\n", "a.yaml")
        assertHidden("users:\n- user:\n    client-key-data: FAKE1\n", "a.yaml")
        assertHidden("ds.setPassword(\"FAKE1\");\nds.setApiKey('FAKE2');\n", "A.java", language: "java")
        assertHidden("const t = process.env.API_TOKEN || 'FAKE1'\nconst u = env.DB_PASSWORD ?? \"FAKE2\"\nconst v = process.env[\"API_TOKEN\"] || 'FAKE3'\nconst w = env.API_SECRET! || 'FAKE4'\n", "a.js", language: "javascript")
        assertShown("ui.setPasswordLabel(\"Password\");\nui.setToken(token);\nconst a = isToken || 'none'\nconst b = props.password || 'Password'\nconst c = tokens || \"a\"\n", "a.js", language: "javascript")
        assertHidden("password = (\"FAKE1\"\n            \"FAKE2\")\n", "a.py", language: "python")
        assertHidden("<?php\n$password = <<<EOT\nFAKE1\nEOT;\n$x = 1;\n", "a.php", language: "php")
        assertHidden("db_password = <<~EOS\n  FAKE1\nEOS\n", "a.rb", language: "ruby")
        XCTAssertTrue(shown("password = <<~EOS\n  FAKE1\nEOS\nport = 5432\n", "a.rb", language: "ruby").contains("port = 5432"))
    }

    /// Long, unclosed and nested references end in time and never crash.
    func testHostileReferences() {
        for piece in ["${", "${token:-", "{{", "{{ default \"", "$(", "${a:-${b", "variable \"db_password\" {", "password = <<A\n", "redis-cli -a ", "name = \"password\", value = \"", "}}", "${token:-x}", "$$", "$",
                      "{% ", "%", "password: ${a:-{{ default \"", "{\"sensitive\":"] {
            let text = String(repeating: piece, count: 200_000 / piece.utf8.count)
            for file in ["a.yaml", "a.sh", "a.json", "a.tf"] {
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = TextMasking.mask("password: \(text)", fileName: file)
                _ = TextMasking.mask(text, fileName: file)
                XCTAssertLessThan(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9, 4, "\(piece) \(file)")
            }
        }
    }
}
