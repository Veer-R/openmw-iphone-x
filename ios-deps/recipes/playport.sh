# Playport: native Steam client in Swift (sign-in, licenses, depots, manifests and chunks from Steam's CDN, the
# resumable install engine), used by the setup assistant's "Download from Steam" (SQ019). Two Swift packages of the
# repository, compiled with swiftc into static frameworks like melo-controller: ContentKit (install engine, codecs,
# HTTP, secrets) and SteamClientKit (re-exports ContentKit). Foundation, Darwin and Security only. Always optimized:
# unoptimized, the pure-Swift chunk pipeline is CPU-bound on a phone. About 2 min per slice.
DEP_ARTIFACTS=(ContentKit SteamClientKit)
DEP_LICENSES=(LICENSE LICENSE-EXCEPTION.md)  # GPL-3.0-or-later + its section 7 permission
PLAYPORT_COMMIT=66458c8a7a5a95aed9b988155c7771a502777371  # tag v0.5.0

playport_download() {
    fetch "https://github.com/playportdev/playport/archive/$PLAYPORT_COMMIT.tar.gz" \
        05582ee84fa3d0f2ed9562c401d27bb98f3b7128d9bcdf354103afab312a35f4
}

# Builds one package's sources into the static framework <module>.framework in TARGET_DIR (after target_env).
playport_module() {  # <module> <sources dir>
    local module=$1 fw="$TARGET_DIR/$1.framework"
    rm -rf "$fw" && mkdir -p "$fw/Modules/$module.swiftmodule"
    # module interface named by the triple without the OS version (arm64-apple-ios[-simulator]); the binary module
    # beside it in TARGET_DIR only serves SteamClientKit's build; no build paths in the app binary
    xcrun -sdk "$SDK" swiftc -target "$TRIPLE" -sdk "$SDK_PATH" -module-name "$module" -swift-version 6 \
        -parse-as-library -O -whole-module-optimization -enable-library-evolution \
        -file-prefix-map "$(dirname "$DEPS_DIR")/=" \
        -I "$TARGET_DIR/modules" \
        -emit-library -static -o "$fw/$module" \
        -emit-module -emit-module-path "$TARGET_DIR/modules/$module.swiftmodule" \
        -emit-module-interface-path "$fw/Modules/$module.swiftmodule/${TRIPLE/$MIN_IOS/}.swiftinterface" \
        -module-cache-path "$TARGET_DIR/module-cache" \
        $(find "$2" -name '*.swift' | sort)
    plutil -create xml1 "$fw/Info.plist"
    plutil -insert CFBundleExecutable -string "$module" "$fw/Info.plist"
    plutil -insert CFBundleIdentifier -string "dev.playport.$module" "$fw/Info.plist"
    plutil -insert CFBundleName -string "$module" "$fw/Info.plist"
    plutil -insert CFBundlePackageType -string FMWK "$fw/Info.plist"
    plutil -insert MinimumOSVersion -string "$MIN_IOS" "$fw/Info.plist"
}

playport_build() {  # <simulator|device>
    prepare_source "$PLAYPORT_COMMIT.tar.gz"
    target_env "$1"
    local src="$BUILD_DIR/playport/src/app" stamp
    # the source only changes through prepare_source, which removes the build output
    stamp="$SDK_PATH $MIN_IOS"
    [ -f "$TARGET_DIR/SteamClientKit.framework/SteamClientKit" ] \
        && [ "$(cat "$TARGET_DIR/.built" 2>/dev/null)" = "$stamp" ] && return
    rm -rf "$TARGET_DIR" && mkdir -p "$TARGET_DIR/modules"
    playport_module ContentKit "$src/ContentKit/Sources/ContentKit"
    playport_module SteamClientKit "$src/SteamClient/Sources/SteamClientKit"
    rm -rf "$TARGET_DIR/module-cache" "$TARGET_DIR/modules"
    echo "$stamp" > "$TARGET_DIR/.built"
}

playport_xcframework() {
    xcframework ContentKit ContentKit.framework
    xcframework SteamClientKit SteamClientKit.framework
}
