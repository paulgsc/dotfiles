# GitHub backup: every night, every version

Module: `nixos/github-backup`. Backup: `/var/lib/github-backup`.

Each night at 02:40 (± 20 min, caught up after downtime) this machine copies
`paulgsc/some-ui`, `server`, `testing` and `dotfiles` from GitHub:

| What | Where | How earlier versions are kept |
|---|---|---|
| Every branch, tag and pull request's commits | `code/<repo>.git` | each new value of a branch adds a ref, `refs/saved/heads/<branch>/<when>` |
| Every issue and pull request, with comments and reviews | `records/repositories/<repo>/{issues,pulls}/<number>.json` | one git commit per repository per night |

Nothing in the job deletes or replaces a saved version. If `main` is wiped, a branch
deleted, an issue emptied, or a whole repository removed, the backup gains a version or
reports a failure, and the earlier nights stay as they were.

**Not copied:** release files, wikis, Actions runs, repository settings and secrets, and
images attached to issues (only their links). A version that came and went between two
nights was never seen.

It protects against losing something on GitHub. It is one copy on this machine's system
disk, so it doesn't outlive that disk; GitHub is the other copy.

## Restore

Work on a copy, so that no mistake touches the backup. The folder is readable without
`sudo`.

```sh
cp -r /var/lib/github-backup ~/rescue
```

**A branch** (rewritten or deleted). List its versions, oldest first, then push the one
you want to GitHub under a new name and look at it there:

```sh
cd ~/rescue/code/some-ui.git
git for-each-ref --format='%(refname)  %(committerdate:iso)  %(subject)' refs/saved/heads/main
git push https://github.com/paulgsc/some-ui <refname from the list>:refs/heads/rescued-main
```

A closed pull request's commits are under `refs/saved/pull/<number>`.

**A whole repository**, as it was on a date. Create an empty one on GitHub, then:

```sh
cd ~/rescue/code/some-ui.git
git for-each-ref --format='%(refname)' refs/saved/heads refs/saved/tags |
  awk -v day=20261220 '{ when = ref = $0; sub(".*/", "", when); sub("/[^/]*$", "", ref); sub("saved/", "", ref)
    if (substr(when, 1, 8) <= day) at[ref] = $0 } END { for (r in at) print at[r] ":" r }' |
  xargs git push https://github.com/paulgsc/<new repo>
```

Dates are UTC. Branches deleted before that day come back too.

**An issue or pull request.** List its versions, then print the one you want:

```sh
cd ~/rescue/records
f=repositories/some-ui/issues/123.json        # or pulls/123.json
git log --format='%h %s' -- $f
git show <commit>:$f | jq -r '.title, .body, (.comment_data[]? | "--- \(.user.login) \(.created_at)", .body)'
```

In a pull request's file the conversation is `comment_regular_data`, `comment_data` holds
the comments on lines of code, and `review_data` the reviews. GitHub can't take an old
issue back under its old number: open a new one with the text.

## Run it now, and check it

```sh
sudo systemctl start github-backup        # returns when it's done
journalctl -u github-backup -n 40         # "<repo> code: saved", "<repo> records: saved"
```

The first run takes one to three hours, mostly reading old pull requests one by one and
waiting on GitHub's limit of 5,000 requests an hour. Later nights only ask for what changed and take minutes.

## When it fails

One repository failing doesn't stop the others. Each run writes
`/var/lib/upgrade-report/metrics/github-backup.prom`, which paulgsc/server's Prometheus
reads and turns into Slack alerts (`infra/prometheus/rules/home.yml`, `home-backup`):

- the last run didn't save something, naming the repository and the part;
- no run has finished for 36 hours, or the metrics are gone.

`journalctl -u github-backup` says why. The next night tries again by itself.

## Disk

About 400 MB to start: 210 MB of code (measured) and roughly 200 MB of issues and pull
requests (estimated from server's). At the pace of late 2026, expect 1 to 2 GB more a year.
`github_backup_size_bytes` in the metrics is the real figure.

With less than 10 GiB free on the system disk it saves nothing and reports a failure, so
it can't be what fills the disk.

It is on the system disk rather than `/mnt/storage` because that one may be missing at
boot, and because it is NTFS, where any program on the machine could delete the backup.
Here only root can.

## How it's built

[github-backup](https://github.com/josegonzalez/python-github-backup) fetches the issues
and pull requests. It overwrites each file in place, so the job commits the folder after
each repository. It isn't used for the code: from its second run it does
`git fetch --force --prune`, which drops what GitHub dropped, and it ignores git's exit
code, so a failed fetch looks like a good one. Plain `git fetch` does that part.

The token is `github-issues-token` ([secrets.md](secrets.md)), made for dotfiles only.
GitHub gives every fine-grained token read access to all public repositories. **If one of
these repositories goes private**, its backup starts failing until the token is given
access to it (Contents, Issues and Pull requests, read) and `git fetch` a login.

`nixos/github-backup/test.sh` (CI runs it) does the bad day for real on throwaway
repositories and restores from it.

## Remove it

Delete the `./github-backup` line from `nixos/configuration.nix` and merge. The timer
goes; `/var/lib/github-backup` stays until you delete it.
