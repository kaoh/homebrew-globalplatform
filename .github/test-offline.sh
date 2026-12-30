#!/bin/bash
# Test GPShell 3.1.0 from the DMG or Homebrew without connecting to a reader.
set -euo pipefail
kit="${1:-$PWD}"
shell="$kit/bin/gpshell3"
examples="$kit/share/doc/gpshell3/examples/gpshell3"
"$shell" --help >/dev/null 2>&1 || { echo "Cannot start $shell" >&2; exit 1; }
digest=$("$shell" hash --sha256 "$examples/helloworld.cap")
if [[ "$digest" != 60A16FEA3D7BAF74DFE112ABF645972D6869EDEE8A46F4109CE78F40D33E57B5 ]]; then
    echo "Unexpected HelloWorld load file hash: $digest" >&2
    exit 1
fi
signature=$("$shell" sign-dap ecc "$digest" "$examples/ecc_private_key_test.pem")
[[ "$signature" =~ ^[[:xdigit:]]+$ ]] || { echo "Invalid DAP output" >&2; exit 1; }
printf '%s\n' 'GPShell3, CAP hash and ECC DAP signing passed.'
