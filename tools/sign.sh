# Folosit de install-quick.sh și make-lite.sh (source); are nevoie de ROOT și APP.
# Semnătură cu un certificat local stabil („Chat Rapid Local”, într-un keychain separat din runtime/):
# macOS leagă permisiunile (Accessibility, microfon) de certificat, nu de binar, așa că
# nu mai trebuie reaprobate după fiecare recompilare. Dacă nu merge, semnătură ad-hoc.
sign_app() {
  local ID="Chat Rapid Local" KC="$ROOT/runtime/chatrapid.keychain-db" PWF="$ROOT/runtime/chatrapid.keychain-pass"
  if [[ ! -f "$KC" ]]; then
    mkdir -p "$ROOT/runtime"
    ( umask 077; openssl rand -hex 24 > "$PWF" )
    local W; W="$(mktemp -d)"
    cat > "$W/c.cnf" <<CNF
[req]
distinguished_name=dn
prompt=no
x509_extensions=ext
[dn]
CN=$ID
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$W/c.cnf" -keyout "$W/k.pem" -out "$W/c.pem" 2>/dev/null &&
    openssl pkcs12 -export -inkey "$W/k.pem" -in "$W/c.pem" -out "$W/c.p12" -passout pass:x -name "$ID" &&
    security create-keychain -p "$(cat "$PWF")" "$KC" &&
    security set-keychain-settings "$KC" &&
    security unlock-keychain -p "$(cat "$PWF")" "$KC" &&
    security import "$W/c.p12" -k "$KC" -P x -T /usr/bin/codesign >/dev/null &&
    security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$PWF")" "$KC" >/dev/null
    local rc=$?
    rm -rf "$W"
    [[ $rc == 0 ]] || { rm -f "$KC" "$PWF"; return 1; }
    echo "Am creat certificatul local „${ID}” (o singură dată): aprobă încă o dată Accessibility și microfonul."
  fi
  security unlock-keychain -p "$(cat "$PWF")" "$KC" || return 1
  # codesign caută identitatea doar în keychain-urile din listă: îl adăugăm temporar, apoi refacem lista
  local saved=()
  while IFS= read -r k; do k="${k//\"/}"; k="${k#"${k%%[![:space:]]*}"}"; [[ -n "$k" ]] && saved+=("$k"); done \
    < <(security list-keychains -d user)
  security list-keychains -d user -s "${saved[@]}" "$KC"
  codesign --force --deep --keychain "$KC" -s "$ID" "$APP" >/dev/null 2>&1
  local rc=$?
  security list-keychains -d user -s "${saved[@]}"
  return $rc
}
