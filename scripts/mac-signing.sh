#!/usr/bin/env bash

signing=${DATALINE_SIGNING_DIR:-$HOME/.config/dataline/signing}
work=
keychain=
user_keychains=()

make_work_folder() {
  work=$(mktemp -d)
  trap clean_up EXIT
}

clean_up() {
  if [[ -n $keychain ]]; then
    security list-keychains -d user -s "${user_keychains[@]}"
    security delete-keychain "$keychain" 2>/dev/null || true
  fi
  [[ -z $work ]] || rm -rf "$work"
}

import_identities() {
  local password name line
  while IFS= read -r line; do
    user_keychains+=("$(sed -E 's/^[[:space:]]*"(.*)"$/\1/' <<<"$line")")
  done < <(security list-keychains -d user)
  password=$(uuidgen)
  keychain="$work/signing.keychain-db"
  {
    echo "create-keychain -p $password \"$keychain\""
    echo "set-keychain-settings -lut 7200 \"$keychain\""
    echo "unlock-keychain -p $password \"$keychain\""
    for name in "$@"; do
      printf 'import "%s" -k "%s" -P "%s" -T /usr/bin/codesign -T /usr/bin/productbuild\n' \
        "$signing/$name.p12" "$keychain" "$(cat "$signing/$name.p12.password")"
    done
    echo "set-key-partition-list -S apple-tool:,apple:,codesign:,productbuild: -s -k $password \"$keychain\""
  } | security -i >/dev/null
  security list-keychains -d user -s "$keychain" "${user_keychains[@]}"
}

identity_named() {
  local identity
  identity=$(security find-identity "$keychain" | awk -v name="$1" 'index($0, name) { print $2; exit }')
  [[ -n $identity ]] || { echo "no $1 identity in $signing" >&2; return 1; }
  echo "$identity"
}

build_release() {
  local scheme=$1 version=$2 number=$3
  shift 3
  (cd "$root/Mac" && xcodegen generate --quiet)
  xcodebuild -project "$root/Mac/DatalineMac.xcodeproj" -scheme "$scheme" -configuration Release \
    -destination generic/platform=macOS -derivedDataPath "$work/DerivedData" -quiet \
    CODE_SIGN_IDENTITY=- MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$number" "$@" build
}

sign_app() {
  local app=$1 identity=$2
  shift 2
  find "$app/Contents" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.bundle' -o -name '*.xpc' \) \
    -not -path "$app/Contents/*.app/*" -not -path "$app/Contents/*.payload/*" -print0 |
    while IFS= read -r -d '' nested; do
      codesign --force --sign "$identity" --keychain "$keychain" --options runtime "$nested"
    done
  codesign --force --sign "$identity" --keychain "$keychain" --options runtime "$@" "$app"
}
