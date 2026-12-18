#!/bin/bash
source common.sh
set_keys
install_deps
sudo dpkg --add-architecture i386; sudo apt-get update; sudo apt-get install -y libgcc-s1:i386

fetch_chromium
sync_chromium
./build/install-build-deps.sh --no-prompt

source $SCRIPT_DIR/patch.sh
cp $SCRIPT_DIR/args.gn out/Default/args.gn
gn gen out/Default # gn args out/Default; echo 'treat_warnings_as_errors = false' >> out/Default/args.gn
mkdir -p out/tmp out/release

sed -i 's/target_cpu = "arm"/target_cpu = "arm64"/' out/Default/args.gn
autoninja -C out/Default chrome_public_apk chrome_public_bundle
mv $(find out/Default/apks -name 'Chrome*.apk') out/tmp/$VERSION-arm64-v8a.apk
mv $(find out/Default/apks -name 'Chrome*.aab') out/tmp/$VERSION-arm64-v8a.aab
df -h .; du -sh out/Default || true
sed -i 's/target_cpu = "arm64"/target_cpu = "x64"/' out/Default/args.gn
autoninja -C out/Default chrome_public_apk
mv $(find out/Default/apks -name 'Chrome*.apk') out/tmp/$VERSION-x86_64.apk
# universal = arm64 apk + lib/x86_64 from x64 apk
mkdir -p out/tmp/universal && cd out/tmp/universal
unzip -q ../$VERSION-arm64-v8a.apk
rm -rf META-INF
unzip -q -o ../$VERSION-x86_64.apk 'lib/x86_64/*' || true
ls lib/
zip -qr ../$VERSION-universal.apk .
cd ../../..
ls -lh out/tmp/

export PATH=$PWD/third_party/jdk/current/bin/:$PATH
export ANDROID_HOME=$PWD/third_party/android_sdk/public
sign_apk out/tmp/$VERSION-x86_64.apk out/release/$VERSION-x86_64.apk
sign_apk out/tmp/$VERSION-universal.apk out/release/$VERSION-universal.apk
sign_apk out/tmp/$VERSION-arm64-v8a.apk out/release/$VERSION-arm64-v8a.apk
sign_aab out/tmp/$VERSION-arm64-v8a.aab out/release/$VERSION-arm64-v8a.aab
rm -rf $SCRIPT_DIR/keys
