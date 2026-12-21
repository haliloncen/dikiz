#!/usr/bin/env python3
"""Writes the synthetic DataKit test fixtures.

Run from anywhere:  python3 -I make_fixtures.py <Fixtures dir> <scratch dir>
Everything is invented test data. The throwaway signing key used for signed.mobileconfig and
the certificates is created in <scratch dir> and deleted at the end; only public certificates
and the signed profile land in Fixtures. All "secrets" are fake strings written here.
"""
import hashlib
import json
import os
import plistlib
import sqlite3
import subprocess
import sys
from datetime import datetime

OUT = sys.argv[1]
SCRATCH = sys.argv[2]
os.makedirs(OUT, exist_ok=True)
os.makedirs(SCRATCH, exist_ok=True)


def w(name, data, mode="wb"):
    path = os.path.join(OUT, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, mode) as f:
        f.write(data)
    return path


# ---------------------------------------------------------------- CSV / TSV
w("people.csv", (
    'id,name,city,joined,score,active,note\r\n'
    '1,Ada Lovelace,London,1843-07-10,98.5,true,"Analyst, poet"\r\n'
    '2,"Grace ""Amazing"" Hopper",New York,1952-05-01,97,true,"Line one\nline two"\r\n'
    '3,Alan Turing,Wilmslow,1936-11-12,99.25,false,\r\n'
    '4,Halide Edib,İstanbul,1912-01-01,91,yes,Türkçe karakterler: ğüşıöç\r\n'
).encode("utf-8"))

w("turkish-semicolon.csv", (
    'Ürün;Fiyat;Adet;Tarih\r\n'
    'Çay;12,50;3;19.12.2026\r\n'
    'Şeker;8,75;10;18.12.2026\r\n'
    'Iğdır kayısısı;145,00;1;17.12.2026\r\n'
).encode("cp1254"))

w("sample.tsv", "name\tlanguage\tstars\nDikiz\tSwift\t42\nYams\tSwift\t1100\ncmark\tC\t1600\n".encode())
w("pipes.psv", "a|b|c\n1|2|3\n4|5|6\n".encode())
w("noheader.tab", "1\t2.5\t2026-01-01\n2\t3.5\t2026-01-02\n3\t4.5\t2026-01-03\n".encode())
w("ragged.csv", "x,y,z\n1,2,3\n4,5\n6,7,8,9\n".encode())
w("bom-utf8.csv", b"\xef\xbb\xbf" + "k,v\nalpha,1\nbeta,2\n".encode())

