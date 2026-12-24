#!/bin/sh
set -eu
cd "$(dirname "$0")"

app="$PWD/build/ModelSlider.app"
./build.sh
pkill -x ModelSlider || [ "$?" -eq 1 ]

check_dir=$(mktemp -d)
trap 'rm -rf "$check_dir"' EXIT
open -n "$app" --args --accessibility-check "$check_dir/result"
for attempt in $(seq 1 60); do
    [ -s "$check_dir/result" ] && break
    sleep 0.05
done
open -n "$app"
case "$(cat "$check_dir/result" 2>/dev/null || true)" in
    granted) echo "ModelSlider launched with Accessibility access." ;;
    denied) echo "Accessibility was denied for $app. Enable this exact app in System Settings." >&2; exit 1 ;;
    *) echo "ModelSlider did not return an Accessibility check result." >&2; exit 1 ;;
esac
