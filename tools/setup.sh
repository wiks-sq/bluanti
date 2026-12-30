#!/usr/bin/env bash
# Builds the LuaJIT library that bluanti links, from a pinned commit. Needs git, make and a C compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=v2.1-20250117
commit=93162f34e7424cd0ea3c4046a9ffacce621626bc
out=vendor/luajit
if [[ -f $out/lib/libluajit-5.1.a && $(cat "$out/COMMIT" 2>/dev/null) == "$commit" ]]; then echo "setup: ok"; exit; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone --quiet --depth 1 --branch "$tag" https://github.com/openresty/luajit2 "$tmp/src" 2>/dev/null
got=$(git -C "$tmp/src" rev-parse HEAD)
[[ $got == "$commit" ]] || { echo "LuaJIT $tag is now $got, expected $commit" >&2; exit 1; }
make -C "$tmp/src" -j"$(nproc)" BUILDMODE=static CFLAGS=-fPIC >"$tmp/log" 2>&1 || { tail -20 "$tmp/log" >&2; exit 1; }
mkdir -p "$out/lib" "$out/include"
cp "$tmp/src/src/libluajit.a" "$out/lib/libluajit-5.1.a"
cp "$tmp"/src/src/{lua.h,lauxlib.h,lualib.h,luaconf.h,luajit.h} "$out/include/"
cp "$tmp/src/COPYRIGHT" "$out/"
echo "$commit" >"$out/COMMIT"
echo "setup: ok"
