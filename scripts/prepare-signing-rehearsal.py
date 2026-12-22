#!/usr/bin/env python3
"""Prepare two full MacSnap builds and a signed local Sparkle feed."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import socket
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
signing = runpy.run_path(str(ROOT / "scripts/signing-identity.py"))
distribution = runpy.run_path(str(ROOT / "scripts/update-distribution.py"))
SPARKLE = distribution["SPARKLE"]
NS = distribution["NS"]

def prepare():
    (ROOT / ".build").mkdir(exist_ok=True)
    session = Path(tempfile.mkdtemp(prefix="macsnap-signing-test.", dir=ROOT / ".build"))
    downloads = session / "downloads"
    downloads.mkdir()
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    receipt = {"session": str(session), "port": port, "update_executed": False}
    with tempfile.TemporaryDirectory(prefix="macsnap-rehearsal-keys-") as folder:
        secrets_dir = Path(folder)
        identity = secrets_dir / "identity"
        password = secrets.token_urlsafe(32)
        fingerprint = signing["create_identity"](identity, password, "MacSnap Signing Test")
        # Create an independent Sparkle key for this isolated feed.
        generator = secrets_dir / "generate.swift"
        generator.write_text("""import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: directory.appendingPathComponent("seed"))
try Data(key.publicKey.rawRepresentation.base64EncodedString().utf8).write(to: directory.appendingPathComponent("public"))
""")
        subprocess.run(["swift", str(generator), str(secrets_dir)], check=True)
        public = (secrets_dir / "public").read_text()
        seed = (secrets_dir / "seed").read_text()
        env = {**os.environ, "MACSNAP_UPDATE_PUBLIC_KEY": public,
               "MACSNAP_SIGNING_CERTIFICATE_SHA1": fingerprint,
               "MACSNAP_SIGNING_P12_BASE64": base64.b64encode((identity / "identity.p12").read_bytes()).decode(),
               "MACSNAP_SIGNING_P12_PASSWORD": password}
        receipt["certificate_fingerprint"] = fingerprint
        for build, output in [(1, session / "installed"), (2, session / "candidate")]:
            command = [str(ROOT / "scripts/build-release.sh"), "--arch", os.uname().machine,
                       "-Xswiftc", "-D", "-Xswiftc", "MACSNAP_UPDATE_REHEARSAL"]
            if build == 2:
                command += ["-Xswiftc", "-D", "-Xswiftc", "MACSNAP_REHEARSAL_BUILD_B"]
            binary = Path(subprocess.check_output(command, cwd=ROOT, text=True).strip()) / "MacSnap"
            app = output / "MacSnap Signing Test.app"
            subprocess.run([sys.executable, str(ROOT / "scripts/signing-identity.py"), "assemble",
                            "--binary", str(binary), "--output", str(app), "--staging-port", str(port),
                            "--version", f"0.0.{build}", "--build", str(build)], env=env, check=True)
            receipt[f"build_{build}_sha256"] = hashlib.sha256((app / "Contents/MacOS/MacSnap").read_bytes()).hexdigest()
        archive = downloads / "MacSnap.app.zip"
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(archive)], check=True)
        result = subprocess.run([str(SPARKLE / "bin/sign_update"), "--ed-key-file", "-", str(archive)],
                                input=seed + "\n", text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if result.returncode:
            raise RuntimeError("Sparkle could not sign the test archive")
        signature = re.search(r'edSignature="([^"]+)"', result.stdout)[1]
        subprocess.run(["swift", str(ROOT / "scripts/verify-update.swift"), str(archive), public, signature], check=True)
        rss = ET.Element("rss", version="2.0")
        channel = ET.SubElement(rss, "channel")
        ET.SubElement(channel, "title").text = "MacSnap Signing Test"
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "title").text = "MacSnap Signing Test 0.0.2"
        ET.SubElement(item, "description").text = "Isolated full-app update. Validate Accessibility continuity."
        ET.SubElement(item, f"{{{NS}}}version").text = "2"
        ET.SubElement(item, f"{{{NS}}}shortVersionString").text = "0.0.2"
        ET.SubElement(item, f"{{{NS}}}minimumSystemVersion").text = "13.0"
        ET.SubElement(item, "enclosure", {"url": f"http://127.0.0.1:{port}/MacSnap.app.zip",
                                         "length": str(archive.stat().st_size), "type": "application/octet-stream",
                                         f"{{{NS}}}edSignature": signature})
        ET.ElementTree(rss).write(downloads / "appcast.xml", encoding="utf-8", xml_declaration=True)
    if receipt["build_1_sha256"] == receipt["build_2_sha256"]:
        raise RuntimeError("Test executables must differ")
    receipt["archive_sha256"] = hashlib.sha256(archive.read_bytes()).hexdigest()
    (session / "verification.json").write_text(json.dumps(receipt, indent=2) + "\n")
    (ROOT / ".build/latest-signing-rehearsal.txt").write_text(str(session) + "\n")
    print(f"Rehearsal ready: {session}")

if __name__ == "__main__":
    prepare()
