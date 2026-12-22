#!/usr/bin/env bash
# Run the backup against throwaway repositories and a fake GitHub API, do to
# them what it exists to survive, run it again, and restore the old versions.
# CI runs it (check.yml):
#   nix shell --inputs-from . nixpkgs#{github-backup,git,openssl,python3} -c bash nixos/github-backup/test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
api_pid=""
trap '[ -z "$api_pid" ] || kill "$api_pid"; rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

fails=0 checks=0
is() { # WHAT GOT WANT
  checks=$((checks + 1))
  if [ "$2" = "$3" ]; then echo "ok: $1"; else
    echo "::error file=nixos/github-backup/backup.sh::$1: got '$2', want '$3'"
    fails=$((fails + 1))
  fi
}

# --- two repositories, and the API that serves their issues ----------------

for r in alpha beta; do
  git init -q --bare -b main "$t/hub/$r.git"
  git init -q -b main "$t/work/$r"
  git -C "$t/work/$r" remote add origin "$t/hub/$r.git"
  echo "precious $r" >"$t/work/$r/file"
  git -C "$t/work/$r" add file
  git -C "$t/work/$r" commit -qm one
  git -C "$t/work/$r" push -q origin main main:doomed main:refs/pull/7/head
done
git -C "$t/work/alpha" commit -q --allow-empty -m "only on doomed"
git -C "$t/work/alpha" push -q origin HEAD:doomed
main_before=$(git -C "$t/hub/alpha.git" rev-parse main)
doomed_before=$(git -C "$t/hub/alpha.git" rev-parse doomed)

cat >"$t/state.json" <<'JSON'
{"alpha": {"updated_at": "2026-01-01T00:00:00Z",
  "issues": {"1": {"state": "open", "updated_at": "2026-01-01T00:00:00Z", "title": "the plan", "body": "the decision",
                   "comments_": [{"body": "the reason"}]},
             "2": {"state": "closed", "updated_at": "2026-01-01T00:00:00Z", "title": "deleted later", "body": "still here"}},
  "pulls": {"7": {"state": "open", "updated_at": "2026-01-01T00:00:00Z", "title": "a change", "body": "why",
                  "comments_": [{"body": "talk on the pull request"}]}}},
 "beta": {"updated_at": "2026-01-01T00:00:00Z", "issues": {}, "pulls": {}}}
JSON
edit() { # PYTHON, with `s` the state
  python3 -c "import json,sys; s=json.load(open(sys.argv[1])); $1; json.dump(s, open(sys.argv[1], 'w'))" "$t/state.json"
}
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost \
  -keyout "$t/key" -out "$t/ca" 2>/dev/null
cat "$t/key" "$t/ca" >"$t/cert"
python3 "$here/fake-github.py" "$t/state.json" "$t/cert" "$t/port" &
api_pid=$!
for _ in $(seq 100); do [ -s "$t/port" ] || sleep 0.1; done

mkdir "$t/metrics"
echo github_pat_fake >"$t/token"
backup() { # sets $rc and $log
  rc=0
  log=$(env -u HTTPS_PROXY -u https_proxy SSL_CERT_FILE="$t/ca" NIX_SSL_CERT_FILE="$t/ca" GITHUB_HOST="localhost:$(cat "$t/port")" \
    GIT_BASE="$t/hub" ROOT="$t/root" METRICS_DIR="$t/metrics" OWNER=owner REPOS="alpha beta" \
    TOKEN_FILE="$t/token" MIN_FREE_BYTES="${floor:-0}" \
    timeout 30 bash -euo pipefail "$here/backup.sh" 2>&1) || rc=$?
  echo "--- run: exit $rc"
  printf "%s\n" "$log"
}
metric() { grep -F "$1" "$t/metrics/github-backup.prom" | awk '{print $NF}'; }
ok() { metric "github_backup_ok{repo=\"$1\",part=\"$2\"}"; }

# --- night one -------------------------------------------------------------

backup
is "a good night exits 0" "$rc" 0
is "and reports every part saved" "$(metric 'github_backup_ok{' | sort | uniq -c | xargs)" "4 1"
is "with a commit for each repository's records, and the night's" "$(git -C "$t/root/records" rev-list --count HEAD)" 3
is "the token is not in the log" "$(grep -c github_pat_fake <<<"$log")" 0

commits() { git -C "$t/root/records" rev-list --count HEAD -- repositories; }
night() { git -C "$t/root/records" show HEAD:nights.tsv | awk -v r="$1" -v p="$2" '$2 == r && $3 == p { l = $4 " " $5 } END { print l }'; }
saved() { git -C "$t/root/code/alpha.git" for-each-ref --format='%(refname)' refs/saved | wc -l; }
commits_1=$(commits) saved_1=$(saved)
backup
is "a night with nothing new adds nothing" "$(commits) $(saved)" "$commits_1 $saved_1"
is "but says it looked, and what main was" "$(night alpha code) $(git -C "$t/root/records" show HEAD:nights.tsv | wc -l)" "saved $main_before 8"

