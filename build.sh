#!/bin/bash
set -Eeuo pipefail

export GIT_AUTHOR_NAME="Titanium Build"
export GIT_AUTHOR_EMAIL="titanium-build@localhost"
export GIT_COMMITTER_NAME="Titanium Build"
export GIT_COMMITTER_EMAIL="titanium-build@localhost"

source common.sh
set -Eeuo pipefail

require_file() {
    if [ ! -s "$1" ]; then
        echo "Missing required file: $1" >&2
        exit 1
    fi
}

ensure_filter_list() {
    local filter_dir="titanium/android_config/filter_lists"
    local filter_file="$filter_dir/filter_lists_easylist.txt"
    if [ ! -d "$filter_dir" ]; then
        echo "Missing $filter_dir: Vanadium main patches were not applied" >&2
        exit 1
    fi
    if [ ! -s "$filter_file" ]; then
        python3 "$SCRIPT_DIR/vanadium/tools/filter_lists/filter_list_download.py" \
            --output "$filter_file" \
            --urls \
            "https://easylist-downloads.adblockplus.org/antiadblockfilters.txt" \
            "https://easylist.to/easylist/easylist.txt" \
            "https://easylist.to/easylist/easyprivacy.txt"
    fi
    require_file "$filter_file"
}

ensure_subproject_patches() {
    if ! grep -q 'target_os == "android"' v8/gni/v8.gni || \
       ! grep -q 'v8_current_cpu == "arm"' v8/BUILD.gn; then
        python3 "$SCRIPT_DIR/vanadium/tools/common/apply_subprojects_patches.py" \
            --base_patch_dir "$SCRIPT_DIR/vanadium/subprojects_patches" \
            --src_dir "$PWD"
    fi
    grep -q 'target_os == "android"' v8/gni/v8.gni
    grep -q 'v8_current_cpu == "arm"' v8/BUILD.gn
}

ensure_extension_dist() {
    local dist_dir="$SCRIPT_DIR/extensions/dist"
    if [ ! -s "$dist_dir/BUILD.gn" ] || \
       [ ! -s "$dist_dir/bundled.json" ] || \
       [ ! -s "$dist_dir/titanium.crx" ]; then
        python3 "$SCRIPT_DIR/extensions/bundle.py" \
            "$dist_dir" \
            titanium \
            "https://github.com/jqssun/android-titanium-extension/releases/latest/download/titanium.crx"
    fi
    require_file "$dist_dir/BUILD.gn"
    require_file "$dist_dir/bundled.json"
    require_file "$dist_dir/titanium.crx"
}

move_one() {
    local pattern="$1"
    local destination="$2"
    local matches=()
    mapfile -d '' matches < <(find out/Default/apks -maxdepth 1 -type f -name "$pattern" -print0)
    if [ "${#matches[@]}" -ne 1 ]; then
        echo "Expected exactly one $pattern, found ${#matches[@]}" >&2
        printf '%s\n' "${matches[@]}" >&2
        exit 1
    fi
    mv "${matches[0]}" "$destination"
    require_file "$destination"
}

set_keys
install_deps
sudo dpkg --add-architecture i386
sudo apt-get update
sudo apt-get install -y libgcc-s1:i386

fetch_chromium
sync_chromium
./build/install-build-deps.sh --no-prompt

if [ ! -d titanium ]; then
    echo "Missing titanium directory: Vanadium main patches were not applied" >&2
    exit 1
fi
ensure_filter_list
ensure_subproject_patches
ensure_extension_dist

source "$SCRIPT_DIR/patch.sh"
mkdir -p out/Default out/tmp out/release
cp "$SCRIPT_DIR/args.gn" out/Default/args.gn
grep -q '^target_cpu = "arm64"$' out/Default/args.gn
grep -q '^v8_enable_drumbrake = true$' out/Default/args.gn
gn gen out/Default

autoninja -C out/Default chrome_public_apk chrome_public_bundle
move_one 'Chrome*.apk' "out/tmp/$VERSION-arm64-v8a.apk"
move_one 'Chrome*.aab' "out/tmp/$VERSION-arm64-v8a.aab"
df -h .
du -sh out/Default || true

sed -i 's/target_cpu = "arm64"/target_cpu = "x64"/' out/Default/args.gn
grep -q '^target_cpu = "x64"$' out/Default/args.gn
gn gen out/Default
autoninja -C out/Default chrome_public_apk
move_one 'Chrome*.apk' "out/tmp/$VERSION-x86_64.apk"

export PATH="$PWD/third_party/jdk/current/bin/:$PATH"
export ANDROID_HOME="$PWD/third_party/android_sdk/public"

rm -rf out/tmp/universal
mkdir -p out/tmp/universal
unzip -q "out/tmp/$VERSION-arm64-v8a.apk" -d out/tmp/universal
rm -rf out/tmp/universal/META-INF
unzip -q -o "out/tmp/$VERSION-x86_64.apk" 'lib/x86_64/*' -d out/tmp/universal
test -d out/tmp/universal/lib/arm64-v8a
test -d out/tmp/universal/lib/x86_64
test ! -e out/tmp/universal/lib/armeabi-v7a
(
    cd out/tmp/universal
    zip -qr "../$VERSION-universal.apk" .
)
require_file "out/tmp/$VERSION-universal.apk"
unzip -Z1 "out/tmp/$VERSION-universal.apk" > out/tmp/universal-list.txt
grep -q '^lib/arm64-v8a/' out/tmp/universal-list.txt
grep -q '^lib/x86_64/' out/tmp/universal-list.txt
if grep -q '^lib/armeabi-v7a/' out/tmp/universal-list.txt; then
    echo "Universal APK unexpectedly contains armeabi-v7a" >&2
    exit 1
fi

zipalign="$(find "$ANDROID_HOME/build-tools" -type f -name zipalign | sort | tail -n 1)"
test -x "$zipalign"
"$zipalign" -f -p 4 \
    "out/tmp/$VERSION-universal.apk" \
    "out/tmp/$VERSION-universal-aligned.apk"
mv "out/tmp/$VERSION-universal-aligned.apk" "out/tmp/$VERSION-universal.apk"
"$zipalign" -c -v 4 "out/tmp/$VERSION-universal.apk"

ls -lh out/tmp/
sign_apk "out/tmp/$VERSION-x86_64.apk" "out/release/$VERSION-x86_64.apk"
sign_apk "out/tmp/$VERSION-universal.apk" "out/release/$VERSION-universal.apk"
sign_apk "out/tmp/$VERSION-arm64-v8a.apk" "out/release/$VERSION-arm64-v8a.apk"
sign_aab "out/tmp/$VERSION-arm64-v8a.aab" "out/release/$VERSION-arm64-v8a.aab"

"$apksigner" verify --verbose "out/release/$VERSION-x86_64.apk"
"$apksigner" verify --verbose "out/release/$VERSION-universal.apk"
"$apksigner" verify --verbose "out/release/$VERSION-arm64-v8a.apk"
jarsigner -verify "out/release/$VERSION-arm64-v8a.aab"

release_count="$(find out/release -maxdepth 1 -type f \( -name '*.apk' -o -name '*.aab' \) | wc -l)"
if [ "$release_count" -ne 4 ]; then
    echo "Expected exactly 4 release artifacts, found $release_count" >&2
    exit 1
fi
ls -lh out/release/
rm -rf "$SCRIPT_DIR/keys"
