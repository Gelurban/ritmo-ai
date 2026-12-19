#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
output="$root/dist"
unsigned=false
tests=true
profile=

usage() {
    echo "Uso: $0 [--unsigned] [--output directorio] [--skip-tests] [--notarize-profile perfil]"
    echo "Solo --notarize-profile envía el DMG a Apple. Por defecto se requiere firma."
}

fail() { echo "$*" >&2; exit 1; }

while (( $# )); do
    case "$1" in
        --unsigned) unsigned=true ;;
        --skip-tests) tests=false ;;
        --output|--notarize-profile)
            [[ -n ${2:-} && $2 != -* ]] || fail "Falta el valor de $1."
            if [[ $1 == --output ]]; then output=$2; else profile=$2; fi
            shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done
if $unsigned && [[ -n $profile ]]; then fail "La notarización requiere firma."; fi
if ! $unsigned && [[ ! -f $root/Mac/Config/Local.xcconfig ]]; then
    [[ -n ${RITMO_TEAM_ID:-} && -n ${RITMO_APP_GROUP:-} ]] ||
        fail "Configura Local.xcconfig o el equipo y App Group, o usa --unsigned."
fi

mkdir -p "$output"
output=$(cd "$output" && pwd)
cd "$root"
work=$(mktemp -d "${TMPDIR:-/tmp}/ritmo-package.XXXXXXXX")
mounted=false
cleanup() {
    if $mounted; then hdiutil detach "$work/mount" -quiet || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

if command -v xcodegen >/dev/null; then (cd Mac && xcodegen generate); fi
[[ -f Mac/Ritmo.xcodeproj/project.pbxproj ]] || fail "Falta el proyecto. Instala XcodeGen."
project=(-project Mac/Ritmo.xcodeproj -scheme RitmoMac -destination 'platform=macOS')
if $tests; then
    swift test
    (cd Server && npm test)
    xcodebuild "${project[@]}" CODE_SIGNING_ALLOWED=NO test
fi

signing=(CODE_SIGNING_ALLOWED=YES ENABLE_HARDENED_RUNTIME=YES)
if $unsigned; then
    signing=(CODE_SIGNING_ALLOWED=NO RITMO_TEAM_ID= RITMO_APP_GROUP=group.app.ritmo.shared RITMO_BUNDLE_ID_PREFIX=app.ritmo)
else
    for key in RITMO_TEAM_ID RITMO_APP_GROUP RITMO_BUNDLE_ID_PREFIX RITMO_APP_PROVISIONING_PROFILE RITMO_WIDGET_PROVISIONING_PROFILE; do
        if [[ -n ${!key:-} ]]; then signing+=("$key=${!key}"); fi
    done
    if [[ -n $profile ]]; then
        signing+=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp)
    fi
fi

# Keep Xcode's signing details out of terminal logs and the image.
echo "Compilando RitmoMac y RitmoWidgets en Release…"
if ! xcodebuild "${project[@]}" -configuration Release -derivedDataPath "$work/build" \
        "${signing[@]}" SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_GENERATE_DEBUGGING_SYMBOLS=NO \
        DEBUG_INFORMATION_FORMAT= 'OTHER_LDFLAGS=$(inherited) -Wl,-S' build >"$work/build.log" 2>&1; then
    grep -E '\.swift:[0-9]+:[0-9]+: error:' "$work/build.log" >&2 || true
    fail "Error al compilar Release. Revisa la configuración y los perfiles en Xcode."
fi
mkdir "$work/image"
app="$work/image/Ritmo.app"
widget="$app/Contents/PlugIns/RitmoWidgets.appex"
ditto --noextattr --noqtn "$work/build/Build/Products/Release/Ritmo.app" "$app"
[[ -x $app/Contents/MacOS/Ritmo && -x $widget/Contents/MacOS/RitmoWidgets ]] ||
    fail "Falta la app o la extensión embebida."

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
if ! $unsigned; then
    group=$(plist "$app/Contents/Info.plist" RitmoAppGroup)
    [[ -n $group ]] || fail "Falta el App Group."
    for product in "$widget" "$app"; do
        codesign --verify --deep --strict "$product"
        codesign -dvv "$product" 2>"$work/signature"
        grep -Eq 'flags=.*\(.*runtime.*\)' "$work/signature" || fail "Falta Hardened Runtime."
        grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' "$work/signature" || fail "Falta el equipo de firma."
        team=$(grep '^TeamIdentifier=' "$work/signature")
        [[ ${previousTeam:-$team} == "$team" ]] || fail "Los equipos de firma no coinciden."
        previousTeam=$team
        codesign -d --entitlements - --xml "$product" >"$work/entitlements.plist" 2>/dev/null
        [[ $(plist "$product/Contents/Info.plist" RitmoAppGroup) == "$group" &&
           $(plist "$work/entitlements.plist" com.apple.security.application-groups:0) == "$group" &&
           $(plist "$work/entitlements.plist" com.apple.security.app-sandbox) == true &&
           $(plist "$work/entitlements.plist" com.apple.security.network.client) == true ]] ||
            fail "Entitlements incorrectos para la app o la extensión."
        if [[ -n $profile ]]; then
            grep -q '^Authority=Developer ID Application:' "$work/signature" || fail "Se requiere Developer ID Application."
        fi
    done
fi

Scripts/verify-privacy.sh "$app"
if ! $unsigned && [[ -z $profile && -f $app/Contents/embedded.provisionprofile ]]; then
    echo "Aviso: este paquete firmado con perfil de desarrollo incluye embedded.provisionprofile; úsalo solo en tus propios Mac." >&2
fi
ln -s /Applications "$work/image/Applications"
dmg="$work/Ritmo.dmg"
hdiutil create -quiet -volname Ritmo -srcfolder "$work/image" -format UDZO "$dmg"
if [[ -n $profile ]]; then
    # Sign with the same leaf certificate as the application.
    codesign -d --extract-certificates="$work/cert" "$app" 2>/dev/null
    identity=$(shasum -a 1 "$work/cert0" | cut -d' ' -f1)
    codesign --sign "$identity" --timestamp "$dmg"
    codesign --verify --strict "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --output-format plist >"$work/notary.plist"
    [[ $(plist "$work/notary.plist" status) == Accepted ]] || fail "Apple no ha aceptado el DMG."
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature "$dmg"
fi

hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/mount" "$dmg"
mounted=true
installed="$work/mount/Ritmo.app"
[[ $(readlink "$work/mount/Applications") == /Applications &&
   -x $installed/Contents/PlugIns/RitmoWidgets.appex/Contents/MacOS/RitmoWidgets ]] ||
    fail "El DMG no contiene la extensión o el enlace a Aplicaciones."
if [[ -n $profile ]]; then spctl --assess --type execute "$installed"; fi
hdiutil detach -quiet "$work/mount"
mounted=false
(cd "$work" && shasum -a 256 Ritmo.dmg > Ritmo.dmg.sha256)

if [[ -e $output/Ritmo.app ]]; then
    [[ ! -L $output/Ritmo.app && -x $output/Ritmo.app/Contents/MacOS/Ritmo ]] ||
        fail "Elige un directorio de salida sin un Ritmo.app ajeno."
    mv "$output/Ritmo.app" "$work/previous.app"
fi
mv "$app" "$dmg" "$dmg.sha256" "$output/"
(cd "$output" && shasum -a 256 -c Ritmo.dmg.sha256)
echo "Paquete local en $output"
