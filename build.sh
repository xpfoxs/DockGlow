#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}"

no_bump=false
while (( $# > 0 )); do
    case "$1" in
        --no-bump)
            no_bump=true
            ;;
        *)
            print -u2 "用法: ./build.sh [--no-bump]"
            exit 2
            ;;
    esac
    shift
done

semver_re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$'

if [[ -n "${APP_VERSION:-}" ]]; then
    version="${APP_VERSION#v}"
    if [[ ! "$version" =~ $semver_re ]]; then
        print -u2 "错误: APP_VERSION 格式无效 ($APP_VERSION)"
        exit 1
    fi
else
    if [[ ! -f "$PWD/VERSION" ]]; then
        print -u2 "错误: 未找到 $PWD/VERSION"
        exit 1
    fi
    version="$(tr -d '[:space:]' < "$PWD/VERSION")"
    version="${version#v}"
    if [[ ! "$version" =~ $semver_re ]]; then
        print -u2 "错误: VERSION 文件格式无效 ($version)"
        exit 1
    fi

    if [[ "$no_bump" == false && "${CI:-}" != "true" ]]; then
        if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            print -u2 "错误: 含预发布后缀的版本号 ($version) 不支持自动递增，请使用 --no-bump 或直接更新 VERSION"
            exit 1
        fi
        IFS='.' read -r major minor patch <<< "$version"
        version="${major}.${minor}.$((patch + 1))"
        printf '%s\n' "$version" > "$PWD/VERSION"
    fi
fi

bundle_version="${version%%-*}"

app="$PWD/build/DockGlow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconset="$PWD/build/DockGlow.iconset"
swift Assets/DrawAppIcon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/DockGlow.icns"
cp Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $bundle_version" "$app/Contents/Info.plist"
arch="$(uname -m)"
swiftc -O -target "${arch}-apple-macos13.0" Sources/*.swift -o "$app/Contents/MacOS/DockGlow"
codesign --force --sign - "$app"
echo "Built DockGlow v${version} (${bundle_version})"
echo "$app"
