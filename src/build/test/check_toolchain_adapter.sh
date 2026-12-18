#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TOOLCHAIN_BIN="$ROOT_DIR/bin/do-toolchain"

if [[ ! -x "$TOOLCHAIN_BIN" ]]; then
    printf '[FAIL] missing do-toolchain executable: %s\n' "$TOOLCHAIN_BIN" >&2
    exit 1
fi

probe_output="$(
    cd "$ROOT_DIR"
    "$TOOLCHAIN_BIN" probe
)" || {
    printf '[FAIL] do-toolchain probe failed\n' >&2
    exit 1
}

for marker in '"schema":1' '"resolution":"environment-or-PATH"' '"wasm_tools":' '"wasmtime":'; do
    if [[ "$probe_output" != *"$marker"* ]]; then
        printf '[FAIL] toolchain probe missing marker: %s\n' "$marker" >&2
        exit 1
    fi
done

scan_args=(
    --glob '*.sh'
    --glob '!**/tmp/**'
    --glob '!test_wasm_tools_current_only.sh'
    --glob '!check_toolchain_adapter.sh'
    --glob '!check_toolchain_adapter_test.sh'
)

run_rg_no_match() {
    local output
    local status

    if output="$(rg "$@")"; then
        printf '%s' "$output"
        return 0
    else
        status=$?
    fi

    if [[ "$status" -eq 1 ]]; then
        return 0
    fi

    printf '[FAIL] raw command scan failed (rg exit %d)\n' "$status" >&2
    return "$status"
}

if ! stale_config_refs="$(run_rg_no_match -n \
    -e 'DO_TOOLCHAIN_LOCK' \
    -e 'toolchain\.lock\.json' \
    --glob '!check_toolchain_adapter.sh' \
    --glob '!check_toolchain_adapter_test.sh' \
    --hidden \
    "$ROOT_DIR/src" "$ROOT_DIR/examples" "$ROOT_DIR/docs" "$ROOT_DIR/README.md" "$ROOT_DIR/AGENTS.md" "$ROOT_DIR/CHANGELOG.md")"; then
    exit 1
fi
if [[ -n "$stale_config_refs" ]]; then
    printf '[FAIL] repository contains removed toolchain configuration references:\n%s\n' "$stale_config_refs" >&2
    exit 1
fi

wasm_tools_command='(?:[^[:space:];|()=]*wasm-tools|\$(?:\{)?(?:WASM_TOOLS_BIN|WASM_TOOLS|wasm_tools_bin|wasm_tools)(?:\})?)'

if ! direct_tool_refs="$(run_rg_no_match -n --pcre2 \
    "^[[:space:]]*(?:(?:if|then|elif|while|until|do|!|command|env)[[:space:]]+)*(?:(?:[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+)[[:space:]]+)*\"?${wasm_tools_command}\"?(?:[[:space:]]+[^[:space:]]+|[[:space:]]*$)" \
    "${scan_args[@]}" "$ROOT_DIR/examples" "$ROOT_DIR/src/build/test")"; then
    exit 1
fi
if [[ -n "$direct_tool_refs" ]]; then
    printf '[FAIL] active shell invokes wasm-tools directly:\n%s\n' "$direct_tool_refs" >&2
    exit 1
fi

