#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
GATE="$ROOT_DIR/src/build/test/check_toolchain_adapter.sh"

[[ -x "$GATE" ]] || {
    printf '[FAIL] missing executable toolchain adapter gate: %s\n' "$GATE" >&2
    exit 1
}

root_output="$($GATE)"
rg -Fq '[PASS] toolchain adapter active gate' <<<"$root_output"

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-toolchain-adapter-test.XXXXXX")"
negative_fixture=""
tmp_fixture=""
gc_host_fixture=""
trap 'rm -f -- "$negative_fixture" "$tmp_fixture" "$gc_host_fixture"; rm -rf -- "$tmp_dir"' EXIT
tmp_output="$(cd "$tmp_dir" && "$GATE")"
rg -Fq '[PASS] toolchain adapter active gate' <<<"$tmp_output"

fake_tools_dir="$tmp_dir/fake tools"
mkdir -p "$fake_tools_dir"
for tool_name in wasm-tools wasmtime; do
    cat >"$fake_tools_dir/$tool_name" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == --version ]]; then
    printf '%s test-version\n' "$(basename "$0")"
else
    printf '%s\n' "$@" >"$FAKE_TOOL_LOG"
fi
EOF
    chmod +x "$fake_tools_dir/$tool_name"
done

probe_output="$(
    WASM_TOOLS_BIN="$fake_tools_dir/wasm-tools" \
        WASMTIME_BIN="$fake_tools_dir/wasmtime" \
        "$ROOT_DIR/bin/do-toolchain" probe
)"
rg -Fq "\"wasm_tools\":{\"path\":\"$fake_tools_dir/wasm-tools\",\"version\":\"wasm-tools test-version\"}" <<<"$probe_output"
rg -Fq "\"wasmtime\":{\"path\":\"$fake_tools_dir/wasmtime\",\"version\":\"wasmtime test-version\"}" <<<"$probe_output"

wasm_tools_log="$tmp_dir/wasm-tools-argv.log"
WASM_TOOLS_BIN="$fake_tools_dir/wasm-tools" \
    FAKE_TOOL_LOG="$wasm_tools_log" \
    "$ROOT_DIR/bin/do-toolchain" parse-core input.wat -o output.wasm
printf '%s\n' parse input.wat -o output.wasm >"$tmp_dir/wasm-tools-expected.log"
cmp "$tmp_dir/wasm-tools-expected.log" "$wasm_tools_log"

WASM_TOOLS_BIN="$fake_tools_dir/wasm-tools" \
    FAKE_TOOL_LOG="$wasm_tools_log" \
    "$ROOT_DIR/bin/do-toolchain" print-core input.wasm -o output.wat
printf '%s\n' print input.wasm -o output.wat >"$tmp_dir/wasm-tools-expected.log"
cmp "$tmp_dir/wasm-tools-expected.log" "$wasm_tools_log"

wasmtime_log="$tmp_dir/wasmtime-argv.log"
WASMTIME_BIN="$fake_tools_dir/wasmtime" \
    FAKE_TOOL_LOG="$wasmtime_log" \
    "$ROOT_DIR/bin/do-toolchain" run-core-gc fixture.wat
printf '%s\n' run -W gc=y fixture.wat >"$tmp_dir/wasmtime-expected.log"
cmp "$tmp_dir/wasmtime-expected.log" "$wasmtime_log"

preopened_dir="$tmp_dir/compiler workspace::/workspace"
WASMTIME_BIN="$fake_tools_dir/wasmtime" \
    FAKE_TOOL_LOG="$wasmtime_log" \
    "$ROOT_DIR/bin/do-toolchain" run-core-gc compiler.cwasm \
    --allow-precompiled --dir "$preopened_dir" -- source.do result.wat
printf '%s\n' run -W gc=y --allow-precompiled --dir "$preopened_dir" compiler.cwasm source.do result.wat \
    >"$tmp_dir/wasmtime-expected.log"
cmp "$tmp_dir/wasmtime-expected.log" "$wasmtime_log"

