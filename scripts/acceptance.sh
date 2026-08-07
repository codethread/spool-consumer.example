#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: scripts/acceptance.sh --release-index FILE

Run the published, clean-room Millstrand consumer acceptance proof.
EOF
  exit 2
}

die() {
  echo "acceptance: $*" >&2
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

for command in git python3 clojure; do
  need "$command"
done

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
mill_bin=${MILL_BIN:-}
strand_bin=${STRAND_BIN:-}

release_rows=$(python3 - "$release_index" <<'PY'
import json
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    document = json.load(handle)

if document.get("schema") != 1 or set(document.get("releases", {})) != {
    "bxwq0", "hqtjg", "7qeqm", "c64re", "r5hsa", "6ohul", "yhtv9", "4ea4v"
}:
    raise SystemExit("release index must contain exactly the eight authoritative cards")

releases = document["releases"]
core = releases["bxwq0"]
core_required = {
    "card", "repository", "coordinate", "ref-kind", "sha",
    "landed-main-commit", "land-run", "verification"
}
if set(core) != core_required:
    raise SystemExit("bxwq0 core record must be SHA-only and have the standard fields")
if core["ref-kind"] != "sha" or "tag" in core or "peeled-sha" in core:
    raise SystemExit("bxwq0 core record illegally contains a tag or peeled SHA")
if core["repository"] != "codethread/millstrand" or core["coordinate"] != "io.millstrand/millstrand":
    raise SystemExit("bxwq0 does not identify the published Millstrand core")
if not re.fullmatch(r"[0-9a-f]{40}", core["sha"]):
    raise SystemExit("bxwq0 sha is not a lowercase 40-hex commit")
if core["sha"] != core["landed-main-commit"]:
    raise SystemExit("bxwq0 sha is not the landed canonical-main commit")

expected = {
    "hqtjg": ("MSR-05", "codethread/kanban.spool", "codethread/kanban", "v24", "87f61bc2750e7026f3650235907db25f19b1536e"),
    "7qeqm": ("MSR-06", "codethread/agent-harness.spool", "ct.spools/agent-run", "v26", "82f8df466e6caea74a93d994604d94ab6bf78b72"),
    "c64re": ("MSR-07", "codethread/devflow.spool", "codethread/devflow", "v21", "7cb75a66e6bf46b6685496cd95ee6e54eb6ca933"),
    "r5hsa": ("MSR-09", "codethread/dresser.spool", "ct.spools/dresser", "v4", "673a688b304bd829fa9027b6e9b390e9e89102b2"),
    "6ohul": ("MSR-10", "codethread/notebook.spool", "ct.spools/notebook-spool", "v6", "ec65ef76b35aa411dbcdd6c9bf4056d878400abc"),
    "yhtv9": ("MSR-11", "codethread/standup.spool", "avh.spools/standup", "v3", "d5a2ce448cc434f9f4368a95fb5d576be9703c2e"),
    "4ea4v": ("MSR-12", "codethread/tidy.spool", "mira.spools/tidy", "v4", "8e366069225dc6ce9b225cf932de42e5400f2bc6"),
}
for key, (card, repository, coordinate, tag, sha) in expected.items():
    release = releases[key]
    required = {"card", "repository", "coordinate", "tag", "peeled-sha",
                "landed-main-commit", "land-run", "verification"}
    if not required.issubset(release):
        raise SystemExit(f"{key} is missing a standard annotated-release field")
    if any(release.get(field) != value for field, value in {
        "card": card, "repository": repository, "coordinate": coordinate,
        "tag": tag, "peeled-sha": sha, "landed-main-commit": sha
    }.items()):
        raise SystemExit(f"{key} does not match its authoritative release map")
    if not re.fullmatch(r"v[1-9][0-9]*", release["tag"]):
        raise SystemExit(f"{key} tag is not an annotated vN marker")
    if not re.fullmatch(r"[0-9a-f]{40}", release["peeled-sha"]):
        raise SystemExit(f"{key} peeled-sha is not lowercase 40-hex")
    if not isinstance(release["verification"], list) or not release["verification"]:
        raise SystemExit(f"{key} has no verification provenance")
    print("\t".join((key, repository, tag, sha)))

print("CORE\t" + core["repository"] + "\t" + core["sha"], file=sys.stderr)
PY
)

core_sha=$(python3 - "$release_index" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    print(json.load(handle)["releases"]["bxwq0"]["sha"])
PY
)
core_url=https://github.com/codethread/millstrand.git

tmp_root=$(mktemp -d "/tmp/msa.XXXXXX")
state_root="$tmp_root/state"
config_root="$tmp_root/config"
cache_root="$tmp_root/cache"
home_root="$tmp_root/home"
gitlibs_root="$tmp_root/.gitlibs"
world_root="$tmp_root/world"
consumer_root="$tmp_root/consumer"
core_root="$tmp_root/millstrand"
mill_pid=""

mkdir -p "$state_root"
state_root=$(cd "$state_root" && pwd -P)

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

if [[ -z "$mill_bin" && -x "$core_root/bin/mill" ]]; then
  mill_bin="$core_root/bin/mill"
fi
if [[ -z "$mill_bin" ]]; then
  mill_bin=$(command -v mill || true)
fi

echo "acceptance: validating remote release refs"
while IFS=$'\t' read -r key repository tag sha; do
  [[ -n "$key" ]] || continue
  url="https://github.com/$repository.git"
  refs=$(git ls-remote "$url" "refs/tags/$tag" "refs/tags/$tag^{}" 2>&1) \
    || die "$key cannot read $url: $refs"
  tag_sha=$(awk -v ref="refs/tags/$tag" '$2 == ref {print $1}' <<<"$refs")
  peeled_sha=$(awk -v ref="refs/tags/$tag^{}" '$2 == ref {print $1}' <<<"$refs")
  [[ -n "$tag_sha" && -n "$peeled_sha" ]] || die "$key tag $tag is not an annotated remote tag"
  [[ "$peeled_sha" == "$sha" ]] || die "$key tag $tag peeled to ${peeled_sha:-<missing>}, expected $sha"
  [[ "$tag_sha" != "$peeled_sha" ]] || die "$key tag $tag is lightweight, not annotated"
done <<<"$release_rows"

core_refs=$(git ls-remote "$core_url" refs/heads/main refs/tags/v1 2>&1) \
  || die "cannot read published Millstrand core: $core_refs"
main_sha=$(awk '$2 == "refs/heads/main" {print $1}' <<<"$core_refs")
[[ -n "$main_sha" ]] || die "published Millstrand core has no canonical main ref"
[[ -z $(awk '$2 == "refs/tags/v1" {print $1}' <<<"$core_refs") ]] \
  || die "forbidden core v1 tag is published"

git clone --quiet "$core_url" "$core_root"
git -C "$core_root" fetch --quiet origin "$core_sha" || die "core SHA is not fetchable from its repository"
git -C "$core_root" fetch --quiet origin main
git -C "$core_root" cat-file -e "$core_sha^{commit}" \
  || die "core index SHA is not a commit in the published repository"
git -C "$core_root" merge-base --is-ancestor "$core_sha" FETCH_HEAD \
  || die "core SHA is not an ancestor of canonical main"
[[ -x "$mill_bin" ]] || die "missing Millstrand mill executable: $mill_bin"
if [[ -z "$strand_bin" && -x "$core_root/bin/strand" ]]; then
  strand_bin="$core_root/bin/strand"
fi
if [[ -z "$strand_bin" ]]; then
  strand_bin="$(dirname "$mill_bin")/strand"
fi
[[ -x "$strand_bin" ]] || die "missing Millstrand strand executable: $strand_bin"

mkdir -p "$consumer_root"
python3 - "$release_index" "$consumer_root/deps.edn" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    core = json.load(handle)["releases"]["bxwq0"]
with open(sys.argv[2], "w", encoding="utf-8") as handle:
    handle.write('{:deps {io.millstrand/millstrand {:git/url "https://github.com/codethread/millstrand.git" :git/sha "' + core["sha"] + '"}}}\n')
PY
classpath=$(cd "$consumer_root" && clojure -Spath 2>&1) \
  || die "immutable core dependency resolution failed: $classpath"
grep -F "/.gitlibs/libs/io.millstrand/millstrand/$core_sha/" <<<"$classpath" >/dev/null \
  || die "Clojure did not resolve the core at indexed SHA $core_sha"
grep -F ':local/root' "$consumer_root/deps.edn" >/dev/null \
  && die "published core dependency contains :local/root"

python3 - "$release_index" "$tmp_root/render-spools.py" <<'PY'
import json, sys
document = json.load(open(sys.argv[1], encoding="utf-8"))
r = document["releases"]
families = [
    ("hqtjg", "codethread/kanban.spool", {"codethread/kanban": "."}, {}),
    ("7qeqm", "codethread/agent-harness.spool", {"ct.spools/agent-run": "agent-run", "ct.spools/delegation": "delegation", "ct.spools/bench": "bench"}, {}),
    ("c64re", "codethread/devflow.spool", {"codethread/devflow": ".", "codethread/devflow-kanban-adapter": "kanban-adapter"}, {}),
    ("r5hsa", "codethread/dresser.spool", {"ct.spools/dresser": "."}, {}),
    ("6ohul", "codethread/notebook.spool", {"ct.spools/notebook": "notebook", "ct.spools/notebook2": "notebook2", "ct.spools/review": "review"}, {}),
    ("yhtv9", "codethread/standup.spool", {"avh.spools/standup": "."}, {"ct.spools/notebook": "v6"}),
    ("4ea4v", "codethread/tidy.spool", {"mira.spools/tidy": "."}, {"ct.spools/review": "v6"}),
]
def q(value):
    return json.dumps(value)
def clj_map(values):
    return "{" + " ".join(f"{k} {q(v)}" for k, v in values.items()) + "}"
lines = ["{:spools", " {millstrand.spools/batteries {:millstrand/source-root \"spools/batteries\"}", "  millstrand.spools/guild {:millstrand/source-root \"spools/guild\"}", "  millstrand.spools/workflow {:millstrand/source-root \"spools/workflow\"}"]
for key, family, roots, requires in families:
    release = r[key]
    fields = [f':git/url "https://github.com/{release["repository"]}.git"', f':git/tag "{release["tag"]}"', f':git/sha "{release["peeled-sha"]}"', ':millstrand/min "v1"', f':roots {clj_map(roots)}']
    if requires:
        fields.append(f':requires {clj_map(requires)}')
    lines.append(f"  {family} {{{' '.join(fields)}}}")
lines.append("}}")
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY

start_mill() {
  "$mill_bin" start >"$tmp_root/mill.log" 2>&1 &
  mill_pid=$!
  local deadline=$((SECONDS + 45))
  while ! "$mill_bin" status >/dev/null 2>&1; do
    kill -0 "$mill_pid" 2>/dev/null || die "mill exited before ready: $(sed -n '1,100p' "$tmp_root/mill.log")"
    ((SECONDS < deadline)) || die "mill did not become ready within 45 seconds"
    sleep 0.1
  done
}

start_mill

write_world() {
  local marker=$1
  mkdir -p "$(dirname "$marker")"
  "$mill_bin" init --workspace "$marker" >/dev/null
  cp "$repo_root/.millstrand/init.clj" "$marker/init.clj"
  "$repo_root"/scripts/acceptance-render-spools.py "$release_index" >"$marker/spools.edn"
  rm -f "$marker/spools.local.edn"
  if grep -F ':local/root' "$marker/spools.edn" >/dev/null; then
    die "published spool manifest contains :local/root"
  fi
  if grep -F ':override-deps' "$marker/spools.edn" >/dev/null; then
    die "published spool manifest contains :override-deps"
  fi
}

marker="$world_root/.millstrand"
write_world "$marker"

run_phase() {
  local phase=$1
  local marker=$2
  "$mill_bin" weaver start --workspace "$marker" >/dev/null \
    || die "weaver failed to start for $phase"
  local status db
  status=$("$mill_bin" weaver status --workspace "$marker")
  db=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["database_path"])' <<<"$status")
  [[ "$db" == "$state_root"/* ]] || die "$phase database escaped the fresh state root: $db"
  if [[ "$phase" == A ]]; then
    add_output=$("$strand_bin" --workspace "$marker" add \
      "published notebook coordination entry" \
      --attr notebook.entry/text="published notebook coordination entry" \
      --attr kanban/card=true --attr kanban/lane=pending 2>&1) \
      || die "Notebook/Kanban add failed: $add_output"
    standup_output=$("$strand_bin" --workspace "$marker" standup \
      "did the published Notebook sync" "next exercise the Tidy floor" 2>&1) \
      || die "Standup transitive operation failed: $standup_output"
    tidy_output=$("$strand_bin" --workspace "$marker" archive-stale 1 2>&1) \
      || die "Tidy transitive operation failed: $tidy_output"
    grep -E '"section"[[:space:]]*:[[:space:]]*"standup"|notebook\.section/standup' <<<"$standup_output" >/dev/null \
      || die "Standup result did not expose the Notebook section"
    grep -E '"horizon"[[:space:]]*:[[:space:]]*1|:horizon[[:space:]]+1' <<<"$tidy_output" >/dev/null \
      || die "Tidy result did not expose its archive horizon"
    coordination=$("$strand_bin" --workspace "$marker" list --query kanban-cards 2>&1) \
      || die "coordination query failed: $coordination"
    grep -F 'published notebook coordination entry' <<<"$coordination" >/dev/null \
      || die "Kanban query did not see the coordination entry"
    notebook_state=$("$strand_bin" --workspace "$marker" list --query notebook-entries 2>&1) \
      || die "Notebook query failed: $notebook_state"
    grep -F 'published notebook coordination entry' <<<"$notebook_state" >"$tmp_root/notebook-state.txt" \
      || die "Notebook query did not see the captured entry"
  else
    notebook_state=$("$strand_bin" --workspace "$marker" list --query notebook-entries 2>&1) \
      || die "Notebook continuity query failed: $notebook_state"
    cmp -s "$tmp_root/notebook-state.txt" <(grep -F 'published notebook coordination entry' <<<"$notebook_state") \
      || die "renaming the marker changed persisted Notebook state"
    grep -F 'published notebook coordination entry' <<<"$notebook_state" >/dev/null \
      || die "renamed marker lost the representative state"
    "$strand_bin" --workspace "$marker" standup \
      "reopened the same Millstrand world" >/dev/null \
      || die "Standup did not reopen after marker rename"
    "$strand_bin" --workspace "$marker" archive-stale 1 >/dev/null \
      || die "Tidy did not reopen after marker rename"
  fi
  "$mill_bin" weaver stop --workspace "$marker" >/dev/null
  printf '%s\n' "$db"
}

db_millstrand=$(run_phase A "$marker" | tail -n 1)
mv "$marker" "$world_root/.ms"
db_ms=$(run_phase B "$world_root/.ms" | tail -n 1)
[[ "$db_millstrand" == "$db_ms" ]] || die ".millstrand and .ms selected different databases"

echo "acceptance: checking the legacy marker diagnostic"
legacy_marker="$tmp_root/legacy-marker/.skein"
set +e
legacy_output=$("$mill_bin" init --workspace "$legacy_marker" 2>&1)
legacy_rc=$?
set -e
[[ "$legacy_rc" -ne 0 ]] || die "legacy .skein marker was accepted"
grep -E 'legacy.*\.skein|\.skein.*no longer supported|\.millstrand|\.ms' <<<"$legacy_output" >/dev/null \
  || die "legacy marker diagnostic did not explain the .millstrand/.ms remediation"

echo "acceptance: checking the legacy manifest-key diagnostic"
legacy_key="$tmp_root/legacy-key/.millstrand"
"$mill_bin" init --workspace "$legacy_key" >/dev/null
printf '%s\n' '{:spools {legacy/x {:millstrand/source-root "spools" :skein/min "v1"}}}' >"$legacy_key/spools.edn"
set +e
legacy_key_output=$("$mill_bin" weaver start --workspace "$legacy_key" 2>&1)
legacy_key_rc=$?
set -e
[[ "$legacy_key_rc" -ne 0 ]] || die "legacy :skein/min manifest key was accepted"
report=$(find "$state_root" -type f -name 'weaver.log' -print -exec tail -80 {} \; 2>/dev/null)
report_path=$(grep -oE '/[^" ]*/clojure-[0-9]+\.edn' <<<"$legacy_key_output" | tail -n 1 || true)
if [[ -n "$report_path" && -f "$report_path" ]]; then
  report=$(cat "$report_path")
fi
grep -E ':skein/min|skein/min|millstrand/min' <<<"$report$legacy_key_output" >/dev/null \
  || die "legacy manifest diagnostic did not identify :skein/min or its Millstrand replacement"

echo "published Millstrand acceptance: clean"
echo "  core: $core_url@$core_sha (SHA-only, canonical-main ancestor)"
echo "  sibling release refs: seven annotated tags verified from millstrand-release-index.json"
echo "  workspace: .millstrand -> .ms (database $db_millstrand)"
echo "  exercised: Kanban coordination, Notebook, Standup, Tidy, and transitive floors"
echo "  diagnostics: legacy .skein marker and :skein/min independently rejected"