# ---------------------------------------------------------------- property lists
info = {
    "CFBundleIdentifier": "works.halil.example",
    "CFBundleShortVersionString": "1.2.3",
    "CFBundleVersion": "45",
    "LSMinimumSystemVersion": "15.0",
    "NSHumanReadableCopyright": "Synthetic fixture",
    "UIDeviceFamily": [1, 2],
    "Ratio": 0.75,
    "Enabled": True,
    "Built": datetime(2026, 12, 19, 5, 0, 0),
    "Blob": bytes(range(20)),
    "Nested": {"Level2": {"Level3": ["a", "b", {"deep": False}]}},
}
w("Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_XML))
w("binary.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
keyed = {
    "$archiver": "NSKeyedArchiver",
    "$version": 100000,
    "$top": {"root": plistlib.UID(1)},
    "$objects": ["$null", {"$class": plistlib.UID(2), "name": plistlib.UID(3)},
                 {"$classname": "Person", "$classes": ["Person", "NSObject"]}, "Ada"],
}
w("keyed.plist", plistlib.dumps(keyed, fmt=plistlib.FMT_BINARY))
w("openstep.plist", '{ name = "Dikiz"; version = 3; tags = (data, "quick look"); }\n'.encode())
w("App.entitlements", plistlib.dumps({"com.apple.security.app-sandbox": True,
                                       "com.apple.security.application-groups": ["3XSUL2TZW6.example"]}, fmt=plistlib.FMT_XML))
w("broken.plist", plistlib.dumps(info, fmt=plistlib.FMT_XML)[:300])

# ---------------------------------------------------------------- localisation
w("en.lproj/Localizable.strings", (
    '/* Title of the main window */\n'
    '"window.title" = "Dikiz";\n'
    '// Single-line comment\n'
    '"greeting" = "Hello, %@!";\n'
    '"escapes" = "Tab\\tQuote\\" Newline\\n Unicode \\U00E7";\n'
    'unquoted_key = "Unquoted keys work";\n'
    '"empty" = "";\n'
).encode("utf-16"))
w("tr.lproj/Localizable.strings", (
    '"window.title" = "Dikiz";\n"greeting" = "Merhaba, %@!";\n"empty" = "";\n'
).encode("utf-8"))
w("Localizable.stringsdict", plistlib.dumps({
    "files.count": {
        "NSStringLocalizedFormatKey": "%#@files@",
        "files": {"NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "d",
                  "one": "%d file", "other": "%d files"},
    },
}, fmt=plistlib.FMT_XML))
xc = {
    "sourceLanguage": "en",
    "version": "1.0",
    "strings": {
        "Welcome": {"comment": "Greeting on the first screen", "localizations": {
            "en": {"stringUnit": {"state": "translated", "value": "Welcome"}},
            "tr": {"stringUnit": {"state": "translated", "value": "Hoş geldiniz"}},
            "de": {"stringUnit": {"state": "needs_review", "value": "Willkommen"}}}},
        "%lld items": {"localizations": {
            "en": {"variations": {"plural": {"one": {"stringUnit": {"state": "translated", "value": "%lld item"}},
                                             "other": {"stringUnit": {"state": "translated", "value": "%lld items"}}}}},
            "tr": {"variations": {"plural": {"other": {"stringUnit": {"state": "translated", "value": "%lld öğe"}}}}}}},
        "Settings": {"localizations": {"tr": {"stringUnit": {"state": "translated", "value": "Ayarlar"}}}},
        "Old key": {"extractionState": "stale", "localizations": {"tr": {"stringUnit": {"state": "translated", "value": "Eski"}}}},
        "Dikiz": {"shouldTranslate": False},
    },
}
w("Localizable.xcstrings", json.dumps(xc, ensure_ascii=False, indent=2, sort_keys=True).encode("utf-8"))
w("tr.po", (
    'msgid ""\nmsgstr ""\n"Language: tr\\n"\n"Content-Type: text/plain; charset=UTF-8\\n"\n\n'
    '#. Window title\n#: main.c:12\nmsgid "Open file"\nmsgstr "Dosya aç"\n\n'
    '#, fuzzy\nmsgid "Save"\nmsgstr "Kaydet"\n\n'
    'msgctxt "menu"\nmsgid "Quit"\nmsgstr ""\n\n'
    'msgid "One file"\nmsgid_plural "%d files"\nmsgstr[0] "%d dosya"\nmsgstr[1] "%d dosya"\n\n'
    'msgid ""\n"multi "\n"line"\nmsgstr ""\n"çok "\n"satırlı"\n\n'
    '#~ msgid "Obsolete"\n#~ msgstr "Eskimiş"\n'
).encode("utf-8"))
w("Localizable.xliff", '''<?xml version="1.0" encoding="UTF-8"?>
<xliff xmlns="urn:oasis:names:tc:xliff:document:1.2" version="1.2">
  <file original="App/en.lproj/Localizable.strings" source-language="en" target-language="tr" datatype="plaintext">
    <body>
      <trans-unit id="greeting" xml:space="preserve">
        <source>Hello, %@!</source>
        <target state="translated">Merhaba, %@!</target>
        <note>Shown on launch</note>
      </trans-unit>
      <trans-unit id="farewell">
        <source>Goodbye</source>
        <target state="needs-review-translation">Hoşça kal</target>
      </trans-unit>
      <trans-unit id="untranslated">
        <source>Not yet</source>
      </trans-unit>
    </body>
  </file>
  <file original="App/en.lproj/InfoPlist.strings" source-language="en" target-language="tr" datatype="plaintext">
    <body>
      <trans-unit id="CFBundleDisplayName">
        <source>Dikiz</source>
        <target>Dikiz</target>
      </trans-unit>
    </body>
  </file>
</xliff>
'''.encode("utf-8"))
w("v2.xlf", '''<?xml version="1.0" encoding="UTF-8"?>
<xliff xmlns="urn:oasis:names:tc:xliff:document:2.0" version="2.0" srcLang="en" trgLang="de">
  <file id="f1">
    <unit id="title"><segment state="final"><source>Title</source><target>Titel</target></segment></unit>
    <unit id="body"><segment state="initial"><source>Body <ph id="1"/> text</source></segment></unit>
  </file>
</xliff>
'''.encode("utf-8"))
w("app_tr.arb", json.dumps({
    "@@locale": "tr",
    "appTitle": "Dikiz",
    "@appTitle": {"description": "Application title"},
    "itemCount": "{count, plural, =0{öğe yok} other{{count} öğe}}",
    "@itemCount": {"description": "Number of items", "placeholders": {"count": {"type": "int"}}},
    "empty": "",
}, ensure_ascii=False, indent=2).encode("utf-8"))
w("billion-laughs.xliff", ('<?xml version="1.0"?>\n<!DOCTYPE x [<!ENTITY a "aaaaaaaaaa">'
                           '<!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;"><!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">'
                           '<!ENTITY ext SYSTEM "file:///etc/hosts">]>\n'
                           '<xliff version="1.2"><file source-language="en" target-language="tr"><body>'
                           '<trans-unit id="x"><source>&c;</source><target>&ext;</target></trans-unit>'
                           '</body></file></xliff>\n').encode())

# ---------------------------------------------------------------- SQLite
for name in ("sample.sqlite", "wal.db"):
    p = os.path.join(OUT, name)
    if os.path.exists(p):
        os.remove(p)
db = sqlite3.connect(os.path.join(OUT, "sample.sqlite"))
db.executescript('''
PRAGMA page_size=4096;
PRAGMA user_version=7;
CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, email TEXT, created TEXT, avatar BLOB);
CREATE TABLE orders (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users(id), total REAL, note TEXT);
CREATE TABLE "weird ""name""" (k TEXT, v TEXT);
CREATE INDEX idx_orders_user ON orders(user_id);
CREATE VIEW big_orders AS SELECT * FROM orders WHERE total > 100;
CREATE TRIGGER orders_ai AFTER INSERT ON orders BEGIN SELECT 1; END;
''')
users = [("Ada", "ada@example.com", "2026-01-01", bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + b"\x00" * 24),
         ("Gülşen", None, "2026-02-02", None),
         ("Leaky", "fake-key -----BEGIN RSA PRIVATE KEY----- not real", "2026-03-03", b"\x00\x01")]
db.executemany("INSERT INTO users(name,email,created,avatar) VALUES (?,?,?,?)", users)
db.executemany("INSERT INTO orders(user_id,total,note) VALUES (?,?,?)",
               [(1, 99.5, "first"), (1, 250.0, None), (2, 12.0, "çay"), (3, 1000.25, "big")])
db.execute("INSERT INTO \"weird \"\"name\"\"\" VALUES ('a','b')")
db.execute("ANALYZE")
db.commit()
db.close()
db = sqlite3.connect(os.path.join(OUT, "wal.db"))
db.execute("PRAGMA journal_mode=WAL")
db.execute("CREATE TABLE t (x INTEGER)")
db.executemany("INSERT INTO t VALUES (?)", [(i,) for i in range(10)])
db.commit()
db.close()
for suffix in ("-wal", "-shm"):
    p = os.path.join(OUT, "wal.db" + suffix)
    if os.path.exists(p):
        os.remove(p)
w("not-sqlite.db", b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" + bytes(range(256)) * 4)

# ---------------------------------------------------------------- HAR
def hdr(name, value):
    return {"name": name, "value": value}


har = {"log": {
    "version": "1.2", "creator": {"name": "SyntheticBrowser", "version": "1.0"},
    "browser": {"name": "SyntheticBrowser", "version": "1.0"},
    "pages": [{"id": "page_1", "title": "Example", "startedDateTime": "2026-12-19T05:00:00.000Z", "pageTimings": {}}],
    "entries": [
        {"startedDateTime": "2026-12-19T05:00:00.000Z", "time": 120.5,
         "request": {"method": "GET", "url": "https://example.com/index.html?lang=tr&access_token=FAKEtoken1234567890abcdefXYZ",
                     "headers": [hdr("Host", "example.com"), hdr("Authorization", "Bearer FAKE.jwt.value"),
                                 hdr("Cookie", "session=FAKESESSIONVALUE"), hdr("Accept", "text/html")],
                     "queryString": [{"name": "lang", "value": "tr"}, {"name": "access_token", "value": "FAKEtoken1234567890abcdefXYZ"}],
                     "cookies": [{"name": "session", "value": "FAKESESSIONVALUE"}], "headersSize": -1, "bodySize": 0},
         "response": {"status": 200, "statusText": "OK", "headers": [hdr("Content-Type", "text/html; charset=utf-8"),
                                                                     hdr("Set-Cookie", "session=FAKESESSIONVALUE; HttpOnly")],
                      "cookies": [], "content": {"size": 5120, "mimeType": "text/html; charset=utf-8", "text": "<html>secret body never shown</html>"},
                      "redirectURL": "", "headersSize": -1, "bodySize": 5120}, "cache": {}, "timings": {"wait": 100, "receive": 20.5}},
        {"startedDateTime": "2026-12-19T05:00:00.150Z", "time": 30,
         "request": {"method": "GET", "url": "https://cdn.example.com/app.js", "headers": [hdr("X-Api-Key", "FAKE-API-KEY-123")],
                     "queryString": [], "cookies": [], "headersSize": -1, "bodySize": 0},
         "response": {"status": 304, "statusText": "Not Modified", "headers": [], "cookies": [],
                      "content": {"size": 0, "mimeType": "application/javascript"}, "redirectURL": "", "headersSize": -1, "bodySize": 0},
         "cache": {}, "timings": {}},
        {"startedDateTime": "2026-12-19T05:00:00.200Z", "time": 45,
         "request": {"method": "POST", "url": "https://api.example.com/v1/login", "headers": [hdr("Content-Type", "application/json")],
                     "queryString": [], "cookies": [], "postData": {"mimeType": "application/json", "text": "{\"password\":\"FAKEPASSWORD\"}"},
                     "headersSize": -1, "bodySize": 26},
         "response": {"status": 500, "statusText": "Server Error", "headers": [], "cookies": [{"name": "csrf", "value": "FAKECSRF"}],
                      "content": {"size": 64, "mimeType": "application/json"}, "redirectURL": "", "headersSize": -1, "bodySize": 64},
         "cache": {}, "timings": {}},
        {"startedDateTime": "2026-12-19T05:00:00.400Z", "time": 10,
         "request": {"method": "GET", "url": "https://example.com/missing.png", "headers": [], "queryString": [], "cookies": [],
                     "headersSize": -1, "bodySize": 0},
         "response": {"status": 404, "statusText": "Not Found", "headers": [], "cookies": [],
                      "content": {"size": 128, "mimeType": "text/html"}, "redirectURL": "", "headersSize": -1, "bodySize": 128},
         "cache": {}, "timings": {}},
    ]}}
w("sample.har", json.dumps(har, indent=1).encode())

# ---------------------------------------------------------------- Terraform state
tf = {
    "version": 4, "terraform_version": "1.9.5", "serial": 12, "lineage": "00000000-1111-2222-3333-444444444444",
    "outputs": {
        "db_password": {"value": "FAKE-db-password-value", "type": "string", "sensitive": True},
        "api_token": {"value": "not-marked-but-secret-name", "type": "string"},
        "url": {"value": "https://example.com", "type": "string"},
        "ports": {"value": [80, 443], "type": ["list", "number"]},
        "conn": {"value": {"host": "db.example", "password": "FAKE-nested"}, "type": ["object", {"host": "string", "password": "string"}]},
        "generated": {"value": "Zx9Qp2Lm8Rt4Vw6Yb1Nc3Kd5Fg7Hj0Sa", "type": "string"},
    },
    "resources": [
        {"mode": "managed", "type": "aws_instance", "name": "web", "provider": "provider[\"registry.terraform.io/hashicorp/aws\"]",
         "instances": [{"schema_version": 1, "attributes": {"id": "i-0123456789abcdef0", "ami": "ami-123"}},
                       {"index_key": 1, "schema_version": 1, "attributes": {"id": "i-0fedcba9876543210"}}]},
        {"mode": "managed", "type": "aws_s3_bucket", "name": "assets", "provider": "provider[\"registry.terraform.io/hashicorp/aws\"]",
         "instances": [{"schema_version": 0, "attributes": {"id": "example-assets"}}]},
        {"mode": "data", "type": "aws_caller_identity", "name": "current", "provider": "provider[\"registry.terraform.io/hashicorp/aws\"]",
         "instances": [{"schema_version": 0, "attributes": {"id": "123456789012"}}]},
        {"module": "module.network", "mode": "managed", "type": "aws_vpc", "name": "main",
         "provider": "provider[\"registry.terraform.io/hashicorp/aws\"]", "instances": [{"attributes": {"id": "vpc-0abc"}}]},
        {"mode": "managed", "type": "random_password", "name": "db", "provider": "provider[\"registry.terraform.io/hashicorp/random\"]",
         "instances": [{"attributes": {"id": "none", "result": "FAKE-random-result"}, "sensitive_attributes": [[{"type": "get_attr", "value": "result"}]]}]},
    ],
    "check_results": None,
}
w("terraform.tfstate", json.dumps(tf, indent=2).encode())
w("v3.tfstate", json.dumps({"version": 3, "terraform_version": "0.11.14", "serial": 3, "lineage": "legacy",
                            "modules": [{"path": ["root"], "outputs": {"ip": {"sensitive": False, "type": "string", "value": "10.0.0.1"}},
                                         "resources": {"aws_instance.app": {"type": "aws_instance", "provider": "provider.aws",
                                                                            "primary": {"id": "i-legacy"}}}},
                                        {"path": ["root", "db"], "resources": {"aws_db_instance.main": {"type": "aws_db_instance",
                                                                                                         "primary": {"id": "db-legacy"}}}}]},
                           indent=2).encode())

# ---------------------------------------------------------------- torrents (own bencoder, independent of the Swift one)
def benc(v):
    if isinstance(v, bool):
        raise TypeError("bool")
    if isinstance(v, int):
        return b"i%de" % v
    if isinstance(v, str):
        v = v.encode()
    if isinstance(v, bytes):
        return b"%d:" % len(v) + v
    if isinstance(v, list):
        return b"l" + b"".join(benc(x) for x in v) + b"e"
    if isinstance(v, dict):
        items = sorted(((k.encode() if isinstance(k, str) else k), x) for k, x in v.items())
        return b"d" + b"".join(benc(k) + benc(x) for k, x in items) + b"e"
    raise TypeError(type(v))


hashes = []
single_info = {"name": "dikiz-sample.iso", "length": 3 * 262144 + 1000, "piece length": 262144, "pieces": bytes(range(80)), "private": 1}
single = {"announce": "udp://tracker.example.org:1337/announce", "created by": "SyntheticTorrent 1.0",
          "creation date": 1766120400, "comment": "synthetic fixture", "info": single_info}
w("single.torrent", benc(single))
hashes.append("single.torrent btih=%s" % hashlib.sha1(benc(single_info)).hexdigest())

multi_info = {"name": "Dikiz Pack", "piece length": 16384, "pieces": bytes(20 * 3),
              "files": [{"length": 20000, "path": ["docs", "readme.txt"]},
                        {"length": 12768, "path": [".pad", "12768"], "attr": "p"},
                        {"length": 15000, "path": ["data", "çay.csv"]}]}
multi = {"announce": "https://tracker.example.org/announce",
         "announce-list": [["https://tracker.example.org/announce"], ["udp://backup.example.net:6969", "udp://backup2.example.net:6969"]],
         "url-list": ["https://mirror.example.org/files/"], "info": multi_info}
w("multi.torrent", benc(multi))
hashes.append("multi.torrent btih=%s" % hashlib.sha1(benc(multi_info)).hexdigest())

hybrid_info = {"name": "hybrid", "piece length": 16384, "meta version": 2, "pieces": bytes(20),
               "length": 1000,
               "file tree": {"hybrid": {"": {"length": 1000, "pieces root": bytes(32)}}}}
hybrid = {"announce": "udp://tracker.example.org:1337/announce", "info": hybrid_info,
          "piece layers": {}}
w("hybrid.torrent", benc(hybrid))
hashes.append("hybrid.torrent btih=%s btmh=%s" % (hashlib.sha1(benc(hybrid_info)).hexdigest(), hashlib.sha256(benc(hybrid_info)).hexdigest()))
w("expected-hashes.txt", ("\n".join(hashes) + "\n").encode())

# ---------------------------------------------------------------- certificates, profiles, VPN
key = os.path.join(SCRATCH, "signer.k.tmp")
crt = os.path.join(SCRATCH, "signer.crt.tmp")
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt,
                "-subj", "/CN=Dikiz Test Signer/O=Synthetic", "-days", "3650"], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
with open(crt, "rb") as f:
    cert_pem = f.read()
der = subprocess.run(["openssl", "x509", "-in", crt, "-outform", "DER"], check=True, capture_output=True).stdout

profile = {
    "PayloadType": "Configuration", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.profile",
    "PayloadUUID": "11111111-2222-3333-4444-555555555555", "PayloadDisplayName": "Synthetic Office Wi-Fi",
    "PayloadOrganization": "Example Org", "PayloadDescription": "Fixture for DataKit tests", "PayloadScope": "System",
    "PayloadRemovalDisallowed": False,
    "PayloadContent": [
        {"PayloadType": "com.apple.wifi.managed", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.wifi",
         "PayloadUUID": "aaaaaaaa-0000-0000-0000-000000000001", "PayloadDisplayName": "Office Wi-Fi",
         "SSID_STR": "ExampleNet", "EncryptionType": "WPA2", "Password": "FAKE-wifi-password", "AutoJoin": True},
        {"PayloadType": "com.apple.vpn.managed", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.vpn",
         "PayloadUUID": "aaaaaaaa-0000-0000-0000-000000000002", "PayloadDisplayName": "Office VPN", "VPNType": "IKEv2",
         "IKEv2": {"RemoteAddress": "vpn.example.org", "AuthenticationMethod": "SharedSecret", "SharedSecret": "FAKE-shared-secret",
                   "LocalIdentifier": "client"}},
        {"PayloadType": "com.apple.security.root", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.root",
         "PayloadUUID": "aaaaaaaa-0000-0000-0000-000000000003", "PayloadDisplayName": "Example Root",
         "PayloadCertificateFileName": "root.cer", "PayloadContent": der},
        {"PayloadType": "com.apple.security.pkcs12", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.p12",
         "PayloadUUID": "aaaaaaaa-0000-0000-0000-000000000004", "PayloadDisplayName": "Client identity",
         "PayloadCertificateFileName": "client.p12", "Password": "FAKE-p12-password", "PayloadContent": b"FAKE-PKCS12-BYTES" * 4},
        {"PayloadType": "com.apple.profileRemovalPassword", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.removal",
         "PayloadUUID": "aaaaaaaa-0000-0000-0000-000000000005", "RemovalPassword": "FAKE-removal"},
    ],
}
w("wifi.mobileconfig", plistlib.dumps(profile, fmt=plistlib.FMT_XML))
small = dict(profile)
small["PayloadContent"] = profile["PayloadContent"][:2]
small["PayloadDisplayName"] = "Signed Synthetic Profile"
unsigned_small = os.path.join(SCRATCH, "small.mobileconfig.tmp")
with open(unsigned_small, "wb") as f:
    f.write(plistlib.dumps(small, fmt=plistlib.FMT_XML))
subprocess.run(["openssl", "smime", "-sign", "-signer", crt, "-inkey", key, "-in", unsigned_small, "-outform", "DER",
                "-nodetach", "-binary", "-out", os.path.join(OUT, "signed.mobileconfig")], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
w("garbage.mobileconfig", bytes([0x30, 0x82, 0x01, 0x00]) + bytes(range(200)))

ovpn = ("# synthetic OpenVPN client\nclient\ndev tun\nproto udp\nremote vpn.example.org 1194\nremote vpn2.example.org 443 tcp\n"
        "cipher AES-256-GCM\nauth SHA256\nauth-user-pass\nverb 3\n<ca>\n" + cert_pem.decode() + "</ca>\n"
        "<cert>\n" + cert_pem.decode() + "</cert>\n"
        "<key>\n-----BEGIN PRIVATE KEY-----\nFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE\n-----END PRIVATE KEY-----\n</key>\n"
        "<tls-auth>\n-----BEGIN OpenVPN Static key V1-----\n00000000000000000000000000000000\n-----END OpenVPN Static key V1-----\n</tls-auth>\n"
        "key-direction 1\n")
w("client.ovpn", ovpn.encode())
w("wireguard-sample.conf", ("[Interface]\nPrivateKey = FAKEyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\nAddress = 10.0.0.2/32\nDNS = 1.1.1.1\n\n"
                            "[Peer]\nPublicKey = PUBLICxBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\nPresharedKey = FAKEpskCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=\n"
                            "Endpoint = vpn.example.org:51820\nAllowedIPs = 0.0.0.0/0\n").encode())

for p in (key, crt, unsigned_small):
    os.remove(p)
print("fixtures written to", OUT)