for invalid_run in repeated_preopen malformed_option_order; do
    case "$invalid_run" in
        repeated_preopen)
            invalid_args=(run-core-gc fixture.wasm --dir /tmp/one::/one --dir /tmp/two::/two)
            ;;
        malformed_option_order)
            invalid_args=(run-core-gc fixture.wasm source.do --dir /tmp/work::/workspace)
            ;;
    esac
    if WASMTIME_BIN="$fake_tools_dir/wasmtime" \
        FAKE_TOOL_LOG="$wasmtime_log" \
        "$ROOT_DIR/bin/do-toolchain" "${invalid_args[@]}" \
        >"$tmp_dir/$invalid_run.stdout" 2>"$tmp_dir/$invalid_run.stderr"; then
        printf '[FAIL] accepted invalid run-core-gc arguments: %s\n' "$invalid_run" >&2
        exit 1
    fi
done

negative_fixture="$(mktemp "$ROOT_DIR/src/build/test/check_toolchain_adapter_negative_fixture.XXXXXX.sh")"
negative_commands=(
    '"${WASM_TOOLS_BIN}" strip input.wasm -o output.wasm'
    '"$WASM_TOOLS" embed-component input.wit input.wat imports -o output.wat'
    '"$wasm_tools" parse input.wat -o output.wasm'
    'wasm-tools validate input.wasm'
    'wasm-tools --version'
    '/opt/legacy/wasm-tools parse input.wat -o output.wasm'
    '"$old_tool" parse input.wat -o output.wasm'
)
for direct_command in "${negative_commands[@]}"; do
    if [[ "$direct_command" == '"$old_tool" parse input.wat -o output.wasm' ]]; then
        printf '%s\n' 'old_tool="/opt/legacy/wasm-tools"' "$direct_command" >"$negative_fixture"
    else
        printf '%s\n' "$direct_command" >"$negative_fixture"
    fi
    if "$GATE" >"$tmp_dir/negative.stdout" 2>"$tmp_dir/negative.stderr"; then
        printf '[FAIL] direct tool scan accepted: %s\n' "$direct_command" >&2
        exit 1
    fi
    rg -q 'active shell invokes wasm-tools (directly|through an alias)' "$tmp_dir/negative.stderr"
done
printf '%s\n' \
    'old_tool="$(command -v wasm-tools)"' \
    '"$old_tool" --version' >"$negative_fixture"
if "$GATE" >"$tmp_dir/alias.stdout" 2>"$tmp_dir/alias.stderr"; then
    printf '[FAIL] alias scan accepted a command lookup alias\n' >&2
    exit 1
fi
rg -Fq 'active shell invokes wasm-tools through an alias' "$tmp_dir/alias.stderr"
rm -f -- "$negative_fixture"

printf '%s\n' \
    'PREFIX=1 old_tool="$(command -v wasm-tools)"' \
    '"$old_tool" parse input.wat -o output.wasm' >"$negative_fixture"
if "$GATE" >"$tmp_dir/multi_alias.stdout" 2>"$tmp_dir/multi_alias.stderr"; then
    printf '[FAIL] alias scan accepted a multi-assignment command lookup alias\n' >&2
    exit 1
fi
rg -Fq 'active shell invokes wasm-tools through an alias' "$tmp_dir/multi_alias.stderr"
rm -f -- "$negative_fixture"

printf '%s\n' \
    'old_tool="$(command -v \' \
    '    wasm-tools)' \
    '"$old_tool" parse input.wat -o output.wasm' >"$negative_fixture"
if "$GATE" >"$tmp_dir/multiline_alias.stdout" 2>"$tmp_dir/multiline_alias.stderr"; then
    printf '[FAIL] alias scan accepted a multiline command lookup alias\n' >&2
    exit 1
fi
rg -Fq 'active shell invokes wasm-tools through an alias' "$tmp_dir/multiline_alias.stderr"
rm -f -- "$negative_fixture"

printf '%s\n' \
    'old_tool="$(' \
    "    printf ')'" \
    '    command -v wasm-tools' \
    ')' \
    '"$old_tool" parse input.wat -o output.wasm' >"$negative_fixture"
