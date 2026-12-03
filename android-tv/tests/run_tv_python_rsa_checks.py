"""Cross-check the TV Python RSA shim against OpenSSL-generated keys and decryption."""
import ctypes
import ctypes.util
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
from unittest.mock import patch


def main():
    root = Path(__file__).resolve().parents[1]
    host = runpy.run_path(str(root / "src/main/assets/python-native/android_runner.py"))
    openssl = shutil.which("openssl")
    if os.name == "nt":
        dll = next((Path(sys.base_prefix) / "DLLs").glob("libcrypto-3*.dll"))
        if not openssl and shutil.which("git"):
            openssl = str(Path(shutil.which("git")).parents[1] / "usr/bin/openssl.exe")
    else:
        dll = ctypes.util.find_library("crypto")
    if not openssl or not dll:
        raise RuntimeError("OpenSSL 3 and its command line tool are required")
    crypto = ctypes.CDLL(str(dll))
    def run(*args, data=None):
        return subprocess.run([openssl, *args], input=data, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, check=True).stdout

    with tempfile.TemporaryDirectory() as tmp, patch.object(ctypes, "CDLL", return_value=crypto):
        private = str(Path(tmp) / "temporary.pem")
        run("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", private)
        for fmt in ("DER", "PEM"):
            pub = run("pkey", "-in", private, "-pubout", "-outform", fmt)
            cipher = host["_RsaPublicCipher"](host["_rsa_public_key"](pub))
            msg = b"TV spider" + bytes(range(16))
            encrypted = cipher.encrypt(msg)
            assert encrypted != cipher.encrypt(msg)
            assert run("pkeyutl", "-decrypt", "-inkey", private, "-pkeyopt",
                       "rsa_padding_mode:pkcs1", data=encrypted) == msg
        for operation in (lambda: host["_rsa_public_key"](b"invalid"), lambda: cipher.encrypt(bytes(256))):
            try:
                operation()
            except ValueError:
                continue
            raise AssertionError("Malformed key or oversized message was accepted")
    print("PASS native TV RSA shim, DER/PEM interoperability, randomized padding and invalid inputs")


if __name__ == "__main__":
    main()
