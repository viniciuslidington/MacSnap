#!/usr/bin/env python3
"""Create a persistent self-signed identity, or import it to assemble a signed candidate."""
import argparse
import base64
from contextlib import contextmanager
import getpass
import hashlib
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def run_private(command, **kwargs):
    # Security/openssl may echo arguments on failure. Keep secrets out of logs.
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kwargs)
    if result.returncode:
        raise RuntimeError(f"{Path(command[0]).name} {command[1]} failed ({result.returncode})")
    return result.stdout


def create_identity(output, password, common_name="MacSnap Release Signing"):
    if not password:
        raise ValueError("A password is required to protect the PKCS#12 identity")
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(dir=output) as folder:
        folder = Path(folder)
        config = folder / "certificate.cnf"
        config.write_text("[req]\ndistinguished_name=dn\nx509_extensions=signing\nprompt=no\n"
                          f"[dn]\nCN={common_name}\n"
                          "[signing]\nbasicConstraints=critical,CA:FALSE\n"
                          "keyUsage=critical,digitalSignature\nextendedKeyUsage=codeSigning\n")
        key = folder / "key.pem"
        certificate = output / "certificate.pem"
        run_private(["openssl", "req", "-x509", "-newkey", "rsa:3072", "-nodes", "-days", "3650",
                     "-config", str(config), "-keyout", str(key), "-out", str(certificate)])
        # macOS Security's PKCS#12 importer supports this interoperable encryption.
        identity = output / "identity.p12"
        env = {**os.environ, "MACSNAP_P12_EXPORT_PASSWORD": password}
        run_private(["openssl", "pkcs12", "-export", "-inkey", str(key), "-in", str(certificate),
                     "-keypbe", "PBE-SHA1-3DES", "-certpbe", "PBE-SHA1-3DES", "-macalg", "sha1",
                     "-out", str(identity), "-passout", "env:MACSNAP_P12_EXPORT_PASSWORD"], env=env)
        identity.chmod(0o600)
        der = run_private(["openssl", "x509", "-in", str(certificate), "-outform", "der"])
        fingerprint = hashlib.sha1(der).hexdigest()
        (output / "fingerprint.txt").write_text(fingerprint + "\n")
    return fingerprint


@contextmanager
def imported_identity(p12_bytes, password):
    """Use a temporary keychain without installing a trusted certificate."""
    original = subprocess.check_output(["security", "list-keychains", "-d", "user"], text=True)
    search_list = [line.strip().strip('"') for line in original.splitlines() if line.strip()]
    with tempfile.TemporaryDirectory(prefix="macsnap-signing-") as folder:
        folder = Path(folder)
        keychain = folder / "signing.keychain-db"
        p12 = folder / "identity.p12"
        p12.write_bytes(p12_bytes)
        p12.chmod(0o600)
        keychain_password = secrets.token_urlsafe(32)
        try:
            run_private(["security", "create-keychain", "-p", keychain_password, str(keychain)])
            run_private(["security", "set-keychain-settings", "-lut", "21600", str(keychain)])
            run_private(["security", "unlock-keychain", "-p", keychain_password, str(keychain)])
            # Older codesign versions also consult the user keychain search list.
            run_private(["security", "list-keychains", "-d", "user", "-s", str(keychain), *search_list])
            run_private(["security", "import", str(p12), "-k", str(keychain), "-f", "pkcs12",
                         "-P", password, "-T", "/usr/bin/codesign"])
            run_private(["security", "set-key-partition-list", "-S", "apple-tool:,apple:", "-s",
                         "-k", keychain_password, str(keychain)])
            yield keychain
        finally:
            if keychain.exists():
                run_private(["security", "delete-keychain", str(keychain)])
            run_private(["security", "list-keychains", "-d", "user", "-s", *search_list])


