set -e
cd "$(dirname "$0")"; BT=$(ls -d $ANDROID_HOME/build-tools/3* | sort -V | tail -1); AJ=$(ls -d $ANDROID_HOME/platforms/android-3[5-9]*/android.jar | sort -V | tail -1)
echo $BT $AJ; rm -rf out; mkdir -p out/c
javac --release 11 -nowarn -encoding UTF-8 -cp $AJ -d out/c src/*.java ../packages/bandeau/android/src/main/java/fr/louis/bandeau/{Bandeau,FinBandeauJob}.java
$BT/d8 --min-api 26 --lib $AJ --output out $(find out/c -name '*.class')
$BT/aapt2 link -o out/a.apk -I $AJ --manifest AndroidManifest.xml
(cd out && zip -q a.apk classes.dex)
[ -f ~/k ] || keytool -genkeypair -keystore ~/k -storepass android -alias a -dname CN=a -keyalg RSA -validity 99
$BT/zipalign -f 4 out/a.apk out/b.apk; $BT/apksigner sign --ks ~/k --ks-pass pass:android out/b.apk; ls -l out/b.apk
