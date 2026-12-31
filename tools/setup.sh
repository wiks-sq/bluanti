#!/usr/bin/env bash
# Fetches what bluanti is built with, from pinned commits: Blood's SQLite package with a patch, and LuaJIT.
# Needs git, make and a C compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Luanti leaves out a comma in the schema of its accounts. SQLite accepts that, the package does not without the patch.
tag=v0.0.28
commit=c3b7430d145ebedb7248e0b92a86780d14c8c211
out=vendor/bsqlite
state="$commit $(sha256sum tools/bsqlite.patch | cut -d ' ' -f 1)"
if [[ $(cat "$out/COMMIT" 2>/dev/null) != "$state" ]]; then
  git clone --quiet --depth 1 --branch "$tag" --filter=blob:none --sparse https://github.com/anomalyco/blood "$tmp/blood" 2>/dev/null
  got=$(git -C "$tmp/blood" rev-parse HEAD)
  [[ $got == "$commit" ]] || { echo "blood $tag is now $got, expected $commit" >&2; exit 1; }
  git -C "$tmp/blood" sparse-checkout set pkg/bsqlite
  new=$tmp/blood/pkg/bsqlite
  patch --quiet --directory "$new" --strip 1 < tools/bsqlite.patch
  # Its tests need packages that nothing else here does.
  find "$new" -name '*_tests.blood' -delete
  sed -i '/test_caps:/d; /test_deps:/d' "$new/package.blood"
  cp "$tmp/blood/LICENSE" "$new/"
  echo "$state" > "$new/COMMIT"
  rm -rf "$out"; mkdir -p vendor; mv "$new" "$out"
fi

tag=v2.1-20250117
commit=93162f34e7424cd0ea3c4046a9ffacce621626bc
out=vendor/luajit
if [[ -f $out/lib/libluajit-5.1.a && $(cat "$out/COMMIT" 2>/dev/null) == "$commit" ]]; then echo "setup: ok"; exit; fi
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
