#!/bin/bash
set -euo pipefail

if (( $# > 1 )) || [[ $# == 1 && $1 != *.app ]]; then
    echo "Uso: $0 [ruta/Ritmo.app]" >&2
    exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
exec python3 - "$root" "$@" <<'PY'
"""Audit Git-visible files and every file in the supplied bundle, including Mach-O strings."""
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(sys.argv[1])
bundle = Path(sys.argv[2]) if len(sys.argv) == 3 else None
if bundle and (bundle.is_symlink() or not (bundle / 'Contents/Info.plist').is_file()):
    sys.exit("El argumento debe ser un paquete .app con Contents/Info.plist.")

rules = {
    "clave privada": rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "credencial": rb"\b(?:sk-(?:ant-|proj-)?[a-z0-9_-]{16,}|gh[pousr]_[a-z0-9]{20,}|github_pat_[a-z0-9_]{20,}|AKIA[A-Z0-9]{16}|AIza[\w-]{35}|tskey-[\w-]{12,}|eyJ[\w-]{10,}\.[\w-]{8,}\.[\w-]{8,})",
    "autorización HTTP": rb"\b(?:bearer|basic)[ \t]+[a-z0-9._~+|/=-]{8,}",
    "secreto literal": rb"""(?<![\w.])(?:\w+_)?(?:api[_-]?key|password|passwd|secret|client[_-]?secret|(?:access|refresh|auth)[_-]?token)["']?\s*[:=]\s*["']?[\w.+/|=-]{4,}""",
    "token literal": rb"""(?<!\w)token["']?\s*[:=]\s*["'][\w.+/|=-]{12,}""",
    "token de entorno": rb"(?m)^[ \t]*(?:export[ \t]+)?(?:\w+_)?token[ \t]*=[ \t]*[a-z0-9._+|/-]{8,}",
    "equipo de firma": rb"""\b(?:DEVELOPMENT_TEAM|RITMO_TEAM_ID|DevelopmentTeam)\s*=\s*["']?[A-Z0-9]{10}\b""",
}
patterns = [(label, re.compile(pattern, re.I)) for label, pattern in rules.items()]
tailnet = re.compile(rb"(?<![\w.-])(?:[\w-]{1,63}\.)+ts\.net\b(?!\.invalid\b)", re.I)
tailscale_ip = re.compile(rb"(?<![\d.])100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.(?:25[0-5]|2[0-4]\d|[01]?\d?\d)\.(?:25[0-5]|2[0-4]\d|[01]?\d?\d)(?![\d.])")
email = re.compile(rb"[\w.%+-]{1,64}@((?:[\w-]{1,63}\.)+[a-z]{2,63})\b", re.I)
userinfo = re.compile(rb"https?://[^/\s@]+@([\w.-]+)", re.I)
private_file = re.compile(r"^(?:\.env(?:\..*)?|.*\.(?:p12|pfx|pem|key|mobileprovision|sqlite.*|db|keychain.*)|"
                          r"(?:auth|credentials|config|settings|cache|ritmo-probe|profiles?|quotas?)\.json|"
                          r"Local\.xcconfig|id_(?:rsa|ed25519)|\.netrc)$", re.I)
private_dirs = {"profiles", "profile", "auths", "secrets", "quotas", "cache", "caches", ".codex", ".claude"}
failed = False

def report(path, label):
    global failed
    failed = True
    # Report the category only, never the matched data or an absolute path.
    print(f"Privacidad: {label} en {path}", file=sys.stderr)

def audit(base, path, product=False):
    relative = path.relative_to(base)
    if path.is_symlink():
        report(relative, "enlace sin auditar")
        return
    if private_file.match(path.name) or (product and path.name.lower() in private_dirs):
        report(relative, "archivo o directorio privado")
    if path.is_dir():
        return
    if not path.is_file():
        report(relative, "archivo inaccesible")
        return
    data = path.read_bytes()
    if product and (b"/Users/" in data or b"/home/" in data or b"/private/var/folders/" in data):
        report(relative, "ruta local de compilación")
    # Check ASCII/UTF-8 and wide literals, including strings in binaries and binary plists.
    for block in (data, data.replace(b"\0", b"")) if b"\0" in data else (data,):
        if tailnet.search(block):
            report(relative, "dominio de Tailscale")
        if tailscale_ip.search(block):
            report(relative, "dirección IP de Tailscale")
        if b"@" in block and any(not m[1].lower().endswith(b".invalid") for m in userinfo.finditer(block)):
            report(relative, "credenciales en URL")
        if b"@" in block and any(not m[1].lower().endswith(b".invalid") for m in email.finditer(block)):
            report(relative, "correo")
        for label, pattern in patterns:
            if pattern.search(block):
                report(relative, label)
        if product and re.search(rb'"(?:generatedAt|checkedAt|remainingPercent|rowTokens|accessState)"\s*:', block):
            report(relative, "datos guardados de cuenta o configuración")

paths = subprocess.check_output(["git", "-C", str(root), "ls-files", "-z", "--cached", "--others",
                                 "--exclude-standard"]).split(b"\0")
for name in filter(None, paths):
    path = root / os.fsdecode(name)
    if path.exists() or path.is_symlink():
        audit(root, path)
if bundle:
    def visit(directory):
        for path in directory.iterdir():
            audit(bundle, path, True)
            if not path.is_symlink() and path.is_dir():
                visit(path)
    visit(bundle)
if failed:
    sys.exit(1)
print("Auditoría de privacidad superada (fuentes" + (" y paquete)." if bundle else ")."))
PY
