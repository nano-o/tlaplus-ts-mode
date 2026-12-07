#!/bin/sh
set -eu

test_dir=$(CDPATH='' cd -P "$(dirname "$0")" && pwd -P)
builder="$test_dir/../tools/tlaplus-pdf-build"
work=$(mktemp -d "${TMPDIR:-/tmp}/tlaplus-pdf-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM

project='Only a TLA file'
mkdir "$work/$project"
cat > "$work/$project/Foo.tla" <<'EOF'
---------------------------- MODULE Foo ----------------------------
(* This explanatory paragraph is
   written on two TLA source lines. *)
EXTENDS Naturals
CONSTANT x

Property ==
    /\ x + x + x + x + x + x + x + x = x + x + x + x + x + x + x + x
    /\ x * x * x * x * x * x * x * x > 0
====================================================================
EOF
cp "$work/$project/Foo.tla" "$work/original.tla"
(
    cd "$work"
    "$builder" "$project/Foo.tla"
) > "$work/build.log" 2>&1 || {
    cat "$work/build.log" >&2
    exit 1
}
cmp "$work/$project/Foo.tla" "$work/original.tla"

output="$work/$project/pdf/Foo"
for suffix in pdf tex synctex.gz tla-map; do
    test -s "$output.$suffix"
done

check_path() {
    source_line=$1
    expected_source=$2
    tex_line=$(awk -v line="$source_line" '$1 <= line && line <= $2 { print $3 }' "$output.tla-map")
    hit=$(synctex view -i "$tex_line:0:$output.tex" -o "$output.pdf")
    point=$(printf '%s\n' "$hit" | awk -F: '
        /^Page:/ { page = $2 }
        /^x:/ { x = $2 }
        /^y:/ { printf "%d:%.3f:%.3f", page, x + 25, $2 - 2; exit }
    ')
    test -n "$point"
    edit=$(synctex edit -o "$point:$output.pdf")
    printf '%s\n' "$edit" | grep -q '^Input:Foo\.tex$'
    inverse_line=$(printf '%s\n' "$edit" | awk -F: '/^Line:/ { print $2; exit }')
    actual_source=$(awk -v line="$inverse_line" '$3 <= line && line <= $4 { print $1 }' "$output.tla-map")
    test "$actual_source" = "$expected_source"
}

check_path 3 2
check_path 8 8
check_path 9 9
test -z "$(awk '$1 <= 6 && 6 <= $2 { print $3 }' "$output.tla-map")"

mkdir "$work/before"
cp "$output.pdf" "$output.tex" "$output.synctex.gz" "$output.tla-map" "$work/before/"
cat > "$work/$project/Foo.tla" <<'EOF'
---------------------------- MODULE Foo ----------------------------
\* `^\undefinedTlATeXTestCommand^'
Property == TRUE
====================================================================
EOF
if "$builder" "$work/$project/Foo.tla" > "$work/failed.log" 2>&1; then
    printf '%s\n' 'Expected pdfLaTeX to reject the invalid TeX comment.' >&2
    exit 1
fi
grep -q '^pdfLaTeX failed ' "$work/failed.log"
for suffix in pdf tex synctex.gz tla-map; do
    cmp "$output.$suffix" "$work/before/Foo.$suffix"
done
test -z "$(find "$work/$project" -type d -name '.tlaplus-pdf.*' -print)"

mkdir "$work/fresh"
cp "$work/$project/Foo.tla" "$work/fresh/Foo.tla"
if "$builder" "$work/fresh/Foo.tla" > "$work/fresh-failed.log" 2>&1; then
    printf '%s\n' 'Expected the fresh build with invalid TeX to fail.' >&2
    exit 1
fi
test ! -d "$work/fresh/pdf"
test -z "$(find "$work/fresh" -type d -name '.tlaplus-pdf.*' -print)"

printf '%s\n' 'Standalone PDF build, bidirectional SyncTeX, and failure recovery passed.'
