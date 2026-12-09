#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_TMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
SOURCE="$WORK_TMP/family-photo-minicpm"
rm -rf "$SOURCE"
git init "$SOURCE"
git -C "$SOURCE" remote add origin https://github.com/OpenBMB/MiniCPM-V-Apps.git
git -C "$SOURCE" fetch --depth 1 origin fa9d837e3d38dfde7a9484ec1cc6bc2e5bc9b420
git -C "$SOURCE" checkout --detach FETCH_HEAD
git -C "$SOURCE" submodule update --init --depth 1 llama.cpp-omni
test "$(git -C "$SOURCE/llama.cpp-omni" rev-parse HEAD)" = 96bbf61710d44421ea54e63f5194f9b17c20d877
python3 "$ROOT/.github/scripts/patch-local-vision-allocation.py" "$SOURCE/llama.cpp-omni" "$WORK_TMP/allocation-patch.json"
python3 "$ROOT/ios/RuntimeTests/test-local-vision-allocation.py" "$SOURCE/llama.cpp-omni" "$WORK_TMP/allocation-test"
python3 "$ROOT/.github/scripts/patch-local-prefill-read-cache.py" "$SOURCE/llama.cpp-omni" "$WORK_TMP/read-cache-patch.json"
clang++ -std=c++17 -pthread -fsanitize=address,undefined -I"$SOURCE/llama.cpp-omni/src" "$ROOT/ios/RuntimeTests/PrefillReadCacheHarness.cpp" -o "$WORK_TMP/read-cache-test"
"$WORK_TMP/read-cache-test"
DEST="$ROOT/ios/LocalScreeningFramework"
mkdir -p "$DEST"
if [[ ! -d "$DEST/llama.xcframework" ]]; then
    MINIMAL_MODE=ios-device bash "$SOURCE/scripts/build_xcframework.sh"
    cp -R "$SOURCE/MiniCPM-V-demo/thirdparty/llama.xcframework" "$DEST/"
fi
BRIDGE="$ROOT/ios/FamilyPhotoAssistant/LocalCaption/Upstream"
mkdir -p "$BRIDGE"
for file in MBMtmd.h MBMtmd.mm MBPrewarmTable.h; do
    cp "$SOURCE/MiniCPM-V-demo/MTMDWrapper/Bridge/$file" "$BRIDGE/$file"
done
cp "$SOURCE/LICENSE" "$ROOT/ios/FamilyPhotoAssistant/LocalCaption/ThirdParty-NOTICES.txt"
python3 "$ROOT/.github/scripts/patch-local-vision-ubatch.py" "$BRIDGE" "$BRIDGE/bridge-ubatch-patch.json"
python3 "$ROOT/ios/RuntimeTests/test-local-vision-ubatch.py" "$BRIDGE" "$WORK_TMP/ubatch-test"
python3 "$ROOT/.github/scripts/patch-local-screen-session.py" "$BRIDGE"
python3 "$ROOT/ios/RuntimeTests/test-local-screen-session.py" "$WORK_TMP/session-test" "$BRIDGE"
