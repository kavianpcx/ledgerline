#!/usr/bin/env bash
# Sign the existing Flutter QA APK for distribution only after explicit signer configuration.
set -euo pipefail
umask 077

if [[ $# != 2 || ! -f "$1" || "$1" == "$2" || -e "$2" ]]; then
  echo 'Usage: bash tool/sign_android_release.sh INPUT.apk NEW-OUTPUT.apk' >&2
  exit 2
fi

for key in LEDGERLINE_ANDROID_KEYSTORE_B64 LEDGERLINE_ANDROID_KEYSTORE_PASSWORD \
  LEDGERLINE_ANDROID_KEY_ALIAS LEDGERLINE_ANDROID_KEY_PASSWORD LEDGERLINE_ANDROID_RELEASE_CERT_SHA256; do
  if [[ -z "${!key:-}" ]]; then
    echo "Android distribution requires $key." >&2
    exit 2
  fi
done

expected=$(printf '%s' "$LEDGERLINE_ANDROID_RELEASE_CERT_SHA256" | tr -d '[:space:]:' | tr '[:upper:]' '[:lower:]')
if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'Expected Android release certificate SHA-256 must contain exactly 64 hexadecimal digits.' >&2
  exit 2
fi
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [[ -z "$sdk" || ! -d "$sdk/build-tools" ]]; then
  echo 'Android SDK Build Tools must be installed.' >&2
  exit 2
fi
tool=$(find "$sdk/build-tools" -type f -name apksigner -print | sort -V | tail -n 1)
align="$(dirname "$tool")/zipalign"
if [[ ! -x "$tool" || ! -x "$align" ]]; then
  echo 'Android SDK apksigner and zipalign must both be installed.' >&2
  exit 2
fi

scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ledgerline-android-sign.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
printf '%s' "$LEDGERLINE_ANDROID_KEYSTORE_B64" | base64 --decode > "$scratch/release.keystore"
[[ -s "$scratch/release.keystore" ]]

# The Gradle package is already aligned. Never publish the debug-signed input.
"$align" -c 4 "$1"
"$tool" sign \
  --ks "$scratch/release.keystore" \
  --ks-key-alias "$LEDGERLINE_ANDROID_KEY_ALIAS" \
  --ks-pass env:LEDGERLINE_ANDROID_KEYSTORE_PASSWORD \
  --key-pass env:LEDGERLINE_ANDROID_KEY_PASSWORD \
  --v4-signing-enabled false \
  --out "$scratch/ledgerline-android.apk" "$1"

report=$("$tool" verify --verbose --print-certs "$scratch/ledgerline-android.apk")
if printf '%s\n' "$report" | grep -Eiq '^[[:space:]]*(V[0-9.]+[[:space:]]+)?Signer([[:space:]]+#[0-9]+|:)[[:space:]]+certificate DN:.*CN[[:space:]]*=[[:space:]]*Android Debug([,[:space:]]|$)'; then
  echo 'Android debug certificates are not distribution credentials.' >&2
  exit 2
fi
mapfile -t fingerprints < <(printf '%s\n' "$report" | sed -nE 's/^[[:space:]]*(V[0-9.]+[[:space:]]+)?Signer([[:space:]]+#[0-9]+|:)[[:space:]]+certificate SHA-256 digest:[[:space:]]*([0-9a-fA-F:]+)[[:space:]]*$/\3/p' | tr -d ':' | tr '[:upper:]' '[:lower:]' | sort -u)
if ! printf '%s\n' "$report" | grep -Eq '^Number of signers:[[:space:]]*1[[:space:]]*$' || [[ "${#fingerprints[@]}" != 1 || "${fingerprints[0],,}" != "$expected" ]]; then
  echo 'Android signing certificate does not match the explicitly configured distribution identity.' >&2
  printf 'Expected public certificate SHA-256: %s\n' "$expected" >&2
  printf 'APK verification output (public certificate metadata only):\n%s\n' "$report" >&2
  exit 2
fi

mkdir -p "$(dirname "$2")"
mv -- "$scratch/ledgerline-android.apk" "$2"
printf 'Verified Android distribution certificate SHA-256: %s\n' "$expected"
sha256sum "$2"
 || [[ "${#fingerprints[@]}" != 1 || "${fingerprints[0],,}" != "$expected" ]]; then
  echo 'Android signing certificate does not match the explicitly configured distribution identity.' >&2
  printf 'Expected public certificate SHA-256: %s\n' "$expected" >&2
  printf 'APK verification output (public certificate metadata only):\n%s\n' "$report" >&2
  exit 2
fi

mkdir -p "$(dirname "$2")"
mv -- "$scratch/ledgerline-android.apk" "$2"
printf 'Verified Android distribution certificate SHA-256: %s\n' "$expected"
sha256sum "$2"
