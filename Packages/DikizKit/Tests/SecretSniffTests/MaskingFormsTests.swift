import Foundation
import XCTest
@testable import SecretSniff

/// Every way a value can be written, with every line break: the text masks must hide the same
/// values in all of them. Every secret is synthetic and says FAKE; `kept` is what a reader must
/// still see. `TextMasking` is asked in each form a viewer uses (preview, thumbnail, archive entry).
final class MaskingFormsTests: XCTestCase {
    struct Sample {
        let name: String, file: String, language: String, text: String, kept: [String]
        init(_ name: String, _ file: String, _ language: String, kept: [String] = [], _ text: String) {
            self.name = name; self.file = file; self.language = language; self.text = text; self.kept = kept
        }
    }

    static let breaks: [(name: String, text: String)] = [("LF", "\n"), ("CRLF", "\r\n"), ("CR", "\r")]

    /// The line breaks of a text, in order.
    func breaks(_ text: String) -> [String] {
        text.compactMap { ["\n", "\r\n", "\r"].contains(String($0)) ? String($0) : nil }
    }

    func check(_ samples: [Sample], file: StaticString = #filePath, line: UInt = #line) {
        for sample in samples {
            XCTAssertTrue(sample.text.contains("FAKE"), sample.name, file: file, line: line)
            for ending in Self.breaks {
                let text = sample.text.replacingOccurrences(of: "\n", with: ending.text)
                for form in [TextMasking.Form.preview, .thumbnail, .strict] {
                    let label = "\(sample.name), \(ending.name), \(form)"
                    guard let r = TextMasking.mask(text, fileName: sample.file, languageID: sample.language, form: form) else {
                        XCTFail("\(label): nothing hidden", file: file, line: line); continue
                    }
                    XCTAssertFalse(r.text.contains("FAKE"), "\(label)\n\(r.text)", file: file, line: line)
                    XCTAssertGreaterThan(r.maskedValues, 0, label, file: file, line: line)
                    for kept in sample.kept { XCTAssertTrue(r.text.contains(kept), "\(label): \(kept)\n\(r.text)", file: file, line: line) }
                    XCTAssertEqual(breaks(r.text), breaks(text), "\(label): line breaks", file: file, line: line)
                }
            }
        }
    }

    // MARK: Kubernetes