def load_identity():
    fingerprint = os.environ.get("MACSNAP_SIGNING_CERTIFICATE_SHA1", "").strip().upper()
    if not re.fullmatch(r"[A-F0-9]{40}", fingerprint):
        raise ValueError("Configure MACSNAP_SIGNING_CERTIFICATE_SHA1 with the pinned certificate fingerprint")
    try:
        p12 = base64.b64decode(os.environ.get("MACSNAP_SIGNING_P12_BASE64", ""), validate=True)
    except ValueError:
        raise ValueError("Invalid PKCS#12 identity encoding") from None
    password = os.environ.get("MACSNAP_SIGNING_P12_PASSWORD", "")
    if not p12 or not password:
        raise ValueError("Configure the encrypted PKCS#12 identity and its password")
    return fingerprint, p12, password


def preflight(keychain, fingerprint, folder):
    target = folder / "probe"
    shutil.copyfile("/bin/echo", target)
    target.chmod(0o700)
    command = ["codesign", "--force", "--sign", fingerprint, "--keychain", str(keychain), str(target)]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode:
        print("Signing probe failed:", result.stderr.strip(), flush=True)
        return False
    subprocess.run(["codesign", "--verify", "--strict",
                    '-R=certificate leaf = H"' + fingerprint.lower() + '"', str(target)], check=True)
    return True


@contextmanager
def usable_identity(keychain, fingerprint):
    identities = run_private(["security", "find-identity", "-p", "codesigning", str(keychain)]).decode()
    if fingerprint not in identities:
        raise RuntimeError("The imported keychain does not contain the pinned code-signing identity")
    with tempfile.TemporaryDirectory(prefix="macsnap-signing-probe-") as folder:
        folder = Path(folder)
        if preflight(keychain, fingerprint, folder):
            print("Pinned signing identity verified.", flush=True)
            yield
            return

        # Some hosted macOS versions require a trusted signing identity. Limit
        # any temporary trust to code signing on a disposable GitHub VM only.
        if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
            raise RuntimeError("The local codesign signing probe failed")
        certificate = folder / "signer.pem"
        certificate.write_bytes(run_private(["security", "find-certificate", "-a", "-p", str(keychain)]))
        der = run_private(["openssl", "x509", "-in", str(certificate), "-outform", "der"])
        if hashlib.sha1(der).hexdigest().upper() != fingerprint:
            raise RuntimeError("Imported certificate differs from the expected pin")
        system_keychain = "/Library/Keychains/System.keychain"
        print("Applying temporary code-signing-only trust on the disposable runner.", flush=True)
        run_private(["sudo", "-n", "security", "add-trusted-cert", "-d", "-r", "trustRoot",
                     "-p", "codeSign", "-k", system_keychain, str(certificate)])
        try:
            if not preflight(keychain, fingerprint, folder):
                raise RuntimeError("The pinned identity could not sign on the hosted runner")
            yield
        finally:
            run_private(["sudo", "-n", "security", "remove-trusted-cert", "-d", str(certificate)])
            run_private(["sudo", "-n", "security", "delete-certificate", "-Z", fingerprint, system_keychain])


def assemble(args=None):
    fingerprint, p12, password = load_identity()
    with imported_identity(p12, password) as keychain, usable_identity(keychain, fingerprint):
        if args is not None:
            child_env = {key: value for key, value in os.environ.items()
                         if key not in {"MACSNAP_SIGNING_P12_BASE64", "MACSNAP_SIGNING_P12_PASSWORD"}}
            subprocess.run([sys.executable, str(ROOT / "scripts/update-distribution.py"), "assemble",
                            "--signing-certificate", fingerprint, "--signing-keychain", str(keychain),
                            *args], check=True, env=child_env)


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "assemble":
        assemble(sys.argv[2:])
        return
    if len(sys.argv) == 2 and sys.argv[1] == "check":
        assemble()
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["create"])
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    password = getpass.getpass("Password for the signing identity: ")
    if password != getpass.getpass("Repeat password: "):
        raise ValueError("Passwords do not match")
    fingerprint = create_identity(args.output.resolve(), password)
    print("Certificate fingerprint:", fingerprint)
    print("Encrypted identity:", args.output.resolve() / "identity.p12")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as error:
        # The wrapped assemble command has public arguments only.
        raise SystemExit(str(error))
