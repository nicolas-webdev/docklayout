#!/bin/bash
# Checks the signing scripts without an Apple account: a throwaway certificate stands in
# for the Developer ID one, and a stand-in for xcrun answers as the notary service.
# What is left for a real account is Apple's own answer. CI only: it replaces dist/RubberDock.app.
#
#   scripts/check-signing.sh
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "error: this adds a keychain and replaces dist. Run it on a CI runner." >&2; exit 1; }
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

die() { echo "::error::$*"; echo "FAIL: $*" >&2; [[ ! -f "$work/out" ]] || cat "$work/out" >&2; exit 1; }
# refuses <expected text> <command...>
refuses() {
  local expected="$1"
  shift
  if "$@" > "$work/out" 2>&1; then die "this should have failed: $*"; fi
  grep -qF -- "$expected" "$work/out" || die "expected \"$expected\""
  echo "ok: refused, $expected"
}

certificate() { # certificate <file> <common name>
  cat > "$work/openssl.cnf" <<CNF
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = $2
[extensions]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
  # The system's LibreSSL writes a .p12 that the keychain can read.
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -config "$work/openssl.cnf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -passout pass:throwaway -out "$1"
}

name="Developer ID Application: RubberDock CI (THROWAWAY1)"
certificate "$work/good.p12" "$name"
certificate "$work/other.p12" "Apple Development: RubberDock CI"
export APPLE_CERTIFICATE_PASSWORD=throwaway APPLE_API_KEY=TESTKEY APPLE_API_ISSUER=test-issuer
APPLE_API_KEY_CONTENT="$(printf -- '-----BEGIN PRIVATE KEY-----\nbm90IGEga2V5\n-----END PRIVATE KEY-----')"
APPLE_CERTIFICATE="$(base64 < "$work/good.p12")"
export APPLE_API_KEY_CONTENT APPLE_CERTIFICATE
before="$(security list-keychains -d user)"
sign=scripts/with-apple-signing.sh

refuses "not set: APPLE_API_KEY APPLE_API_ISSUER" env -u APPLE_API_KEY -u APPLE_API_ISSUER "$sign" true
refuses "did not import" env APPLE_CERTIFICATE_PASSWORD=wrong "$sign" true
refuses "holds no Developer ID Application" env APPLE_CERTIFICATE="$(base64 < "$work/other.p12")" "$sign" true
refuses "not the text of a .p8 key" env APPLE_API_KEY_CONTENT=AuthKey.p8 "$sign" true

# shellcheck disable=SC2016
"$sign" bash -c '
  [[ -z "${APPLE_CERTIFICATE:-}${APPLE_CERTIFICATE_PASSWORD:-}${APPLE_API_KEY_CONTENT:-}" ]] || exit 10
  [[ "$(stat -f %Lp "$APPLE_API_KEY_PATH")" == 600 ]] || exit 11
  printf "%s\n%s\n" "$APPLE_KEYCHAIN" "$APPLE_API_KEY_PATH" > "$1"
' _ "$work/paths" || die "the command saw the wrong environment ($?)"
while IFS= read -r path; do
  [[ ! -e "$path" ]] || die "$path was left behind"
done < "$work/paths"
if "$sign" bash -c 'exit 7'; then die "a failed command passed"; else [[ $? == 7 ]] || die "the command's exit code was lost"; fi
echo "ok: secrets stay out of the command, files are removed, exit code is kept"

"$sign" scripts/build-app.sh
for code in dist/RubberDock.app dist/RubberDock.app/Contents/Helpers/docklayout; do
  codesign -d --verbose=4 "$code" > "$work/out" 2>&1
  grep -qF "Authority=$name" "$work/out" || die "$code has another signer"
  grep -Eq 'flags=[^ ]*\(.*runtime' "$work/out" || die "$code has no hardened runtime"
  grep -q '^Timestamp=' "$work/out" || die "$code has no secure timestamp"
done
echo "ok: the app and the command are signed with the certificate, hardened runtime and a timestamp"
# The name alone must not pass for Apple's certificate.
refuses "Developer ID Application signing is required" "$sign" scripts/make-dmg.sh

[[ "$(security list-keychains -d user)" == "$before" ]] || die "the keychain search list changed"
echo "ok: the keychain search list is as it was"

# Gatekeeper has to be on here, or the check of a real release would prove nothing.
# Chrome comes with the runner and is notarized.
scripts/check-gatekeeper.sh "/Applications/Google Chrome.app" || die "a notarized app did not pass: $(spctl --status 2>&1)"
refuses "Gatekeeper did not accept" scripts/check-gatekeeper.sh dist/RubberDock.app

mkdir "$work/bin"
cat > "$work/bin/xcrun" <<'STUB'
#!/bin/bash
echo "$*" >> "$CALLS"
case "$1 $2" in
  "notarytool submit") printf '{"id":"1234","status":"%s","message":"done"}\n' "$ANSWER" ;;
  "notarytool log") echo '{"issues":"from the log"}' ;;
esac
STUB
chmod +x "$work/bin/xcrun"
export CALLS="$work/calls"
touch "$work/key.p8"
notarize=(env "PATH=$work/bin:$PATH" "APPLE_API_KEY_PATH=$work/key.p8" ANSWER=Accepted scripts/notarize.sh dist/RubberDock.app)
"${notarize[@]}" > "$work/out" || die "an accepted app failed"
grep -q "^notarytool submit .*/RubberDock.app.zip --key $work/key.p8 --key-id TESTKEY --issuer test-issuer --wait" "$CALLS" || die "$(cat "$CALLS")"
grep -qx "stapler staple dist/RubberDock.app" "$CALLS" || die "the app was not stapled"
: > "$CALLS"
notarize[3]=ANSWER=Invalid
refuses "did not accept RubberDock.app (Invalid)" "${notarize[@]}"
grep -q "from the log" "$work/out" || die "a rejection hides the log"
if grep -q stapler "$CALLS"; then die "a rejected app was stapled"; fi
refuses "or NOTARY_PROFILE" env -u NOTARY_PROFILE scripts/notarize.sh dist/RubberDock.app
echo "Signing checks passed."
