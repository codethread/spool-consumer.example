#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
acceptance="$repo_root/scripts/acceptance.sh"
tmp_root=$(mktemp -d "/tmp/msa-regressions.XXXXXX")
trap 'rm -rf "$tmp_root"' EXIT

fail() {
  echo "acceptance-regressions: $*" >&2
  exit 1
}

line_of() {
  local needle=$1
  grep -nF -- "$needle" "$acceptance" | head -n 1 | cut -d: -f1
}

clone_line=$(line_of 'git clone --quiet "$core_url" "$core_root"')
checkout_line=$(line_of 'git -C "$core_root" checkout --quiet --detach "$core_sha"')
build_line=$(line_of 'build_output=$(cd "$core_root" && make build 2>&1)')
mill_line=$(line_of 'mill_bin="$core_root/bin/mill"')
strand_line=$(line_of 'strand_bin="$core_root/bin/strand"')
if ! [[ "$clone_line" -lt "$checkout_line" && "$checkout_line" -lt "$build_line" && "$build_line" -lt "$mill_line" && "$build_line" -lt "$strand_line" ]]; then
  fail "default binaries are not selected from the checked-out indexed core SHA"
fi
grep -F 'mill_bin=${MILL_BIN:-}' "$acceptance" >/dev/null || fail "MILL_BIN override disappeared"
grep -F 'strand_bin=${STRAND_BIN:-}' "$acceptance" >/dev/null || fail "STRAND_BIN override disappeared"
if grep -E 'mill_bin=.*command -v mill|strand_bin=.*command -v strand' "$acceptance" >/dev/null; then
  fail "default binary resolution may not fall back to unrelated PATH binaries"
fi

mkdir -p "$tmp_root/.millstrand"
printf '%s\n' '{:spools {family/z {:millstrand/min "v1"} family/a {:millstrand/min "v1"}}}' >"$tmp_root/.millstrand/spools.edn"
printf '%s\n' '{:spools {rogue/z {:local/root "/tmp/z"} rogue/a {:local/root "/tmp/a"}}}' >"$tmp_root/.millstrand/spools.local.edn"

set +e
validation_output=$(cd "$tmp_root" && clojure -Sdeps '{:deps {}}' -M "$repo_root/validate.clj" v1 2>&1)
validation_rc=$?
set -e
[[ "$validation_rc" -ne 0 ]] || fail "unknown local overlay families were accepted"
grep -F 'local overlay contains unknown spool families [rogue/a rogue/z]' <<<"$validation_output" >/dev/null || fail "validator did not report every offending family in sorted order: $validation_output"
grep -F 'allowed keys [family/a family/z]' <<<"$validation_output" >/dev/null || fail "validator did not report sorted immutable allowed keys: $validation_output"

echo "acceptance regressions: clean"
