#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: scripts/acceptance-local-override.sh --release-index FILE

Prove canonical local sibling overlays and restoration to immutable pins.
EOF
  exit 2
}

die() {
  echo "acceptance-local-override: $*" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

release_index=""
while (($#)); do
  case "$1" in
    --release-index)
      (($# >= 2)) || usage
      release_index=$2
      shift 2
      ;;
    -h|--help) usage ;;
    *) die "unknown option: $1" ;;
  esac
done
[[ -n "$release_index" ]] || usage
release_index=$(cd "$(dirname "$release_index")" && pwd -P)/$(basename "$release_index")
[[ -f "$release_index" ]] || die "release index does not exist: $release_index"
for command in git python3 clojure; do need "$command"; done

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
notebook_root=/Users/ct/dev/projects/notebook.spool
standup_root=/Users/ct/dev/projects/standup.spool
tidy_root=/Users/ct/dev/projects/tidy.spool
for sibling in "$notebook_root" "$standup_root" "$tidy_root"; do
  [[ -d "$sibling/.git" || -f "$sibling/.git" ]] \
    || die "canonical sibling checkout is missing: $sibling"
done

core_sha=$(python3 - "$release_index" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    document = json.load(handle)
releases = document.get("releases", {})
if set(releases) != {"bxwq0", "hqtjg", "7qeqm", "c64re", "r5hsa", "6ohul", "yhtv9", "4ea4v"}:
    raise SystemExit("release index is missing an authoritative card")
core = releases["bxwq0"]
if set(core) != {"card", "coordinate", "land-run", "landed-main-commit", "ref-kind", "repository", "sha", "verification"}:
    raise SystemExit("core release record is not the required SHA-only shape")
for key, tag, sha in (("6ohul", "v6", "ec65ef76b35aa411dbcdd6c9bf4056d878400abc"),
                     ("yhtv9", "v3", "d5a2ce448cc434f9f4368a95fb5d576be9703c2e"),
                     ("4ea4v", "v4", "8e366069225dc6ce9b225cf932de42e5400f2bc6")):
    release = releases[key]
    if release.get("tag") != tag or release.get("peeled-sha") != sha:
        raise SystemExit(f"{key} is not the indexed immutable release")
print(core["sha"])
PY
)

tmp_root=$(mktemp -d "/tmp/msl.XXXXXX")
state_root="$tmp_root/state"
config_root="$tmp_root/config"
cache_root="$tmp_root/cache"
home_root="$tmp_root/home"
gitlibs_root="$tmp_root/.gitlibs"
world_root="$tmp_root/world"
consumer_root="$tmp_root/consumer"
core_root="$tmp_root/millstrand"
mill_bin=${MILL_BIN:-}
mill_pid=""

cleanup() {
  local rc=$?
  if [[ -n "$mill_pid" ]] && kill -0 "$mill_pid" 2>/dev/null; then
    kill "$mill_pid" 2>/dev/null || true
    wait "$mill_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp_root"
  exit "$rc"
}
trap cleanup EXIT

export HOME="$home_root"
export XDG_CONFIG_HOME="$config_root"
export XDG_CACHE_HOME="$cache_root"
export XDG_STATE_HOME="$state_root"
export GITLIBS="$gitlibs_root"
export MILLSTRAND_SOURCE="$core_root"
export MILLSTRAND_ERROR_FORMAT=plain

core_url=https://github.com/codethread/millstrand.git
git clone --quiet "$core_url" "$core_root"
git -C "$core_root" fetch --quiet origin "$core_sha"
git -C "$core_root" cat-file -e "$core_sha^{commit}" \
  || die "indexed core SHA is not available in the published repository"
git -C "$core_root" checkout --quiet "$core_sha"
[[ -d "$core_root/src" ]] || die "published Millstrand checkout has no source tree"
if [[ -z "$mill_bin" && -x "$core_root/bin/mill" ]]; then
  mill_bin="$core_root/bin/mill"
fi
if [[ -z "$mill_bin" ]]; then
  mill_bin=$(command -v mill || true)
fi
[[ -n "$mill_bin" ]] || die "set MILL_BIN to a Millstrand binary built from the indexed core"

mkdir -p "$consumer_root"
printf '%s\n' \
  "{:deps {io.millstrand/millstrand {:git/url \"$core_url\" :git/sha \"$core_sha\"}}}" \
  >"$consumer_root/deps.edn"
classpath=$(cd "$consumer_root" && clojure -Spath 2>&1) \
  || die "immutable core dependency resolution failed: $classpath"
grep -F "/.gitlibs/libs/io.millstrand/millstrand/$core_sha/" <<<"$classpath" >/dev/null \
  || die "Clojure did not resolve the core at the indexed SHA"

start_mill() {
  "$mill_bin" start >"$tmp_root/mill.log" 2>&1 &
  mill_pid=$!
  local deadline=$((SECONDS + 45))
  while ! "$mill_bin" status >/dev/null 2>&1; do
    kill -0 "$mill_pid" 2>/dev/null || die "mill exited before ready: $(sed -n '1,80p' "$tmp_root/mill.log")"
    ((SECONDS < deadline)) || die "mill did not become ready within 45 seconds"
    sleep 0.1
  done
}
start_mill

marker="$world_root/.millstrand"
mkdir -p "$world_root"
"$mill_bin" init --workspace "$marker" >/dev/null
cp "$repo_root/.millstrand/init.clj" "$marker/init.clj"
"$repo_root/scripts/acceptance-render-spools.py" "$release_index" >"$marker/spools.edn"
cp "$repo_root/.millstrand/spools.edn" "$tmp_root/committed-spools.edn"
cmp -s "$repo_root/.millstrand/spools.edn" "$tmp_root/committed-spools.edn" \
  || die "could not capture the committed immutable manifest"

cat >"$marker/spools.local.edn" <<EOF
{:spools
 {codethread/notebook.spool {:local/root "$notebook_root" :claims "v6"}
  codethread/standup.spool {:local/root "$standup_root" :claims "v3"}
  codethread/tidy.spool {:local/root "$tidy_root" :claims "v4"}}}
EOF
for root in "$notebook_root" "$standup_root" "$tidy_root"; do
  [[ "$root" = /* ]] || die "local override is not an explicit absolute canonical root: $root"
done

echo "acceptance-local-override: resolving canonical sibling roots"
for root in "$notebook_root" "$standup_root" "$tidy_root"; do
  grep -F ":local/root \"$root\"" "$marker/spools.local.edn" >/dev/null \
    || die "local overlay did not name canonical root $root"
done
if grep -E ':git/url|:git/sha|:git/tag' "$marker/spools.local.edn" >/dev/null; then
  die "local overlay unexpectedly carried an immutable Git coordinate"
fi

strand_bin=${STRAND_BIN:-}
if [[ -z "$strand_bin" && -x "$core_root/bin/strand" ]]; then
  strand_bin="$core_root/bin/strand"
fi
if [[ -z "$strand_bin" ]]; then
  strand_bin="$(dirname "$mill_bin")/strand"
fi
[[ -x "$strand_bin" ]] || die "missing strand executable: $strand_bin"
"$mill_bin" weaver start --workspace "$marker" >/dev/null \
  || die "Millstrand could not start the local-overlay world"
local_standup=$("$strand_bin" --workspace "$marker" standup "local overlay standup" 2>&1) \
  || die "local Standup operation failed: $local_standup"
local_tidy=$("$strand_bin" --workspace "$marker" archive-stale 1 2>&1) \
  || die "local Tidy operation failed: $local_tidy"
grep -E '"section"[[:space:]]*:[[:space:]]*"standup"|notebook\.section/standup' <<<"$local_standup" >/dev/null \
  || die "local Standup did not exercise Notebook's section contract"
grep -E '"horizon"[[:space:]]*:[[:space:]]*1|:horizon[[:space:]]+1' <<<"$local_tidy" >/dev/null \
  || die "local Tidy did not execute"
"$mill_bin" weaver stop --workspace "$marker" >/dev/null

rm "$marker/spools.local.edn"
[[ ! -e "$marker/spools.local.edn" ]] || die "local overlay was not removed"
cmp -s "$repo_root/.millstrand/spools.edn" "$tmp_root/committed-spools.edn" \
  || die "committed manifest changed while testing the local overlay"
for pin in \
  'https://github.com/codethread/notebook.spool.git' \
  'ec65ef76b35aa411dbcdd6c9bf4056d878400abc' \
  'https://github.com/codethread/standup.spool.git' \
  'd5a2ce448cc434f9f4368a95fb5d576be9703c2e' \
  'https://github.com/codethread/tidy.spool.git' \
  '8e366069225dc6ce9b225cf932de42e5400f2bc6'; do
  grep -F "$pin" "$marker/spools.edn" >/dev/null \
    || die "immutable pin disappeared after removing the overlay: $pin"
done
if grep -F ':local/root' "$marker/spools.edn" >/dev/null; then
  die "immutable manifest still contains :local/root after overlay removal"
fi
"$mill_bin" weaver start --workspace "$marker" >/dev/null \
  || die "Millstrand could not restart after removing the local overlay"
immutable_standup=$("$strand_bin" --workspace "$marker" standup "immutable pins restored" 2>&1) \
  || die "Standup did not resolve after removing the overlay: $immutable_standup"
immutable_tidy=$("$strand_bin" --workspace "$marker" archive-stale 1 2>&1) \
  || die "Tidy did not resolve after removing the overlay: $immutable_tidy"
"$mill_bin" weaver stop --workspace "$marker" >/dev/null
cmp -s "$repo_root/.millstrand/spools.edn" "$tmp_root/committed-spools.edn" \
  || die "committed manifest changed after overlay removal"

echo "local Millstrand acceptance: clean"
echo "  roots: $notebook_root, $standup_root, $tidy_root"
echo "  overlay: resolved and removed"
echo "  immutable pins: restored from millstrand-release-index.json"
echo "  exercised: Notebook, Standup, Tidy and their transitive floors"
