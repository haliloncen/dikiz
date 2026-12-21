#!/usr/bin/env python3
"""Writes the DataKit fixtures added later (masking gaps, signature forms, line ends).

Run from anywhere:  python3 -I make_regression_fixtures.py <Fixtures dir> <scratch dir>
Kept apart from make_fixtures.py, so running it does not replace the older signed profile and its
golden files. Everything is invented; every "secret" contains FAKE. The throwaway signing key is
created in <scratch dir> and deleted at the end.
"""
import hashlib
import os
import plistlib
import subprocess
import sys

OUT = sys.argv[1]
SCRATCH = sys.argv[2]
os.makedirs(SCRATCH, exist_ok=True)


def w(name, data):
    with open(os.path.join(OUT, name), "wb") as f:
        f.write(data)


# ---------------------------------------------------------------- profile with app-specific secrets
wg = ("[Interface]\nPrivateKey = FAKEyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\nAddress = 10.0.0.2/32\n\n"
      "[Peer]\nPublicKey = PUBLICx\nPresharedKey = FAKEpskCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=\nEndpoint = vpn.example.org:51820\n")
leaky = {
    "PayloadType": "Configuration", "PayloadVersion": 1, "PayloadIdentifier": "works.halil.example.leaky",
    "PayloadUUID": "22222222-2222-3333-4444-555555555555", "PayloadDisplayName": "Synthetic leaky profile",
    "PayloadDescription": "Setup password: FAKE-description",
    "PayloadContent": [
        {"PayloadType": "com.apple.vpn.managed", "PayloadIdentifier": "works.halil.example.wg", "VPNType": "VPN",
         "VPNSubType": "com.wireguard.macos", "VendorConfig": {"WgQuickConfig": wg}},
        {"PayloadType": "com.apple.vpn.managed", "PayloadIdentifier": "works.halil.example.ovpn", "VPNType": "VPN",
         "VPNSubType": "net.openvpn.connect.app",
         "VendorConfig": {"remote": "vpn.example.org 1194", "tls-crypt": "-----BEGIN OpenVPN Static key V1-----\nFAKEstatic\n-----END OpenVPN Static key V1-----",
                          "config": "client\nremote vpn.example.org 1194\nhttp-proxy-user-pass FAKEproxy\n<tls-crypt>\nFAKEblock\n</tls-crypt>\n"}},
        {"PayloadType": "com.apple.security.scep", "PayloadIdentifier": "works.halil.example.scep",
         "PayloadContent": {"URL": "https://ca.example.org/scep?challenge=1&token=FAKE-scep", "Challenge": "FAKE-challenge", "Keysize": 2048}},
        {"PayloadType": "com.apple.mdm", "PayloadIdentifier": "works.halil.example.mdm",
         "ServerURL": "https://mdm.example.org/checkin?token=FAKE-mdm", "CheckInURL": "https://ada:FAKE-pw@mdm.example.org/c"},
        {"PayloadType": "com.apple.webClip.managed", "PayloadIdentifier": "works.halil.example.clip", "URL": "https://intranet.example.org/#access_token=FAKE-clip"},
        {"PayloadType": "com.example.multi", "PayloadIdentifier": "works.halil.example.multi", "Passwords": ["FAKE-one", "FAKE-two"]},
    ],
}
w("leaky.mobileconfig", plistlib.dumps(leaky, fmt=plistlib.FMT_XML))

# ---------------------------------------------------------------- signature forms
key = os.path.join(SCRATCH, "regression-signer.k.tmp")
crt = os.path.join(SCRATCH, "regression-signer.crt.tmp")
plain = os.path.join(SCRATCH, "regression.mobileconfig.tmp")
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", crt,
                "-subj", "/CN=Dikiz Regression Signer/O=Synthetic", "-days", "3650"], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
small = dict(leaky, PayloadDisplayName="Signed regression profile", PayloadContent=[
    {"PayloadType": "com.apple.wifi.managed", "PayloadIdentifier": "works.halil.example.wifi", "SSID_STR": "ExampleNet", "Password": "FAKE-wifi"}])
with open(plain, "wb") as f:
    f.write(plistlib.dumps(small, fmt=plistlib.FMT_XML))
# "-stream" writes BER with indefinite lengths; SHA-1 shortens the header. Both move "<?xml" into the
# first 64 bytes of the file.
for name, args in {
    "signed-ber-sha1.mobileconfig": ["-stream", "-md", "sha1"],
    "signed-ber-sha256.mobileconfig": ["-stream", "-md", "sha256"],
    "signed-der-sha1.mobileconfig": ["-md", "sha1"],
}.items():
    subprocess.run(["openssl", "cms", "-sign", "-signer", crt, "-inkey", key, "-in", plain, "-outform", "DER", "-nodetach",
                    "-binary", "-out", os.path.join(OUT, name)] + args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

# ---------------------------------------------------------------- small text files
w("minimal.ovpn", b"client\nverb 3\n")
w("comments-only.ovpn", b"# a note, nothing else\n")
w("crlf.strings", ('// First comment\r\n"a" = "One"; // trailing\r\n/* block */\r\n"b" = "\\UD83D\\UDE00";\r\n// last\r\n').encode())
w("suggestions.xliff", '''<?xml version="1.0" encoding="UTF-8"?>
<xliff xmlns="urn:oasis:names:tc:xliff:document:1.2" version="1.2">
  <file original="App/en.lproj/InfoPlist.strings" source-language="en" target-language="de"><body>
    <trans-unit id="CFBundleName"><source>Hello</source><target state="translated">Hallo</target>
      <alt-trans match-quality="80"><source>Hello there</source><target>Hallo da</target></alt-trans></trans-unit>
    <trans-unit id="brand" translate="no"><source>Dikiz</source></trans-unit>
    <trans-unit id="twice"><source>One</source><target>Eins</target></trans-unit>
    <trans-unit id="twice"><source>Two</source><target>Zwei</target></trans-unit>
  </body></file>
  <file original="Widget/en.lproj/InfoPlist.strings" source-language="en" target-language="de"><body>
    <trans-unit id="CFBundleName"><source>Widget</source></trans-unit>
  </body></file>
</xliff>
'''.encode())


# ---------------------------------------------------------------- v2-only torrent (no "pieces")
def benc(v):
    if isinstance(v, int):
        return b"i%de" % v
    if isinstance(v, str):
        v = v.encode()
    if isinstance(v, bytes):
        return b"%d:" % len(v) + v
    items = sorted(((k.encode() if isinstance(k, str) else k), x) for k, x in v.items())
    return b"d" + b"".join(benc(k) + benc(x) for k, x in items) + b"e"


info = {"name": "v2", "piece length": 16384, "meta version": 2,
        "file tree": {"a.bin": {"": {"length": 40000, "pieces root": bytes(32)}}, "b.bin": {"": {"length": 9000, "pieces root": bytes(32)}}}}
w("v2only.torrent", benc({"announce": "udp://tracker.example.org:1337/announce", "info": info, "piece layers": {}}))
print("v2only.torrent btmh=%s" % hashlib.sha256(benc(info)).hexdigest())

for p in (key, crt, plain):
    os.remove(p)