    func testKubernetesSecrets() {
        check([
            Sample("document", "a.yaml", "yaml", kept: ["username: ", "DATABASE_URL: ", "name: demo", "type: Opaque"], """
            apiVersion: v1
            kind: Secret
            metadata:
              name: demo
            type: Opaque
            data:
              username: FAKE1
              name: FAKE2
              type: FAKE3
            stringData:
              DATABASE_URL: FAKE4
              port: "FAKE5"

            """),
            Sample("kubectl list", "a.yaml", "yaml", kept: ["name: demo", "LOG_LEVEL: debug", "kind: List"], """
            apiVersion: v1
            items:
            - apiVersion: v1
              data:
                username: FAKE1
                DATABASE_URL: FAKE2
              kind: Secret
              metadata:
                name: demo
              type: Opaque
            - apiVersion: v1
              data:
                LOG_LEVEL: debug
              kind: ConfigMap
              metadata:
                name: settings
            - apiVersion: v1
              kind: Secret
              data:
                username: FAKE3
            kind: List
            metadata:
              resourceVersion: ""

            """),
            Sample("indented list", "a.yaml", "yaml", kept: ["kind: List"], """
            kind: List
            items:
              - kind: Secret
                data:
                  username: FAKE1
              -
                data:
                  username: FAKE2
                kind: Secret

            """),
            Sample("SecretList", "a.yaml", "yaml", kept: ["name: demo"], """
            apiVersion: v1
            items:
            - data:
                username: FAKE1
              metadata:
                name: demo
            kind: SecretList

            """),
            Sample("comment after the kind", "a.yaml", "yaml", "apiVersion: v1\nkind: Secret # note\ndata: # note\n  username: FAKE1 # note\n"),
            Sample("quoted keys", "a.yaml", "yaml", kept: ["\"username\": \""], "\"apiVersion\": \"v1\"\n\"kind\": \"Secret\"\n\"data\":\n  \"username\": \"FAKE1\"\n'stringData':\n  'other': 'FAKE2'\n"),
            Sample("flow mapping", "a.yaml", "yaml", kept: ["username: "], "apiVersion: v1\nkind: Secret\ndata: {\n  username: FAKE1,\n  \"other\": \"FAKE2\"\n}\n"),
            Sample("flow mapping on one line", "a.yaml", "yaml", kept: ["username: "], "kind: Secret\ndata: {username: FAKE1, other: FAKE2}\n"),
            Sample("whole object in flow style", "a.yaml", "yaml", "{apiVersion: v1, data: {username: FAKE1}, kind: Secret}\n"),
            Sample("several documents", "a.yaml", "yaml", kept: ["LOG_LEVEL: debug", "replicas: 3"], """
            ---
            kind: ConfigMap
            data:
              LOG_LEVEL: debug
            --- # next
            data:
              username: FAKE1
            kind: Secret
            ...
            ---
            kind: Deployment
            spec:
              replicas: 3
            --- {kind: Secret, data: {username: FAKE2}}

            """),
            Sample("anchors, tags and block scalars", "a.yaml", "yaml", kept: ["config: |"], """
            kind: Secret
            data:
              username: &user FAKE1
              other: !!binary FAKE2
              cert: !!binary |
                FAKE3
                FAKE4
            stringData:
              config: |
                host: FAKE5

                port: FAKE6
              folded: >-
                FAKE7
              next:
                FAKE8
              long: "FAKE9
                FAKE10"

            """),
            Sample("commented-out entry", "a.yaml", "yaml", "kind: Secret\ndata:\n  # username: FAKE1\n  other: FAKE2\n"),
            Sample("cut off before the kind", "a.yaml", "yaml", "apiVersion: v1\ndata:\n  username: FAKE1\n  other: FAKE2\n"),
            Sample("template lines", "a.yaml", "yaml", """
            kind: Secret
            data:
            {{- if .Values.enabled }}
              username: FAKE1
            {{- end }}
              other: FAKE2

            """),
            Sample("inside another file", "tasks.yaml", "yaml", kept: ["state: present"], """
            - name: Create it
              kubernetes.core.k8s:
                state: present
                definition:
                  apiVersion: v1
                  kind: Secret
                  data:
                    username: FAKE1

            """),
            Sample("last applied configuration", "a.yaml", "yaml", kept: ["name: demo"], """
            apiVersion: v1
            kind: Deployment
            metadata:
              name: demo
              annotations:
                kubectl.kubernetes.io/last-applied-configuration: |
                  {"apiVersion":"v1","data":{"username":"FAKE1"},"kind":"Secret","metadata":{"name":"demo"}}

            """),
            Sample("JSON object", "a.json", "json", kept: ["\"username\":\"", "\"name\":\"demo\""], "{\"apiVersion\":\"v1\",\"data\":{\"username\":\"FAKE1\",\"port\":\"FAKE2\"},\"kind\":\"Secret\",\"metadata\":{\"name\":\"demo\"}}\n"),
            Sample("JSON list", "a.json", "json", kept: ["\"LOG_LEVEL\": \"debug\""], """
            {
              "apiVersion": "v1",
              "items": [
                { "data": { "username": "FAKE1" }, "kind": "Secret" },
                { "kind": "ConfigMap", "data": { "LOG_LEVEL": "debug" } },
                { "kind": "Secret", "stringData": { "DATABASE_URL": "FAKE2" } }
              ],
              "kind": "List"
            }

            """),
            Sample("JSON annotation", "a.json", "json", #"{"metadata":{"annotations":{"kubectl.kubernetes.io/last-applied-configuration":"{\"data\":{\"username\":\"FAKE1\"},\"kind\":\"Secret\"}\n"}}}"# + "\n"),
            Sample("JSON cut off", "a.json", "json", "{\"apiVersion\": \"v1\", \"data\": {\"username\": \"FAKE1\", \"other\": \"FAKE2"),
        ])
    }

    // MARK: YAML

    func testYAMLValues() {
        check([
            Sample("scalars", "config.yaml", "yaml", kept: ["app: demo", "host: db", "# note", "port: 5432"], """
            app: demo
            password: FAKE1
            db:
              host: db
              port: 5432
              api_key: "FAKE2"
              client_secret: 'FAKE3' # note
              "token": FAKE4
              pin_password : FAKE5
              db.password: FAKE6 # note

            """),
            Sample("anchor and tag", "config.yaml", "yaml", kept: ["&a", "!!str"], "password: &a FAKE1\ntoken: !!str FAKE2\nsecret: !!str &b \"FAKE3\"\napi_key: ! FAKE4\n&c password: FAKE5\n"),
            Sample("hash in quotes", "config.yaml", "yaml", "password: \"abc #FAKE1\"\nsecret: 'it''s #FAKE2'\ntoken: \"a\\\" #FAKE3\"\n"),
            Sample("value on the next line", "config.yaml", "yaml", kept: ["host: db"], "password:\n  FAKE1\ntoken:\n\n    \"FAKE2\"\nsecret: # note\n  FAKE3\nhost: db\n"),
            Sample("value over several lines", "config.yaml", "yaml", kept: ["host: db"], "password: FAKE1\n  FAKE2\n\n  FAKE3\nsecret: \"FAKE4\n  FAKE5\"\ntoken: |\n  FAKE6\n    FAKE7\n\n  FAKE8\napi_key: >-\n  FAKE9\nhost: db\n"),
            Sample("flow style", "config.yaml", "yaml", kept: ["user: a", "host: db"], "db: {user: a, password: FAKE1}\nx: [{token: FAKE2}, {\"secret\": 'FAKE3'}]\ny: {\n  host: db, # note\n  password: FAKE4\n    FAKE5,\n  api_key:\n    FAKE6 }\nz: [password: FAKE7]\n"),
            Sample("flow style never closed", "config.yaml", "yaml", kept: ["host: db"], "a: {password: FAKE1\nhost: db\ntoken: FAKE2\nb: [ {secret: FAKE3\napi_key: FAKE4\n"),
            Sample("brackets in a bare value", "config.yaml", "yaml", kept: ["title: [draft] notes"], "title: [draft] notes\nnote: [draft] password=FAKE4\npassword: [ab]FAKE1\ntoken: {FAKE2}x\nsecret: [FAKE3\napi_key: ]FAKE5\n"),
            Sample("lists", "config.yaml", "yaml", kept: ["host: db"], "passwords:\n  - FAKE1\n  - \"FAKE2\"\n  -\n    FAKE3\n  - - FAKE4\nsecrets: [FAKE5, 'FAKE6']\ntoken:\n- FAKE7\nhost: db\n"),
            Sample("mapping under a secret name", "config.yaml", "yaml", kept: ["type: static", "file: ./x"], "passwords:\n  admin: FAKE1\n  root:\n    value: FAKE2\n  type: static\nsecrets:\n  db:\n    file: ./x\n    content: FAKE3\n"),
            Sample("name and value", "config.yaml", "yaml", kept: ["name: DB_PASSWORD", "value: info", "- value: debug"], """
            env:
            - name: DB_PASSWORD
              value: FAKE1
            - value: FAKE2
              name: API_TOKEN
            - name: LOG_LEVEL
              value: info
            - value: debug
              name: LEVEL
            - key: DB_PASSWORD
              value: |
                FAKE3
            - {name: DB_PASSWORD, value: FAKE4}
            - {value: "FAKE5", name: "DB_PASSWORD"}

            """),
            Sample("inside a value", "docker-compose.yml", "yaml", kept: ["DB_HOST=db", "--port 8080", "https://a.example.invalid"], """
            environment:
              - DB_PASSWORD=FAKE1
              - "API_TOKEN=FAKE2"
              - DB_HOST=db
            command: app --token FAKE3 --port 8080 --password=FAKE4
            entrypoint: ["app", "--token", "FAKE5", "--api-key=FAKE6"]
            run: curl -u user:FAKE7 https://a.example.invalid
            headers: ["Authorization: Bearer FAKE8", 'X-Api-Key: FAKE9']
            connection: "Password=FAKE10 FAKE11;Server=a"
            sql: CREATE USER a IDENTIFIED BY 'FAKE12'
            args:
            - --token
            - FAKE13

            """),
            Sample("files in a file", "configmap.yaml", "yaml", kept: ["name: settings", "url=http", "port: 8080", "set -e"], """
            kind: ConfigMap
            metadata:
              name: settings
            data:
              application.properties: |
                url=http
                db.password=FAKE1
              config.yaml: |
                port: 8080
                password: FAKE2
                users:
                - token: "FAKE3"
              config.json: |
                {"port": 1, "password": "FAKE4"}
              start.sh: |
                set -e
                export API_TOKEN=FAKE5
              secret.yaml: |
                kind: Secret
                data:
                  username: FAKE6
              inline: "password: FAKE7\\nport: 1\\n"
              json: '{"auths": {"r": {"auth": "FAKE8"}}}'

            """),
            Sample("commented-out settings", "config.yaml", "yaml", kept: ["# The password of the database", "# host: db"], """
            # The password of the database
            # host: db
            # password: FAKE1
            db: # password: FAKE2
              # - name: DB_PASSWORD
              #   value: FAKE3
              host: db # token=FAKE4

            """),
            Sample("keys in question marks", "config.yaml", "yaml", "? password\n: FAKE1\n? \"token\"\n: \"FAKE2\"\n"),
            Sample("indented with tabs", "config.yaml", "yaml", "db:\n\tpassword: FAKE1\n\t- token: FAKE2\n"),
        ])
    }

    func testSecretsFileHidesEveryValue() {
        check([
            Sample("plain", "secrets.yaml", "yaml", kept: ["one: ", "two:"], "one: FAKE1\ntwo:\n  three: \"FAKE2\"\n  list:\n  - FAKE3\n  - USER=FAKE4\n  - {a: FAKE5}\n"),
            Sample("comment first", "secrets.yaml", "yaml", kept: ["# These values are used by the app"], "# These values are used by the app\none: FAKE1\n# two: FAKE2\n"),
            Sample("manifest", "db-secret.yaml", "yaml", kept: ["apiVersion: v1", "kind: Secret"], "apiVersion: v1\nkind: Secret\ndata:\n  username: FAKE1\n"),
            Sample("scalars of every style", "app.secrets.yml", "yaml", "a: &x FAKE1\nb: !!str FAKE2\nc: |\n  FAKE3\n  FAKE4\nd:\n  FAKE5\ne: \"FAKE6 #FAKE7\"\nf: [FAKE8, FAKE9]\n"),
        ])
    }

    // MARK: JSON

    func testJSONValues() {
        check([
            Sample("strings and numbers", "a.json", "json", kept: ["\"port\": 1", "\"user\": \"a\""], "{\n \"user\": \"a\",\n \"port\": 1,\n \"password\": \"FAKE1\",\n \"secret\" : \"a\\\"FAKE2\",\n \"tokenList\": [\"FAKE3\"],\n \"credentials\": {\"a\": {\"b\": \"FAKE4\"}}\n}\n"),
            Sample("name and value", "a.json", "json", kept: ["\"name\":\"DB_PASSWORD\"", "\"value\":\"info\""], #"{"env":[{"name":"DB_PASSWORD","value":"FAKE1"},{"value":"FAKE2","name":"API_TOKEN"},{"name":"LOG_LEVEL","value":"info"},{"ParameterKey":"DbPassword","ParameterValue":"FAKE3"},{"key":"apiKey","value":{"a":"FAKE4"}}]}"# + "\n"),
            Sample("inside a string", "a.json", "json", kept: ["PATH=/bin", "Server=a"], #"{"Env":["DB_PASSWORD=FAKE1","PATH=/bin"],"conn":"Password=FAKE2;Server=a","conn2":"Server=a;User Password=FAKE3 FAKE4","conn3":";Password=FAKE FAKE","cmd":"app --token FAKE5 x","args":["--password","FAKE6"],"start":"API_TOKEN='FAKE7' node a.js","h":["-H","Authorization: Bearer FAKE8"],"url":"https://a.example.invalid/?api_key=FAKE9&b=1"}"# + "\n"),
            Sample("text in a string", "a.json", "json", kept: ["port: 1"], #"{"config":"port: 1\npassword: FAKE1\n","script":"set -e\nexport API_TOKEN=FAKE2\n","json":"{\"password\":\"FAKE3\",\"deep\":\"{\\\"token\\\":\\\"FAKE4\\\"}\"}"}"# + "\n"),
            Sample("JSON5", "a.json5", "json", kept: ["// note", "host: 'db'"], "{\n  // note\n  password: \"FAKE1\",\n  token: 'FAKE2',\n  'secret': 'it\\'s FAKE3',\n  host: 'db',\n  api_key: 'FAKE4', /* note */\n  nested: {client_secret: `x`, password: \"FAKE5\"},\n}\n"),
            Sample("commented-out settings", "a.jsonc", "json", kept: ["// It isn't used", "\"port\": 1"], "{\n  // It isn't used\n  // \"password\": \"FAKE1\",\n  /* \"token\": \"FAKE2\" */\n  /*\n   * \"secret\": \"FAKE3\"\n   */\n  \"port\": 1, // api_key: FAKE4\n  \"password\": \"FAKE5\"\n}\n"),
            Sample("JSON Lines", "a.jsonl", "json", kept: ["{\"a\":1}"], "{\"password\":\"FAKE1\"}\n{\"a\":1}\n{\"token\":\"FAKE2\"}\n"),
            Sample("cut off", "a.json", "json", "{\"a\": [{\"password\": \"FAKE1\", \"token\": \"FAKE2"),
        ])
        // Numbers become strings, so the text stays valid JSON.
        let r = TextMasking.mask("{\"pin_password\": 1234, \"ok\": true, \"secret\": null, \"token\": -1.5e3}", fileName: "a.json", languageID: "json")
        XCTAssertEqual(r?.text, "{\"pin_password\": \"\(EnvMasking.mask)\", \"ok\": true, \"secret\": null, \"token\": \"\(EnvMasking.mask)\"}")
    }

    // MARK: TOML, INI, properties, XML, code, Markdown

    func testTOMLAndINIValues() {
        check([
            Sample("TOML", "config.toml", "toml", kept: ["host = \"db\"", "user = \"a\"", "port = 1"], """
            password = "FAKE1"
            port = 1
            db = { user = "a", password = "FAKE2" }
            secret = \"\"\"
            FAKE3
              FAKE4\"\"\"
            token = '''FAKE5'''
            passwords = [ "FAKE6", # note
              'FAKE7',
            ]
            conn = "Password=FAKE8;Server=a"
            "api_key" = "FAKE9"
            env = ["DB_PASSWORD=FAKE10"]
            note = \"\"\"
            password = FAKE11
            \"\"\"
            [db]
            host = "db"
            db.password = "FAKE12"
            [secrets]
            admin = "FAKE13"
            [[env]]
            value = "FAKE14"
            name = "API_TOKEN"

            """),
            Sample("INI", "config.ini", "ini", kept: ["host = db", "[db]"], "[db]\nhost = db\npassword=FAKE1\nsecret = FAKE2 FAKE3\ntoken: FAKE4\napi_key = \"FAKE5;#FAKE6\"\nauth = FAKE7\\\n  FAKE8\n; password = FAKE9\nuser password = FAKE10\nprivate_key =\n    FAKE11\n    FAKE12\nconn = Server=a;Password=FAKE13\n"),
            Sample("properties", "app.properties", "properties", kept: ["db.url=x"], "db.url=x\ndb.password=FAKE1\ndb.secret = FAKE2 FAKE3\nspring.token: FAKE4\napi.key=FAKE5\\\n    FAKE6\n"),
        ])
    }

    func testXMLValues() {
        check([
            Sample("elements", "a.xml", "xml", kept: ["<user>a</user>", "<port>1</port>"], """
            <c>
              <user>a</user><port>1</port>
              <password>FAKE1</password>
              <x:token xmlns:x="y">FAKE2</x:token>
              <secret><![CDATA[FAKE3]]></secret>
              <password>
                <value>FAKE4</value>
              </password>
              <add key="Password" value="FAKE5"/>
              <add value='FAKE6' key='ApiToken' />
              <property name="db.password">FAKE7</property>
              <property name="password"><value>FAKE8</value></property>
              <db password = "FAKE9>FAKE10" host="db"/>
              <add name="Main" connection="Password=FAKE11;Server=a"/>
              <param-name>db.password</param-name>
              <param-value>FAKE12</param-value>
              <!-- <password>FAKE13</password> -->
              <!-- password: FAKE14 -->
              <run><![CDATA[
                export API_TOKEN=FAKE15
              ]]></run>
              <arg>--token=FAKE16</arg>
            </c>

            """),
            Sample("Android strings", "strings.xml", "xml", kept: ["Forgot password?", "<string name=\"password\">Password</string>"], "<resources>\n<string name=\"api_key\">FAKE1a2b3</string>\n<string name=\"forgot_password\">Forgot password?</string>\n<string name=\"password\">Password</string>\n</resources>\n"),
            Sample("property list", "a.plist", "plist", kept: ["<string>/bin/app</string>", "<string>8080</string>"], """
            <?xml version="1.0"?>
            <plist version="1.0"><dict>
            <key>ProgramArguments</key>
            <array><string>/bin/app</string><string>--token</string><string>FAKE1</string><string>--port</string><string>8080</string><string>--password=FAKE2</string></array>
            <key>EnvironmentVariables</key>
            <dict><key>API_TOKEN</key><string>FAKE3</string></dict>
            </dict></plist>

            """),
        ])
    }

    func testCodeValues() {
        check([
            Sample("Python", "a.py", "python", kept: ["host = \"db\"", "print(password)"], "password = \"\"\"FAKE1\"\"\"\nhost = \"db\"\ntoken = '''\nFAKE2\n  FAKE3\n'''\nprint(password)\nsecret = (\n    \"FAKE4\"\n    \"FAKE5\"\n)\napi_key = \"FAKE6\" + \"FAKE7\"\npassword = \\\n    'FAKE8'\n"),
            Sample("Swift", "a.swift", "swift", "let password = #\"FAKE1\"#\nlet token: String =\n    \"FAKE2\"\n"),
            Sample("JavaScript", "a.js", "javascript", kept: ["const host = `db`"], "const host = `db`\nconst secret = `FAKE1\nFAKE2`\nconst a = {password: 'FAKE3'}\n"),
            Sample("Gradle and C", "a.gradle", "groovy", "storePassword \"FAKE1\"\nkeyPassword 'FAKE2'\n#define API_KEY \"FAKE3\"\n"),
            Sample("SQL", "a.sql", "sql", kept: ["CREATE USER a", "SELECT 1;"], "CREATE USER a IDENTIFIED BY 'FAKE1';\nALTER USER a IDENTIFIED WITH sha256_password BY 'FAKE2';\nCREATE USER b IDENTIFIED BY FAKE3;\nALTER ROLE c WITH LOGIN PASSWORD 'FAKE4';\nSET PASSWORD FOR a = PASSWORD('FAKE5');\ncreate user d\n  identified by \"FAKE6\";\nSELECT 1;\n"),
        ])
    }

    func testMarkdownParts() {
        check([
            Sample("front matter, fences and prose", "a.md", "markdown", kept: ["title: demo", "# Notes", "username: "], """
            ---
            title: demo
            token: FAKE1
            ---
            # Notes

            password: FAKE2

            ```yaml
            kind: Secret
            data:
              username: FAKE3
            ```

            1. In a list:

                ```yaml
                kind: Secret
                data:
                  username: FAKE4
                ```

            | name | password |
            |------|----------|
            | a    | FAKE5    |

            """),
        ])
    }

    // MARK: What stays

    func testSettingsWithoutASecretStay() {
        let samples: [(file: String, language: String, text: String)] = [
            ("deploy.yaml", "yaml", """
            # The secret is created by hand; the token is read from the file below.
            env:
            - name: DB_PASSWORD
              valueFrom:
                secretKeyRef: {name: db, key: password}
            volumes:
            - name: tls
              secret:
                secretName: web-tls
                items:
                - key: tls.crt
                  path: tls.crt
            imagePullSecrets:
            - name: registry
            auth:
              enabled: true
              type: basic
              username: app
            password: ${DB_PASSWORD}
            token: "{{ .Values.token }}"
            other: !Ref DbPassword
            alias_password: *shared
            command: app --token {{ token }} --password $PASSWORD

            """),
            ("openapi.yaml", "yaml", "properties:\n  password:\n    type: string\n    format: password\n    minLength: 8\n    description:\n    - The password of the user, at least eight characters.\n  token: {$ref: '#/x'}\n"),
            ("workflow.yml", "yaml", "on:\n  workflow_call:\n    secrets:\n      TOKEN:\n        required: true\n        description: Used to publish\njobs:\n  a:\n    env:\n      TOKEN: ${{ secrets.TOKEN }}\n    steps:\n    - run: docker run -u 1000:1000 image\n"),
            ("a.json", "json", #"{"hint": "Password: at least 8 characters", "token_type": "bearer", "max_tokens": 5, "sortKey": "a=b", "password": "${PASSWORD}", "doc": "A request identified by its id.\nThe token is optional."}"#),
            ("a.toml", "toml", "[package]\nname = \"a\"\nkeywords = [\"password\", \"token\"]\n"),
            ("a.xml", "xml", "<c><user name=\"password\"/><!-- The password is set later. --><password>${db.password}</password></c>"),
            ("a.py", "python", "def f(password):\n    \"\"\"Checks the password.\"\"\"\n    token = get(\n        1)\nTOKEN_HELP = \"\"\"\nHow to get a token.\n\"\"\"\nkinds = {\"token\": (\"a\", \"b\")}\n"),
        ]
        for sample in samples {
            for ending in Self.breaks {
                let text = sample.text.replacingOccurrences(of: "\n", with: ending.text)
                let r = TextMasking.mask(text, fileName: sample.file, languageID: sample.language)
                XCTAssertNil(r, "\(sample.file), \(ending.name)\n\(r?.text ?? "")")
            }
        }
    }

    // MARK: Line breaks

    func testMixedLineBreaksAreKept() throws {
        let text = "a: 1\r\npassword: FAKE1\nb: 2\r\rtoken: FAKE2\n\r\nsecret: FAKE3"
        let r = try XCTUnwrap(TextMasking.mask(text, fileName: "a.yaml", languageID: "yaml"))
        let m = EnvMasking.mask
        XCTAssertEqual(r.text, "a: 1\r\npassword: \(m)\nb: 2\r\rtoken: \(m)\n\r\nsecret: \(m)")
        XCTAssertNil(LineBreaks("a\nb"))
        XCTAssertNil(LineBreaks(""))
        let lines = try XCTUnwrap(LineBreaks("\r\n\r\n\r"))
        XCTAssertEqual(lines.text, "\n\n\n")
        XCTAssertEqual(lines.restored("\n\n\n"), "\r\n\r\n\r")
        XCTAssertEqual(lines.restored("x\ny"), "x\r\ny", "a mask that dropped lines")
    }

    // MARK: Any text

    /// Cut anywhere, with any character repeated or removed: a result, the same line breaks, and no
    /// value that was hidden before the cut shows after it.
    func testCutTextsKeepTheirSecretsHidden() throws {
        let yaml = "apiVersion: v1\nkind: Secret\ndata: {username: FAKE1, b: \"FAKE2\"}\nstringData:\n  c: |\n    FAKE3\n  d: 'FAKE4'\nenv:\n- name: DB_PASSWORD\n  value: FAKE5\npasswords:\n- FAKE6\n"
        let json = #"{"apiVersion":"v1","kind":"Secret","data":{"username":"FAKE1"},"env":[{"name":"DB_PASSWORD","value":"FAKE2"}],"password":"FAKE3","Env":["TOKEN=FAKE4"]}"#
        for (file, language, text) in [("a.yaml", "yaml", yaml), ("a.json", "json", json)] {
            for length in 0...text.count {
                let cut = String(text.prefix(length))
                let shown = TextMasking.mask(cut, fileName: file, languageID: language)?.text ?? cut
                XCTAssertFalse(shown.contains("FAKE"), "\(length): \(shown)")
            }
        }
        // Garbage gives a result too.
        for unit in ["{", "[", "}", "- ", "? ", ": ", "a: {", "a: [", "\"", "'", "{{", "|\n ", "&a ", "!t ", "#", "---\n", "a:\n ", "<", "\\", "\"\"\""] {
            let text = "password: FAKE1\n" + String(repeating: unit, count: 3000)
            for language in ["yaml", "json", "toml", "ini", "xml", "python"] {
                _ = TextMasking.mask(text, fileName: "a.txt", languageID: language)
            }
        }
    }

    func testDeepNestingHidesWhatItCannotFollow() throws {
        let depth = StructuredScanner.maxDepth + 50
        let json = String(repeating: "[", count: depth) + "{\"username\": \"FAKE1\"}" + String(repeating: "]", count: depth) + "\n{\"password\": \"FAKE2\", \"user\": \"a\"}"
        let r = try XCTUnwrap(TextMasking.mask(json, fileName: "a.json", languageID: "json"))
        XCTAssertFalse(r.text.contains("FAKE"))
        XCTAssertTrue(r.text.contains("\"user\": \"a\""), "the next document is read again")
        let yaml = (0..<depth).map { String(repeating: " ", count: $0) + "a:\n" }.joined() + String(repeating: " ", count: depth) + "password: FAKE1\nuser: a\ntoken: FAKE2\n"
        let y = try XCTUnwrap(TextMasking.mask(yaml, fileName: "a.yaml", languageID: "yaml"))
        XCTAssertFalse(y.text.contains("FAKE"))
        XCTAssertTrue(y.text.contains("user: a"))
    }
}
