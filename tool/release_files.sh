#!/bin/sh
# Copies the files named in attachments/files.txt into release/, next to the APK. Stops when one of them holds the
# phone's firmware: that is not for a release.
set -e
cd "$(dirname "$0")/.."
mkdir -p release
while IFS= read -r f || [ -n "$f" ]; do
    f=$(printf '%s' "$f" | tr -d '\r')
    case "$f" in ''|'#'*) continue ;; esac
    if [ ! -f "$f" ]; then echo "::warning::not attached, no such file in the repository: $f"; continue; fi
    names=$(basename "$f")
    case "$f" in *.zip|*.ZIP) names="$names
$(unzip -Z1 "$f")" ;; esac
    if printf '%s\n' "$names" | grep -i -E '(^|/)(core\.rom|nand\.img|state\.e72|sos_[a-z0-9]+\.bin|e72_rom\.zip)|\.(fpsx|rom)$' >&2; then
        echo "::error::$f holds the phone's firmware (above): not attached" >&2; exit 1
    fi
    cp "$f" release/
    echo "attached: $f"
done < attachments/files.txt