if "$GATE" >"$tmp_dir/quoted_paren_alias.stdout" 2>"$tmp_dir/quoted_paren_alias.stderr"; then
    printf '[FAIL] alias scan accepted a command lookup alias with a quoted parenthesis\n' >&2
    exit 1
fi
rg -Fq 'active shell invokes wasm-tools through an alias' "$tmp_dir/quoted_paren_alias.stderr"
rm -f -- "$negative_fixture"

printf '%s\n' \
    'old_tool="$(' \
    '    # command lookup comment with a closing parenthesis )' \
    '    command -v wasm-tools' \
    ')' \
    '"$old_tool" parse input.wat -o output.wasm' >"$negative_fixture"
if "$GATE" >"$tmp_dir/comment_paren_alias.stdout" 2>"$tmp_dir/comment_paren_alias.stderr"; then
    printf '[FAIL] alias scan accepted a command lookup alias with a comment parenthesis\n' >&2
    exit 1
fi
rg -Fq 'active shell invokes wasm-tools through an alias' "$tmp_dir/comment_paren_alias.stderr"
rm -f -- "$negative_fixture"

tmp_fixture="$(mktemp "$ROOT_DIR/src/build/test/tmp/check_toolchain_adapter_tmp_fixture.XXXXXX.sh")"
printf '%s\n' \
    'tmp_tool="/opt/legacy/wasm-tools"' \
    '"$tmp_tool" parse input.wat -o output.wasm' >"$tmp_fixture"
tmp_output="$($GATE)"
rg -Fq '[PASS] toolchain adapter active gate' <<<"$tmp_output"
rm -f -- "$tmp_fixture"
tmp_fixture=""

printf '%s\n' '# pinned wasm-tools 1.255.0 reference' >"$negative_fixture"
if "$GATE" >"$tmp_dir/legacy.stdout" 2>"$tmp_dir/legacy.stderr"; then
    printf '[FAIL] legacy toolchain reference was accepted\n' >&2
    exit 1
fi
rg -Fq 'active shell contains legacy toolchain references' "$tmp_dir/legacy.stderr"
rm -f -- "$negative_fixture"

gc_host_fixture="$(mktemp "$ROOT_DIR/examples/gc-p3-runtime/test_gc_marshal_cli_guard_tmp.XXXXXX_host.sh")"
printf '%s\n' 'wasmtime_bin=/opt/legacy/wasmtime' >"$gc_host_fixture"
if "$GATE" >"$tmp_dir/gc_host.stdout" 2>"$tmp_dir/gc_host.stderr"; then
    printf '[FAIL] stale GC host Wasmtime prerequisite was accepted\n' >&2
    exit 1
fi
rg -Fq 'active GC host scripts contain stale Wasmtime CLI prerequisites' "$tmp_dir/gc_host.stderr"
rm -f -- "$gc_host_fixture"
gc_host_fixture=""

fd_bin="$tmp_dir/fd-bin"
mkdir -p "$fd_bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 2' >"$fd_bin/fd"
chmod +x "$fd_bin/fd"
if PATH="$fd_bin:$PATH" "$GATE" >"$tmp_dir/fd.stdout" 2>"$tmp_dir/fd.stderr"; then
    printf '[FAIL] adapter gate swallowed an fd execution failure\n' >&2
    exit 1
fi
rg -Fq 'alias file scan failed' "$tmp_dir/fd.stderr"

fake_bin="$tmp_dir/fake-bin"
mkdir -p "$fake_bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 2' >"$fake_bin/rg"
chmod +x "$fake_bin/rg"
if PATH="$fake_bin:$PATH" "$GATE" >"$tmp_dir/rg.stdout" 2>"$tmp_dir/rg.stderr"; then
    printf '[FAIL] adapter gate swallowed an rg execution failure\n' >&2
    exit 1
fi
rg -Fq 'raw command scan failed' "$tmp_dir/rg.stderr"

printf '[PASS] toolchain adapter gate test\n'