scan_wasm_tools_aliases() {
    local file
    local alias_refs
    local file_list
    local find_status
    local normalized_file

    if file_list="$(mktemp "${TMPDIR:-/tmp}/do-toolchain-alias-files.XXXXXX")"; then
        :
    else
        printf '[FAIL] alias file scan failed: unable to create file list\n' >&2
        return 1
    fi

    if fd --type f --glob '*.sh' --print0 . "$ROOT_DIR/examples" "$ROOT_DIR/src/build/test" |
        rg --null-data --invert-match '/tmp/' >"$file_list"; then
        :
    else
        find_status=$?
        rm -f -- "$file_list"
        printf '[FAIL] alias file scan failed (fd/rg exit %d)\n' "$find_status" >&2
        return 1
    fi

    while IFS= read -r -d '' file; do
        case "$file" in
            */check_toolchain_adapter.sh|*/check_toolchain_adapter_test.sh|*/test_wasm_tools_current_only.sh)
                continue
                ;;
        esac

        normalized_file="$(mktemp "${TMPDIR:-/tmp}/do-toolchain-alias-source.XXXXXX")" || {
            rm -f -- "$file_list"
            printf '[FAIL] alias file scan failed: unable to create normalized source\n' >&2
            return 1
        }
        if ! awk '
            function push_substitution(parent_quote) {
                substitution_depth++
                substitution_parent_quote[substitution_depth] = parent_quote
                substitution_paren_depth[substitution_depth] = 1
            }

            function scan_substitutions(value,    i, ch, next_ch, parent_quote) {
                comment_state = 0
                for (i = 1; i <= length(value); i++) {
                    ch = substr(value, i, 1)
                    next_ch = substr(value, i + 1, 1)

                    if (comment_state) continue

                    if (escape_next) {
                        escape_next = 0
                        continue
                    }

                    if (quote_state == "single") {
                        if (ch == sprintf("%c", 39)) quote_state = ""
                        continue
                    }

                    if (quote_state == "double") {
                        if (ch == "\\") {
                            escape_next = 1
                        } else if (ch == "\"") {
                            quote_state = ""
                        } else if (ch == "$" && next_ch == "(") {
                            push_substitution("double")
                            quote_state = ""
                            i++
                        }
                        continue
                    }

                    if (ch == "\\") {
                        escape_next = 1
                    } else if (ch == sprintf("%c", 39)) {
                        quote_state = "single"
                    } else if (ch == "\"") {
                        quote_state = "double"
                    } else if (ch == "$" && next_ch == "(") {
                        push_substitution("")
                        i++
                    } else if (ch == "#" &&
                        (i == 1 || substr(value, i - 1, 1) ~ /[[:space:];|&()<>]/)) {
                        comment_state = 1
                    } else if (substitution_depth > 0 && ch == "(") {
                        substitution_paren_depth[substitution_depth]++
                    } else if (substitution_depth > 0 && ch == ")") {
                        substitution_paren_depth[substitution_depth]--
                        if (substitution_paren_depth[substitution_depth] == 0) {
                            parent_quote = substitution_parent_quote[substitution_depth]
                            delete substitution_parent_quote[substitution_depth]
                            delete substitution_paren_depth[substitution_depth]
                            substitution_depth--
                            quote_state = parent_quote
                        }
                    }
                }
                # A backslash immediately before the physical newline escapes
                # that newline, not the first character on the next line.
                escape_next = 0
            }

            {
                scan_substitutions($0)
                if (buffer != "") {
                    buffer = buffer " " $0
                    if (substitution_depth == 0) {
                        print buffer
                        buffer = ""
                    }
                    next
                }
                if (substitution_depth > 0) {
                    buffer = $0
                    next
                }
                print
            }

            END {
                if (buffer != "") print buffer
            }
        ' "$file" >"$normalized_file"; then
            rm -f -- "$normalized_file" "$file_list"
            printf '[FAIL] alias file scan failed: unable to normalize source\n' >&2
            return 1
        fi
        if alias_refs="$(awk '
            function alias_invocation(line, name, prefix) {
                prefix = "^[[:space:]]*((if|then|elif|while|until|do|!|command|env)[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+[[:space:]]+)*"
                return line ~ (prefix "\"?\\$" name "\"?[[:space:]]+[^[:space:]]+") ||
                    line ~ (prefix "\"?\\$\\{" name "\\}\"?[[:space:]]+[^[:space:]]+")
            }

            {
                if (index($0, "wasm-tools") > 0) {
                    rest = $0
                    while (match(rest, /[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=/)) {
                        token = substr(rest, RSTART, RLENGTH)
                        name = token
                        sub(/[[:space:]]*=.*/, "", name)
                        rhs = substr(rest, RSTART + RLENGTH)
                        if (match(rhs, /[[:space:]][A-Za-z_][A-Za-z0-9_]*[[:space:]]*=/)) {
                            segment = substr(rhs, 1, RSTART - 1)
                            rest = substr(rhs, RSTART + 1)
                        } else {
                            segment = rhs
                            rest = ""
                        }
                        if (segment ~ /wasm-tools/) {
                            aliases[name] = 1
                        } else {
                            for (source in aliases) {
                                if (segment ~ ("\\$\\{?" source "\\}?") ) {
                                    aliases[name] = 1
                                }
                            }
                        }
                    }
                }

                for (name in aliases) {
                    if (alias_invocation($0, name)) {
                        print FILENAME ":" FNR ":" $0
                        exit 0
                    }
                }
            }
        ' "$normalized_file")"; then
            :
        else
            rm -f -- "$normalized_file"
            rm -f -- "$file_list"
            printf '[FAIL] wasm-tools alias scan failed: %s\n' "$file" >&2
            return 1
        fi
        rm -f -- "$normalized_file"
        if [[ -n "$alias_refs" ]]; then
            printf '%s\n' "$alias_refs"
        fi
    done <"$file_list"
    rm -f -- "$file_list"
}

if ! alias_tool_refs="$(scan_wasm_tools_aliases)"; then
    exit 1
fi
if [[ -n "$alias_tool_refs" ]]; then
    printf '[FAIL] active shell invokes wasm-tools through an alias:\n%s\n' "$alias_tool_refs" >&2
    exit 1
fi

if ! legacy_refs="$(run_rg_no_match -n \
    -e '1\.254\.0' \
    -e '1\.255\.0' \
    -e 'legacy_wasm_tools' \
    -e 'LEGACY_WASM_TOOLS' \
    -e 'assemble_wasmtime_p3_legacy\.sh' \
    --glob '*.sh' \
    --glob '!**/tmp/**' \
    --glob '!test_wasm_tools_current_only.sh' \
    --glob '!check_toolchain_adapter.sh' \
    --glob '!check_toolchain_adapter_test.sh' \
    "$ROOT_DIR/examples" "$ROOT_DIR/src/build/test")"; then
    exit 1
fi
if [[ -n "$legacy_refs" ]]; then
    printf '[FAIL] active shell contains legacy toolchain references:\n%s\n' "$legacy_refs" >&2
    exit 1
fi

if ! gc_host_refs="$(run_rg_no_match -n \
    -e 'WASMTIME_BIN' \
    -e 'wasmtime_bin' \
    -e '\$wasmtime' \
    --glob 'test_*_host.sh' \
    "$ROOT_DIR/examples/gc-p3-runtime")"; then
    exit 1
fi
if [[ -n "$gc_host_refs" ]]; then
    printf '[FAIL] active GC host scripts contain stale Wasmtime CLI prerequisites:\n%s\n' "$gc_host_refs" >&2
    exit 1
fi

printf '[PASS] toolchain adapter active gate\n'
