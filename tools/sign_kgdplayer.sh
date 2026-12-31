#!/bin/bash
# Sign KgdPlayer HAP with the local OpenHarmony signing materials.
# - Reuses the KGD application key/cert (alias kgddesk) from ~/kgd-deps/ohos-signing
# - Generates a dedicated provisioning profile bound to com.kgd.kgdplayer
#   (APL normal + ACL for ohos.permission.SYSTEM_FLOAT_WINDOW, used by TYPE_FLOAT floating windows,
#    and ohos.permission.WINDOW_TOPMOST, used by the mini player window topmost switch)
# Usage: tools/sign_kgdplayer.sh <unsigned.hap> <signed.hap>
set -euo pipefail

IN_HAP="${1:?usage: sign_kgdplayer.sh <unsigned.hap> <signed.hap>}"
OUT_HAP="${2:?usage: sign_kgdplayer.sh <unsigned.hap> <signed.hap>}"

SIGN_DIR="$HOME/kgd-deps/ohos-signing"
BUNDLE="com.kgd.kgdplayer"
BUNDLE_ID="KgdPlayer"
VERSION_NAME="1.1"
VERSION_CODE="1001000"

TOOLS="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib"
SIGN_TOOL="$TOOLS/hap-sign-tool.jar"
ROOT_P12="$TOOLS/OpenHarmony.p12"
PROFILE_PEM="$TOOLS/OpenHarmonyProfileRelease.pem"
PROFILE_TPL="$TOOLS/UnsgnedReleasedProfileTemplate.json"

ALIAS="${KGD_SIGN_ALIAS:-kgddesk}"
ROOT_PROFILE_ALIAS="openharmony application profile release"

# Secrets are NOT stored in this script: keep them in $SIGN_DIR/sign.env (chmod 600), e.g.
#   KGD_STORE_PWD=...   KGD_KEY_PWD=...   KGD_ROOT_PWD=...
if [ -f "$SIGN_DIR/sign.env" ]; then
  # shellcheck disable=SC1091
  . "$SIGN_DIR/sign.env"
fi
STORE_PWD="${KGD_STORE_PWD:?missing KGD_STORE_PWD (put it in $SIGN_DIR/sign.env)}"
KEY_PWD="${KGD_KEY_PWD:?missing KGD_KEY_PWD (put it in $SIGN_DIR/sign.env)}"
ROOT_PWD="${KGD_ROOT_PWD:?missing KGD_ROOT_PWD (put it in $SIGN_DIR/sign.env)}"

JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 21 2>/dev/null || /usr/libexec/java_home)}"
JAVA="$JAVA_HOME/bin/java"

for f in "$SIGN_TOOL" "$ROOT_P12" "$PROFILE_PEM" "$PROFILE_TPL" \
         "$SIGN_DIR/kgddesk.p12" "$SIGN_DIR/kgddesk.cer"; do
  [ -f "$f" ] || { echo "missing signing material: $f"; exit 1; }
done

mkdir -p "$SIGN_DIR" "$(dirname "$OUT_HAP")"

# 1. Build the profile document for KgdPlayer from the OpenHarmony template.
python3 - "$PROFILE_TPL" "$SIGN_DIR/kgdplayer-profile.json" "$BUNDLE" "$SIGN_DIR/kgddesk.cer" "$BUNDLE_ID" "$VERSION_NAME" "$VERSION_CODE" <<'PY'
import json, re, sys
tpl, out, bundle, certfile, ident, version_name, version_code = sys.argv[1:8]
d = json.load(open(tpl))
d["version-name"] = version_name
d["version-code"] = int(version_code)
d["app-distribution-type"] = "os_integration"
d["uuid"] = "d2f4a7c9-3b8e-4c61-9a05-7e1b6d2c9f34"
d["type"] = "release"
d["validity"] = {"not-before": 1577808000, "not-after": 2524607999}
d["bundle-name"] = bundle
bi = d.setdefault("bundle-info", {})
bi["developer-id"] = "KGD"
bi["bundle-name"] = bundle
bi["apl"] = "normal"
bi["app-feature"] = "hos_normal_app"
pem = open(certfile).read()
blocks = re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pem, re.S)
bi["distribution-certificate"] = blocks[0].strip() + "\n"
d["acls"] = {"allowed-acls": ["ohos.permission.SYSTEM_FLOAT_WINDOW", "ohos.permission.WINDOW_TOPMOST"]}
d["permissions"] = {"restricted-permissions": []}
d["issuer"] = ident
d["subject"] = ident
json.dump(d, open(out, "w"), ensure_ascii=False, indent=2)
print("profile json:", out)
PY

# 2. Sign the provisioning profile with the OpenHarmony profile-release key.
"$JAVA" -jar "$SIGN_TOOL" sign-profile \
  -mode localSign \
  -keyAlias "$ROOT_PROFILE_ALIAS" -keyPwd "$ROOT_PWD" \
  -profileCertFile "$PROFILE_PEM" \
  -inFile "$SIGN_DIR/kgdplayer-profile.json" \
  -keystoreFile "$ROOT_P12" -keystorePwd "$ROOT_PWD" \
  -signAlg SHA256withECDSA \
  -outFile "$SIGN_DIR/kgdplayer.p7b" >/dev/null

# 3. Sign the HAP.
"$JAVA" -jar "$SIGN_TOOL" sign-app \
  -mode localSign \
  -keyAlias "$ALIAS" -keyPwd "$KEY_PWD" \
  -appCertFile "$SIGN_DIR/kgddesk.cer" \
  -profileFile "$SIGN_DIR/kgdplayer.p7b" \
  -inFile "$IN_HAP" \
  -keystoreFile "$SIGN_DIR/kgddesk.p12" -keystorePwd "$STORE_PWD" \
  -signAlg SHA256withECDSA \
  -compatibleVersion 20 \
  -signCode 1 \
  -outFile "$OUT_HAP" >/dev/null

# 4. Verify.
TMP_DIR="$(mktemp -d)"
"$JAVA" -jar "$SIGN_TOOL" verify-app \
  -inFile "$OUT_HAP" \
  -outCertChain "$TMP_DIR/outCertChain.cer" \
  -outProfile "$TMP_DIR/outProfile.p7b" 2>&1 | grep -i "verify" || true
rm -rf "$TMP_DIR"

ls -l "$OUT_HAP"
shasum -a 256 "$OUT_HAP"
