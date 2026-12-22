# Copy each GitHub repository to this machine, keeping every earlier night.
# docs/github-backup.md says how to restore.
#
# $ROOT/code/<repo>.git    branches, tags and pull request heads
#   refs/now/…             what GitHub has tonight: scratch, overwritten
#   refs/saved/<ref>/<when> every value a ref was seen at.  Only ever created.
# $ROOT/records            issues and pull requests as JSON, committed each night
#   nights.tsv             one line per repository, part and night: when, saved
#                          or FAILED, and what main was.  No line, no run.
#
# Nothing here deletes a saved version, and git is told never to drop one
# (gc.pruneExpire): a branch wiped on GitHub, or an issue emptied, adds a
# version and leaves the earlier ones where they were.
#
# Env (set by the unit): ROOT, METRICS_DIR, OWNER, REPOS, TOKEN_FILE,
# MIN_FREE_BYTES.  For the test: GIT_BASE, GITHUB_HOST.

code="$ROOT/code"
records="$ROOT/records"
git_base=${GIT_BASE:-https://github.com/$OWNER}
export GIT_TERMINAL_PROMPT=0
mkdir -p "$code" "$records"

# systemd runs one of these at a time, so a lock still here is from a run
# that lost power, and would fail every night after it.
find "$code" "$records/.git" -name '*.lock' -type f -delete 2>/dev/null || true
# Nor is a half-received pack any use, and gc.pruneExpire keeps git from
# clearing them.
find "$code" "$records/.git" -path '*/objects/pack/tmp_*' -type f -delete 2>/dev/null || true

new_repo() { # DIR [git init options]
  [ -e "$1/config" ] || [ -e "$1/.git/config" ] || git init -q "${@:2}" "$1"
  git -C "$1" config gc.pruneExpire never
  git -C "$1" config gc.autoDetach false
  # Flush everything: by default a power cut can leave the newest objects empty.
  git -C "$1" config core.fsync all
}

room() {
  local free
  free=$(df --output=avail -B1 "$ROOT" | tail -n 1)
  [ "$free" -ge "$MIN_FREE_BYTES" ] || {
    echo "only $free bytes free, under the $MIN_FREE_BYTES this leaves for the system"
    return 1
  }
}

# Give every ref that isn't at its newest saved value a new saved ref.
# for-each-ref sorts by name and <when> sorts by time, so the last line seen
# for a ref is its newest.
save_refs() {
  local when
  when=$(date -u +%Y%m%dT%H%M%S.%3NZ)
  git for-each-ref --format='%(objectname) %(refname)' refs/now refs/saved |
    awk -v when="$when" '
      $2 ~ "^refs/now/" { now[substr($2, 10)] = $1; next }
      { sub("^refs/saved/", "", $2); sub("/[^/]*$", "", $2); saved[$2] = $1 }
      END { for (r in now) if (now[r] != saved[r]) print "create refs/saved/" r "/" when " " now[r] }
    ' | git update-ref --stdin
}

backup_code() ( # a subshell, for the cd
  room && new_repo "$code/$1.git" --bare && cd "$code/$1.git" || return 1
  # Before the fetch too: a run cut short after its fetch left values in
  # refs/now that this one is about to overwrite.
  save_refs &&
    timeout 1h git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=120 \
      fetch --force --prune --no-tags --no-write-fetch-head "$git_base/$1.git" \
      'refs/heads/*:refs/now/heads/*' \
      'refs/tags/*:refs/now/tags/*' \
      'refs/pull/*/head:refs/now/pull/*' &&
    save_refs || return 1
  # Everything else is saved by now; a repository without its main is said.
  git rev-parse -q --verify refs/now/heads/main >/dev/null || {
    echo "$1 has no main on GitHub; earlier ones are under refs/saved/heads/main"
    return 1
  }
)

# github-backup overwrites one JSON file per issue or pull request, and never
# deletes one.  The commit is what keeps the version it overwrote.
#
# It exits 0 when GitHub has blocked the repository and when a review can't be
# read, so its log and its checkpoints are checked as well as its exit code.
fetch_records() {
  local out="$tmp/records.log" host=()
  [ -z "${GITHUB_HOST:-}" ] || host=(--github-host "$GITHUB_HOST")
  [ -r "$TOKEN_FILE" ] || {
    echo "no GitHub token at $TOKEN_FILE"
    return 1
  }
  touch "$tmp/started"
  # The 5,000 requests an hour are the account's, not this job's: from 1,000
  # left, go slowly.  The first run needs more than one hour's worth.  Ten
  # retries ride out about ten minutes of GitHub answering 503; five didn't.
  timeout 4h github-backup "$OWNER" --repository "$1" "${host[@]}" \
    --token-fine "file://$TOKEN_FILE" --output-directory "$records" \
    --incremental --issues --issue-comments \
    --pulls --pull-comments --pull-reviews \
    --retries 10 --throttle-limit 1000 --throttle-pause 60 --quiet 2>&1 | tee "$out" || return 1
  ! grep -q 'Unable to retrieve reviews' "$out" || return 1
  local part
  for part in issues pulls; do
    [ "$records/repositories/$1/$part/last_update" -nt "$tmp/started" ] || {
      echo "$1: github-backup said it succeeded but did not finish the $part"
      return 1
    }
  done
}

commit_records() { # PATH MESSAGE
  echo '*.temp' >"$records/.git/info/exclude" # github-backup's half-written files
  git -C "$records" add -A -- "$1" || return 1
  git -C "$records" diff --cached --quiet ||
    git -C "$records" -c user.name=github-backup -c user.email=github-backup@localhost \
      -c commit.gpgSign=false commit -q -m "$2 $(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

backup_records() {
  room && new_repo "$records" || return 1
  local rc=0 dir="repositories/$1"
  mkdir -p "$records/$dir"
  # Before the fetch too: a run cut short left files it had not committed, and
  # this fetch may overwrite them.
  commit_records "$dir" "$1, left by a run cut short" || return 1
  fetch_records "$1" || rc=1
  # Commit whatever arrived, also from a fetch that failed half way.
  commit_records "$dir" "$1" || return 1
  # The commit is the history, so look rather than trust the exit codes.
  [ -z "$(git -C "$records" status --porcelain -- "$dir")" ] || {
    echo "$1: fetched, but not committed"
    return 1
  }
  return "$rc"
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0
results=""
nights=""
# All the code first: it takes a minute, and the first night's records take hours.
for part in code records; do
  for repo in $REPOS; do
    ok=1
    case $part in
      code) backup_code "$repo" || ok=0 ;;
      records) backup_records "$repo" || ok=0 ;;
    esac
    outcome=saved
    [ "$ok" = 1 ] || outcome=FAILED failed=1
    echo "$repo $part: $outcome"
    main=-
    [ "$part" = records ] || [ "$ok" = 0 ] || main=$(git -C "$code/$repo.git" rev-parse refs/now/heads/main)
    nights+="$(date -u +%Y-%m-%dT%H:%M:%SZ)"$'\t'"$repo"$'\t'"$part"$'\t'"$outcome"$'\t'"$main"$'\n'
    results+="github_backup_ok{repo=\"$repo\",part=\"$part\"} $ok"$'\n'
  done
done

# Not on a disk this has promised to leave alone, and not if git refused the
# folder: both have failed the run already.
if room && [ -d "$records/.git" ]; then
  printf '%s' "$nights" >>"$records/nights.tsv"
  commit_records nights.tsv night || failed=1
fi

{
  echo "# HELP github_backup_last_run_timestamp_seconds When the last GitHub backup finished, well or not."
  echo "# TYPE github_backup_last_run_timestamp_seconds gauge"
  echo "github_backup_last_run_timestamp_seconds $(date +%s)"
  echo "# HELP github_backup_size_bytes What the backup takes on disk."
  echo "# TYPE github_backup_size_bytes gauge"
  echo "github_backup_size_bytes $(du -s -B1 "$ROOT" | cut -f1)"
  echo "# HELP github_backup_ok 1 if the last run saved this part of this repository."
  echo "# TYPE github_backup_ok gauge"
  printf '%s' "$results"
} >"$tmp/github-backup.prom"
# Written beside the target and renamed, so a scrape never reads half of it.
install -m 0644 "$tmp/github-backup.prom" "$METRICS_DIR/.github-backup.prom.new"
mv "$METRICS_DIR/.github-backup.prom.new" "$METRICS_DIR/github-backup.prom"

exit "$failed"