# --- three bad days ---------------------------------------------------------

# main is deleted (GitHub refuses this for a default branch; assume the worst).
git -C "$t/hub/alpha.git" update-ref -d refs/heads/main
backup
is "a deleted main is reported" "$rc $(ok alpha code) $(ok beta code)" "1 0 1"

# main comes back rewritten, another branch is deleted, an issue is emptied
# and another deleted.
git -C "$t/work/alpha" checkout -q --orphan wiped
git -C "$t/work/alpha" rm -qf file
git -C "$t/work/alpha" commit -q --allow-empty -m wiped
git -C "$t/work/alpha" push -q --force origin HEAD:main :doomed
# A branch whose name only fits once `doomed` is gone.
git -C "$t/work/alpha" push -q origin HEAD:doomed/child
edit 's["alpha"]["updated_at"] = "2026-01-02T00:00:00Z"
s["alpha"]["issues"]["1"].update(title="", body="", comments_=[], updated_at="2026-01-02T00:00:00Z")
del s["alpha"]["issues"]["2"]'
# And the run before this one was cut short, after fetching a version of the
# issue that it never committed.
echo '{"body": "fetched, not committed"}' >"$t/root/records/repositories/alpha/issues/1.json"
backup
is "a rewritten main is no failure" "$rc" 0
is "what a cut-short run had fetched is kept" "$(git -C "$t/root/records" log --format=%h -S'fetched, not committed' | wc -l)" 2
is "tonight's main is the wiped one" "$(git -C "$t/root/code/alpha.git" rev-parse refs/now/heads/main)" \
  "$(git -C "$t/hub/alpha.git" rev-parse main)"

# The whole repository is deleted.
mv "$t/hub/alpha.git" "$t/hub/gone.git"
edit 's["gone"] = s.pop("alpha")'
git -C "$t/work/beta" commit -q --allow-empty -m two
git -C "$t/work/beta" push -q origin main
before=$(saved)
backup
is "a repository that can't be read fails the run" "$rc" 1
is "and is named in the metrics" "$(ok alpha code) $(ok alpha records)" "0 0"
is "and in the night's record" "$(night alpha code)" "FAILED -"
is "the other one is still saved" "$(ok beta code) $(ok beta records)" "1 1"
is "with its new commit" "$(git -C "$t/root/code/beta.git" rev-parse refs/now/heads/main)" "$(git -C "$t/hub/beta.git" rev-parse main)"
is "and nothing saved of the lost one goes" "$(saved)" "$before"

# As harsh as git gets: whatever the refs don't hold goes now.
git -C "$t/root/code/alpha.git" gc -q --prune=now
git -C "$t/root/records" gc -q --prune=now

# --- restore, as docs/github-backup.md says ---------------------------------

cp -r "$t/root" "$t/rescue"
code="$t/rescue/code/alpha.git"
oldest() { git -C "$code" for-each-ref --format='%(refname)' "refs/saved/$1" | head -n 1; }
git -C "$code" worktree add -q "$t/look" "$(oldest heads/main)"
is "the first night's main can be checked out" "$(git -C "$t/look" rev-parse HEAD) $(cat "$t/look/file")" "$main_before precious alpha"
git init -q --bare -b main "$t/new.git"
git -C "$code" push -q "$t/new.git" "$(oldest heads/main):refs/heads/main" "$(oldest heads/doomed/2*):refs/heads/doomed"
is "and pushed to a new, empty repository" "$(git -C "$t/new.git" rev-parse main)" "$main_before"
is "the deleted branch is restored" "$(git -C "$t/new.git" rev-parse doomed)" "$doomed_before"

issue=repositories/alpha/issues/1.json
at() { git -C "$t/rescue/records" log --format=%h -- "$1" | tail -n 1; }
is "the emptied issue is empty tonight" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["body"])' "$t/rescue/records/$issue")" ""
is "its earlier version is restored, with its comment" \
  "$(git -C "$t/rescue/records" show "$(at $issue):$issue" | python3 -c 'import json,sys; i=json.load(sys.stdin); print(i["title"], i["body"], i["comment_data"][0]["body"], sep="|")')" \
  "the plan|the decision|the reason"
is "the deleted issue is still there" "$(grep -c 'still here' "$t/rescue/records/repositories/alpha/issues/2.json")" 1
is "the pull request has its conversation" "$(grep -c 'talk on the pull request' "$t/rescue/records/repositories/alpha/pulls/7.json")" 1

# --- a full disk ------------------------------------------------------------

floor=999999999999999 backup
is "too little free space fails the run" "$rc $(ok beta code) $(ok beta records)" "1 0 0"

echo "$checks checks, $fails failed"
[ "$fails" = 0 ]
