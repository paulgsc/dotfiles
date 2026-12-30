# Typst math authoring in managed Vim

Editing a `.typ` exercise in the managed Vim now gets you three independent
services, not one hand-rolled "HMR" loop:

| Mechanism | Owner | Behavior |
| --- | --- | --- |
| Typst grammar | `vimPlugins.typst-vim` | filetype detection, syntax, indent |
| Semantic editing | ALE + an explicit `tinymist lsp` stdio definition (`pkgs/vim/typst.vim`) | diagnostics/completion from the in-memory buffer |
| Live rendered preview | at most one `tinymist preview` process, following the active Typst buffer | watches the saved file and pushes to the browser on its own |
| Publication | manual `:w` by default; opt-in debounced `:update` per buffer | explicit, not silent autosave |

Files: `pkgs/vim/typst.vim` (ALE definition, preview lifecycle, live-write
toggle, snippet mappings), `pkgs/vim/snippets/typst.json` (structural
snippets), both sourced/loaded by `pkgs/vim/default.nix`.

## Why the old integration didn't work

The previous config set `g:ale_linters.typst = ['tinymist']` without ever
calling `ale#linter#Define('typst', ...)`. Upstream ALE (pinned at
`dense-analysis/ale@2a3af30f`) ships a Typst *fixer* (`typstyle`) but no
linter/LSP definition at all, so that name never resolved to anything —
confirmed by cloning that exact revision and checking
`supported-tools.md`. Installing the `tinymist` executable doesn't change
that; ALE only knows about linters it has an explicit definition for.

Separately, the old preview autocmd killed and relaunched
`tinymist preview` on every `TextChanged`/`TextChangedI`, invoked against
the file *on disk*. Two things make that actively counterproductive:

- `tinymist preview` is itself a filesystem watcher. Verified directly
  against the pinned binary (`tinymist` v0.14.18, matching
  `nixpkgs` `02e08985a2...`): a single long-running `tinymist preview`
  process picks up and recompiles a plain `:w`-saved change with no
  restart at all. Killing and relaunching it on every keystroke churns the
  process for no benefit and reintroduces PID/port races.
- The old restart still only ever read the last saved snapshot — it never
  transmitted the in-memory buffer — so it could not have shown unsaved
  edits regardless of how eagerly it restarted.

## Commands

One discoverable, tab-completable entry point:

```vim
:TypstPreview {start|stop|restart|status|open|help}
```

- `start` — validate the current buffer as a readable ordinary Typst file,
  make it the desired preview target, and converge. A no-op (same PID) if
  it's already running for that same file. Also runs automatically on
  buffer navigation (see "Active-buffer lease" below); the automatic call
  is quiet about the routine cases (an unsaved new buffer, a same-target
  duplicate). Only an explicit `start` reports those with a message.
- `stop` — clear the desired target and stop the owned preview job.
  Reports `stopping` immediately, `stopped` only once the process has
  actually exited — `job_stop()` only *requests* termination, so the port
  may still be held for a moment after this returns. While you remain in
  the same buffer, the preview stays stopped until an explicit `start` or
  a later leave-and-return navigation.
- `restart` — captures the current buffer's path, then stops and starts
  it again even if it was already running (recovery). Invoking it from a
  non-Typst or transient buffer is a plain error and never touches a
  healthy preview running elsewhere.
- `status` — phase, actual `job_status()`, **desired** entrypoint (the
  latest buffer navigation selected) as well as **actual** entrypoint
  (what the job currently is or is shutting down), bind address, public
  URL, the address Tinymist itself reported listening on, and the last
  failure. Desired and actual legitimately differ while switching,
  stopping, or waiting for a new buffer's first save. A cached
  `starting`/`listening` phase is reconciled against the live job status
  here, so this can never claim a browser-ready service for a job that's
  actually dead.
- `open` — echoes the public preview URL to copy into the Windows
  browser. Refuses (with an error) unless the phase is verified
  `listening`, reconciled the same way. Never tries to launch a remote
  GUI browser itself.
- `logs` — opens a Vim terminal following tinymist's persisted stderr
  live (`tail -F` on `g:typst_preview_log_file`) and echoes the exact log
  path first, so it can equally be `tail -F`'d from an adjacent tmux pane.
  Entering this terminal buffer is itself a transient surface (see below)
  and never stops the preview it's following.
- `help` (also bare `:TypstPreview`, `-h`, `--help`) — the above in one
  screen, plus the current phase/desired/entry/bind/url/log path.

## Active-buffer lease

`let g:typst_preview_auto = 0` turns the automatic start off and leaves
`:TypstPreview start` working. `reading` sets it, because it runs a page of
its own ([reading.md](reading.md)).

The preview follows the current *ordinary* Typst file, not "whatever was
opened first" (the [previous
behavior](https://github.com/paulgsc/dotfiles/pull/43) kept one preview
running until `VimLeavePre` regardless of what you switched to). A small
reconciler in `typst.vim` (`s:ConvergePreview`) keeps one durable fact —
`desired_entry`, the latest buffer navigation's target — and asynchronously
makes the running job match it:

- **Enter a saved `.typ` file** — it becomes the desired target. If a
  different file's preview is running, that job gets exactly one stop
  request; the new one starts once the old one has actually exited (never
  two Tinymist processes at once, and never a start racing the old job's
  port).
- **Re-enter the file already being previewed** (duplicate `BufEnter`,
  window/tab switch, a redundant filetype re-detection, a repeated save)
  — a no-op: same PID, same job, nothing restarts.
- **Enter a different saved `.typ` file** — the running job for the old
  file stops; the new file starts once that stop is confirmed.
- **Enter an ordinary non-Typst file** (`code.rs`, a `.nix` file, ...) —
  the preview stops. There is no running job to switch to another file
  later reopens.
- **Enter a transient surface** — `:TypstPreview logs`' own terminal,
  `:help`, a file picker (NERDTree/FZF), Fugitive's status buffer, a
  quickfix/location-list window — none of these are replacement files, so
  the current preview target is left exactly as it was. This is what lets
  you browse for the next file, or watch the preview's own log stream,
  without losing what's currently rendering.
- **Enter a brand-new, unsaved Typst buffer** — it becomes the desired
  target immediately, and any old preview stops, but nothing starts until
  the buffer's first successful write makes it a readable file. Every
  save after that first one is idempotent (same PID).
- **Rapid navigation** (switching faster than a stop can complete)
  collapses to whatever was *most recently* desired when the old job's
  exit is finally confirmed — an intermediate file you passed through on
  the way never starts.
- **Exit Vim** — the owned job stops, as before.

`:TypstPreview stop`/`restart` are explicit overrides of the same
mechanism: `stop` clears the desired target outright (so it stays stopped
in the current buffer until you `start` again or navigate away and back);
`restart` keeps the current buffer as the desired target but forces a
fresh process even though the reconciler would otherwise treat "already
running this exact file" as a no-op.

This intentionally does **not** try to retarget a running Tinymist process
in place — the CLI entrypoint is fixed at process start, and the fixed
public URL/port mean only one process is ever meant to be listening — so a
file switch is always a serialized stop-then-start, never a live
reconfiguration.

`:TypstPreviewStart`/`Stop`/`Restart`/`Status`/`Open` remain as thin
compatibility aliases for the equivalent subcommand, but this document and
any new mappings should only teach the `:TypstPreview` form.

- `:TypstLiveWriteToggle` — buffer-local opt-in: after this is on, a quiet
  pause in typing triggers `:update` (writes only if modified) **while
  that buffer is still the active one**. Off by default; never a blanket
  autosave policy for every `.typ` file. See "Live-write: active-buffer
  only" below for what changed here and why.

`g:typst_preview_bind` (default `'nixos.local:3141'`) and
`g:typst_preview_url` (default `'http://nixos.local:3141/'`) are separate
variables, overridable in a personal vimrc if ever needed: one is what
Tinymist is told to listen on, the other is what the browser is told to
visit, and neither is ever inferred from the other. They must, however,
name the same host and port — see "Preview address" below for why — and
`:TypstPreview start` validates that before ever spawning `tinymist`,
refusing (loudly, on an explicit start; quietly into `last_error` on the
automatic `FileType` trigger) a configuration that names different hosts.

`nixos/port-configuration/default.nix` still restricts `3141/tcp` to the
LAN subnet at the firewall; this is unrelated to the host used above and
stays in place regardless of what `g:typst_preview_bind` is set to.

Diagnostics come from ALE talking `textDocument/didChange` to `tinymist lsp`
over stdio — independent of whether the preview is running, and independent
of whether the buffer has been saved.

## Preview address: `--data-plane-host`, not deprecated `--host`

`tinymist preview --data-plane-host <bind>` is used, with an explicit
`--control-plane-host 127.0.0.1:0` alongside it and no `--host` at all.
This replaced an earlier version of this integration that used `--host`
deliberately; verified directly against the pinned v0.14.18 binary that
the newer approach is strictly better:

### Why `bind` and `url` must name the same host

Confirmed directly against the pinned tinymist v0.14.18 source
(`crates/tinymist/src/tool/preview/http.rs`, `is_valid_origin_impl`):
every WebSocket upgrade request is checked against an *expected Origin*
computed from `--data-plane-host`'s own hostname — not from the concrete
address the OS actually bound, and not from the URL a browser visits. A
plain `GET /` performs no such check, so an earlier version of this
integration (bind `0.0.0.0:3141`, browse `http://nixos.local:3141/`) would
serve the HTML shell and report `listening` normally, then silently fail
the WebSocket upgrade the moment the page tried to connect — the frontend
stayed permanently blank with no further symptom short of a browser
network trace or tinymist's own stderr (`Connection with unexpected Origin
header. Closing connection.`). `0.0.0.0` is not on tinymist's short list of
exempt origins (`localhost`/`127.0.0.1`, VS Code webviews, Gitpod, a
configured VS Code proxy URL); nothing LAN-hostname-shaped is. Keeping
`g:typst_preview_bind`'s host equal to `g:typst_preview_url`'s host is
what actually satisfies this pin, and `s:ValidatePreviewConfig()` in
`typst.vim` enforces it before ever spawning `tinymist`. `err_cb` also
recognizes that exact rejection string directly, in case some other
override ever reintroduces it, and marks the preview `failed` rather than
leaving it looking `listening`.

- With no `--host` given, Tinymist's `static_file_host` (the frontend/
  WebSocket listener) defaults to the same address as `data_plane_host`
  rather than a separate compatibility split — confirmed directly: the
  stderr log lines `Data plane server listening on: <addr>` and
  `Static file server listening on: <addr>` report the *same* address
  when only `--data-plane-host` is passed. One socket serves everything a
  browser needs; `--host`'s deprecated compatibility path is never
  invoked.
- `--control-plane-host 127.0.0.1:0` asks the OS for an ephemeral port
  for Tinymist's internal control channel instead of leaving it on the
  hidden default (`127.0.0.1:23626`). Confirmed directly that the hidden
  default can be occupied by something unrelated to this feature, and
  when it is, Tinymist logs the data-plane listener as ready and *then*
  panics trying to bind the control channel, aborting the whole process a
  moment later — an avoidable false-`listening` window that pinning this
  to an OS-assigned port removes entirely.
- A port already in use on the *advertised* (data-plane) address still
  makes the process abort outright before ever logging a listening line
  for it (a Rust panic, `AddrInUse`), confirmed directly — not silently
  serving stale content. `typst.vim`'s `err_cb` watches stderr (tinymist
  logs there exclusively, not stdout) for `Address already in use` /
  `panicked at` and marks the preview `failed` rather than leaving a
  false `listening` status; `:TypstPreview status`'s reconciliation
  against the live job additionally catches the case where the process
  dies for any other reason before that stderr line is even parsed.

## Live tracing: `:TypstPreview logs`

`err_cb` already receives every stderr line tinymist writes, for the
lifecycle parsing above; it also appends each one, timestamped, to
`g:typst_preview_log_file` (default `$XDG_STATE_HOME/tinymist-preview.log`,
falling back to `~/.local/state/tinymist-preview.log` when
`$XDG_STATE_HOME` is unset — the parent directory is created with `0700`
permissions if missing). `:TypstPreview logs` opens a Vim terminal running
`tail -F` on that file and echoes the exact path first, so the same file
can be followed from an adjacent tmux pane instead if preferred.

There is deliberately no `--log-filter` flag or `TINYMIST_LOG` variable
wired into the `tinymist` invocation: confirmed directly against the
pinned v0.14.18 source (`crates/tinymist/src/log.rs`) that neither exists
at this pin — `InitLogOpts` is a fixed struct and per-module verbosity
(`tinymist`, `tinymist_preview`, …) is hardcoded from it, not configurable
from the CLI or environment. (Tinymist's own docs describe such a flag on
a newer, unpinned revision; it does not apply here.) There is accordingly
nothing to pass tinymist for this — the value here is purely in persisting
and following the stream Vim was already receiving, without wrapping
`tinymist` in a shell pipeline, which would break `job_stop()`'s signal
delivery and `err_cb`'s line-by-line callback.

## Live-write: active-buffer only

`:TypstLiveWriteToggle`'s debounced `:update` only ever fires while its
buffer is still the current buffer in the current window. There is no
searching other tabs and no borrowing another window to reach a buffer
that has been hidden entirely — leaving the buffer (`BufLeave`)
synchronously flushes it (if dirty) and cancels the pending timer instead
of trying to reach it again later wherever it ends up.

This replaced an earlier, stronger contract that *did* survive tab
switches and fully hidden buffers, built up over several rounds of
fixing genuinely subtle bugs in that machinery (cross-tab window lookup,
borrowing a window under `'nohidden'` without losing the user's actual
alternate-buffer navigation state, and more). That contract was never an
explicit requirement of the actual authoring workflow this feature
serves — "autosave this exercise after a quiet pause while I'm working on
it" does not obviously imply "keep finding and background-saving it after
I've moved on to something else entirely" — and it added real surface for
a guarantee nothing here actually asked for. Sunk review cost is not a
product requirement on its own; the simpler, bounded contract is
preferred.

## Snippets

`vim-vsnip` (`<C-j>` expand/next placeholder, `<C-h>` previous placeholder,
insert and select mode, mapped buffer-locally to Typst buffers only — not
a global editor default other filetypes inherit) with a small structural
grammar in `pkgs/vim/snippets/typst.json`, added to `g:vsnip_snippet_dirs`
(the additive list vsnip merges alongside its own primary
`g:vsnip_snippet_dir`, confirmed against the pinned vsnip source) rather
than overwriting `g:vsnip_snippet_dir` itself — a personal snippet
directory set there stays intact: `eqi`/`eqb` (inline/block equation shells),
`frac`, `sqrt`, `root`, `sum`, `prod`, `int`, `lim`, `align` (aligned
derivation), `cases`, `mat`, `vec`. Every one of these was compiled and,
where layout mattered (the aligned derivation, cases), rendered to PNG
against the pinned Typst 0.14.2 compiler to confirm both syntax and visual
correctness before being committed.

Deliberately not snippet-ified: named symbols and functions (`alpha`, `pi`,
`RR`, arrows, relations) — those are ASCII already and are what Tinymist's
own completion is for (confirmed working: completing `sq` inside math
returns `sqrt`/`square` via a real `textDocument/completion` request
against the pinned binary). Conceal is not enabled; it would hide the
source grammar this loop exists to make comfortable.

## Rebuild

```bash
home-manager switch --flake .#"paulg@nixos"
```

No NixOS-level change is needed — the port rule already exists.

## Verification matrix

Checked in an isolated sandbox against the exact pinned versions
(`tinymist` v0.14.18, `ale@2a3af30f`, `typst-vim@1d5436c`,
`vim-vsnip@9bcfabe`, real headless Chromium, and a real PTY-driven
interactive Vim session for the timing-sensitive checks) but **not**
against the real NixOS host, its firewall, or an actual Windows browser —
those need a run on the real machine:

- [x] Typst filetype/syntax/indent load from `typst-vim` alone.
- [x] `ale#linter#Get('typst')` includes `tinymist` after sourcing
      `typst.vim`.
- [x] ALE produces real diagnostics (`unclosed delimiter`, `expected
      comma`) against an in-memory, never-saved buffer via the real ALE
      engine, not just a raw LSP probe.
- [x] `textDocument/completion` inside math returns `sqrt`/`square`.
- [x] `:TypstPreview` dispatches `start`/`stop`/`restart`/`status`/`open`/
      `logs` correctly; bare `:TypstPreview`, `help`, `-h`, `--help` all
      print the same usage; an unknown subcommand errors; tab completion
      lists all seven subcommands and filters correctly by prefix (`st` →
      `start`/`stop`/`status`). The six `TypstPreview*` compatibility
      aliases (including the added `TypstPreviewLogs`) and
      `TypstLiveWriteToggle` are all still defined after sourcing.
- [x] Regression test for this exact class of bug: with
      `g:typst_preview_bind` and `g:typst_preview_url` set to different
      hosts (reproducing the original `0.0.0.0`-bind-vs-`nixos.local`-url
      default) *before* the `FileType` autocmd fires, the automatic start
      attempt is rejected by `s:ValidatePreviewConfig()` — `phase=failed`
      with an explanatory `last_error`, no job ever spawned — without
      raising a Vim error from inside the autocmd (which could otherwise
      cut off another plugin's own `FileType typst` autocmd in the same
      dispatch); an *explicit* `:TypstPreview start` with the same
      mismatch does raise one. Setting both to the same host passes
      validation and proceeds to the normal `job_start()` path. Verified
      directly against the real `pkgs/vim/typst.vim` (autoload-stubbed
      `ale#`/`vsnip#` functions, no real `tinymist` binary) rather than a
      reimplementation.
- [x] `vim-vsnip` finds snippets from both `g:vsnip_snippet_dirs` (this
      plugin's managed set) and a separately-configured `g:vsnip_snippet_dir`
      (simulating a user's own pre-existing snippet directory) at once —
      neither displaces the other. All 13 managed snippets carry correct,
      compiler-verified Typst syntax. The `<C-j>`/`<C-h>` mappings are
      buffer-local (confirmed via `maparg(..., 0, 1).buffer ==# 1`) and
      absent entirely in a non-Typst buffer.
- [x] A persistent `tinymist preview` process recompiles on save without
      being restarted; started via `--data-plane-host` (not the deprecated
      `--host`), confirmed to report the same address for both the data
      plane and static-file listeners.
- [x] Occupying Tinymist's hidden default control-plane port (`23626`)
      does not block the advertised data-plane listener from reaching
      `listening`, because `--control-plane-host 127.0.0.1:0` no longer
      leaves that channel on the conflictable default.
- [x] A port conflict on the advertised address produces a hard,
      observable failure rather than a false "still running" status
      (`:TypstPreview status` reports `failed`).
- [x] `:TypstPreview stop` reports `stopping` immediately and only reaches
      `stopped` once the process has actually exited, never the reverse.
- [x] `:TypstPreview status`/`open` reconcile a cached `starting`/
      `listening` phase against the live `job_status()`: after killing the
      owned process out-of-band (bypassing `stop` entirely), polled
      repeatedly, status never reports `listening` at any tick where
      `job_status()` itself has already stopped returning `run` — the only
      observed lag is Vim's own job-status cache catching up to the kill,
      not anything added on top of it.
- [x] A missing/non-spawnable `tinymist` executable never leaves the
      preview stuck reporting `starting` indefinitely; it reaches `failed`
      with a recorded last-error (in this sandbox's Vim build, via the
      normal async exit path rather than a synchronous `job_start()`
      failure — the synchronous check is retained regardless, since
      `:help job_start()` documents it as possible on other platforms).
- [x] **Active-buffer lease**, driven end to end through Vim's real
      `job_start`/`job_stop`/`err_cb`/`exit_cb` machinery against a fake
      `tinymist` standing in for the pinned binary (prints the same
      "Static file server listening on" stderr line, holds until `SIGTERM`,
      then exits after a deliberate delay so the asynchronous shutdown
      window is real, not simulated) — not a re-implementation, the actual
      `pkgs/vim/typst.vim` sourced with `ale#`/`vsnip#` autoload stubs:
      - entering a saved file starts it; every duplicate route (explicit
        `start`, a redundant `FileType` re-fire, opening and closing a
        quickfix window while the buffer stays current) leaves the same OS
        PID, same job, same `generation` untouched;
      - entering a different saved file requests exactly one stop of the
        old job and starts the new one only after that exit is confirmed
        (observed serialized in the old job's own timestamped log: `EXIT`
        for A strictly before `START` for B, never overlapping);
      - entering an ordinary non-Typst file stops the preview with no
        replacement;
      - opening/closing a quickfix window while a file is being previewed
        never changes `desired`/`entry`/the job's PID;
      - rapid navigation collapses correctly in both directions verified:
        A → B → (ordinary file) before A's exit completes starts neither B
        nor anything else once the dust settles, and A → B → D before A's
        exit completes starts D exactly once and B never starts at all —
        in both cases `desired_entry` was overwritten twice during a single
        in-flight shutdown and only its final value was ever acted on;
      - a brand-new unsaved buffer stays `stopped` with no job for 100ms
        after `FileType typst` fires, starts on its first `:write`, and
        two further saves keep the same PID;
      - `:TypstPreview stop` reaches `stopped` with `desired=(none)`;
        leaving to an ordinary file and back to the same buffer resumes
        automatically; `:TypstPreview restart` on an already-listening file
        forces a genuinely new PID; `:TypstPreview restart` invoked from a
        transient surface (a quickfix window) errors without touching the
        still-healthy, still-same-PID job running elsewhere;
      - `:TypstPreview stop`, followed by a plain `:w` in the *same* buffer
        (never left) — twice — stays `stopped`; leaving to an ordinary file
        and back resumes it automatically as above; an explicit `start`
        immediately after `stop` (again without leaving) also clears the
        stop, and a subsequent resave keeps the same PID rather than
        re-triggering a fresh start. A caught-in-review regression: an
        earlier revision reconciled `BufWritePost` identically to
        `BufEnter`/`FileType`, so a bare resave right after an explicit stop
        silently restarted the preview from underneath the "stays stopped"
        contract above — fixed by having only a real navigation event
        (`BufEnter`/`FileType`) clear the buffer-local marker `stop` sets,
        so a mere save can no longer undo it;
      - an explicit `:TypstPreview restart` whose actual (re)start is
        deferred to `s:OnPreviewExit`'s continuation (it raced a
        still-in-flight stop, or the file was already listening and
        restart forces a fresh stop+start) still reports a bind/url
        validation failure via `echoerr`, not just `phase=failed` silently
        — confirmed by restarting a listening file after deliberately
        mismatching `g:typst_preview_bind`/`g:typst_preview_url`. Another
        caught-in-review regression: the original PR #43 code passed a
        hardcoded `0` (explicit) through this exact deferred continuation
        for precisely this reason; the active-buffer-lease rewrite
        hardcoded `1` (automatic, quiet) instead, silently downgrading an
        explicit restart's failure to something only visible via `status`.
        Fixed by recording `desired_auto` alongside `desired_entry` itself
        (set together in `s:SetDesiredEntry`, and directly in
        `TypstPreviewRestart`'s direct-assignment path) and having
        `s:OnPreviewExit` reconverge with `s:preview.desired_auto` instead
        of a hardcoded value. A closing-review pass then caught the
        obvious follow-on gap in that same fix: `s:SetDesiredEntry` was
        still unconditionally overwriting `desired_auto` on *every* call,
        so an automatic re-observation of the exact same target (a
        `BufWritePost` firing on a plain resave of the very file an
        explicit `restart` was still waiting to stop, or a duplicate
        `FileType`/`BufEnter`) would silently flip a recorded explicit `0`
        back to automatic `1` while the real (re)start was still pending —
        undoing the fix above through a slightly different door. Fixed by
        only overwriting `desired_auto` when the call is itself explicit
        or the target actually changed; a same-target automatic call now
        leaves whatever origin is already recorded alone. Confirmed with
        the precise failing sequence: `restart` a listening file (desired
        target unchanged, `desired_auto=0`), resave that same buffer while
        the old job is still exiting (`desired_auto` stays `0`, not
        clobbered to `1`), then break `bind`/`url` before the deferred
        start lands — the validation failure still reaches `echoerr`;
      - re-sourcing this file while a preview started by a version of it
        predating `desired_entry` is still running no longer leaves the
        preview stuck: that job's `err_cb`/`exit_cb` are permanently bound
        to the old script instance's own (`pending_start`-based) callbacks,
        which the new code cannot retarget, so on detecting an old-shaped
        dictionary the new code requests that inherited job's termination,
        bumps `generation` so the stale callback becomes a no-op whenever
        it does eventually fire, and immediately adopts "no job" from its
        own perspective rather than waiting on a callback it doesn't own —
        there being no Vim API to redirect an already-running job's
        callbacks, this is a deliberate, one-time exception to letting
        `exit_cb` be the sole serialization boundary, scoped to exactly
        this migration. This covers both an inherited job the old code
        hadn't yet asked to stop, and — a distinct case a first pass at
        this fix missed, since it only checked `!stopping` — one the old
        code had *already* asked to stop but whose exit hadn't yet
        confirmed at the moment of re-source; either way the old callback
        would otherwise have cleared the job while only ever checking its
        own `pending_start`, never the new `desired_entry`. Confirmed by
        actually sourcing the pre-this-PR `typst.vim`, starting a preview
        under it, then sourcing the current file on top — both while that
        job was still plainly listening, and separately while its stop had
        already been requested but not yet confirmed — then navigating to
        a different file in both cases: the inherited job's slot cleared
        immediately and the new target started cleanly with a fresh PID,
        unaffected when the old (by then generation-stale) process actually
        exited afterward. A plain re-source of an *already*-migrated file
        (the common case — rebuilding after an unrelated edit) leaves a
        healthy running preview completely untouched, since the migration
        guard only fires once, the first time this shape of state is
        inherited; the one accepted trade-off is that the very next start
        request right after such a migration can occasionally race the old
        process's actual OS-level exit and see one harmless "address
        already in use" failure (already a handled, non-corrupting state)
        before a subsequent retry succeeds.
      One case was deliberately not hardened: refiring `FileType typst` on
      the *same* buffer without ever leaving it, immediately after an
      explicit `:TypstPreview stop`, does restart the preview in this
      implementation, rather than staying stopped. Real Vim does not raise
      `BufEnter`/`FileType` for a buffer you never left, so this has no
      realistic trigger under `typst-vim`'s normal one-time filetype
      detection; tracking "was this buffer actually re-entered" separately
      from "what does this buffer's current state say" would be exactly
      the kind of second, event-shaped state variable this design
      deliberately avoided. Noted here rather than silently decided.
- [x] `:TypstLiveWriteToggle`'s active-buffer-only contract: a burst of
      typing produces exactly one `:update` after the configured quiet
      interval while the buffer stays current (not one per keystroke);
      leaving the buffer before the quiet interval elapses (`:hide edit`
      or `:tabnew` to another file, both while the buffer is dirty)
      flushes it synchronously and cancels the pending timer, rather than
      the previous cross-tab/hidden-buffer-reaching behavior — parking a
      dirtied buffer in another tab no longer results in a later
      background write reaching back into it, because it was already
      flushed at the moment it was left.
- [ ] **Needs the real host:** `http://nixos.local:3141` reachable from
      the actual Windows browser over the LAN, *and* the WebSocket upgrade
      itself reaching `101 Switching Protocols` with a visible document
      render — not just the HTML shell loading (firewall + mDNS + real
      network path — nothing in a sandbox can stand in for this). A real-
      host report against an earlier `0.0.0.0`-bind default found exactly
      the gap this distinction is for: the shell loaded, `status` said
      `listening`, and the page stayed blank because the WebSocket upgrade
      was failing tinymist's Origin check underneath — see "Why `bind` and
      `url` must name the same host" above. Confirm both that this no
      longer happens with `bind=url`-host `nixos.local`, and, as a
      negative check, that `:TypstPreview logs` (or `status`) visibly
      reports the old failure mode if `bind` is temporarily reset to
      `0.0.0.0:3141`.
- [ ] **Needs the real host:** browser continuity across a target switch.
      With the preview page already open and rendering file A, navigating
      Vim to file B should eventually render B in the *same* browser tab
      with no manual reload — the pinned Tinymist frontend's WebSocket
      client retries a closed connection after one second
      ([`tools/typst-preview-frontend/src/ws.ts`](https://github.com/Myriad-Dreamin/tinymist/blob/v0.14.18/tools/typst-preview-frontend/src/ws.ts)),
      which is evidence the reconnect is plausible, not proof it renders.
      Confirm: open the URL once, see A, switch Vim to B, watch the
      WebSocket disconnect/retry/reconnect in the browser's network panel,
      and see B actually rendered (not just a reconnected-but-blank page);
      then switch to an ordinary file and confirm the tab goes
      unavailable/errors rather than showing stale content.
- [ ] **Needs the real host:** `ss -ltnp | grep 3141` after
      `home-manager switch`, to confirm the address actually bound matches
      what's configured, and specifically that binding literally to the
      hostname `nixos.local` (rather than `0.0.0.0`) resolves to the LAN
      interface at bind time and not to loopback — nothing in this sandbox
      can exercise the host's actual mDNS/`nss-mdns` self-resolution.
- [x] `nix build .#vim-custom` / `nix flake check` — no `nix` binary was
      available in the sandbox this was originally built in, but the
      repository's own `nix flake check + build` GitHub Actions workflow
      has since run this exact Nix expression (the two added plugins, the
      `source ${./.}/typst.vim` line) against the pinned nixpkgs and
      passed on PR #43's head.
- [ ] **Needs the real host — reported broken:** repeated hot-reload after
      the first save. A real-machine report says the preview compiles once
      but does not visibly update on subsequent `:w` saves of the same
      entry. `tinymist preview` is a genuine long-lived filesystem watcher
      (confirmed against its `v0.14.18` source: `WatchService::run()`
      compiles once, then loops on filesystem interrupts via
      `notify::RecommendedWatcher`), so a static render is not expected
      behavior — but that same source documents its rename/remove watch
      recovery as "untested and quite probably buggy," and Vim's default
      `'backupcopy'` ("auto") can replace the saved file's inode via a
      rename-based write depending on the heuristic Vim's build picks for
      a given file/filesystem, which a `notify`-based watch can lose track
      of. `typst_preview_lifecycle` now forces `setlocal backupcopy=yes`
      for Typst buffers (copy-then-overwrite-in-place, never rename) to
      remove that ambiguity outright. This could **not** be confirmed as
      the actual cause in the sandbox available here: on this sandbox's
      filesystem, plain `'auto'` already preserved the inode across a save
      for a simple single-link file, so the failure mode this fix targets
      never reproduced here to be falsified either way. The real host's
      Vim build and filesystem may make a different heuristic choice. The
      preview invocation has since also switched from deprecated `--host`
      to `--data-plane-host`/`--control-plane-host 127.0.0.1:0` (see
      "Preview address" above) — a second candidate fix for the same
      report, on the theory that the deprecated compatibility split could
      itself be a source of transport instability, though nothing in the
      sandbox evidence specifically implicated it over the `backupcopy`
      explanation. Both changes are safe and correct independent of which
      one (if either) was the actual cause.
      **Needs, on the real host:** confirm `:setlocal backupcopy?` reads
      `yes` for a Typst buffer, then perform at least two direct `:w`
      saves with visibly different content and confirm the browser
      updates after each one (not just the first). If the browser still
      doesn't update, capture `tinymist preview`'s own stderr across both
      saves (run it directly from a terminal, outside Vim, to rule out the
      Vim lifecycle code entirely) to see whether a filesystem event and a
      recompile are actually being logged for the second save — that
      isolates a watcher-level failure from a browser/WebSocket-transport
      one.
- [ ] **Open user decision:** literal PDF output was not requested and is
      not implemented. The live web preview is being treated as satisfying
      "PDF preview" for this first slice (Tinymist's own docs recommend
      web preview over PDF preview when available, since PDF preview adds
      both compile and reader-refresh latency). If literal PDF bytes are
      actually required, that's a separate, additive command
      (`typst watch entry.typ output.pdf` plus an auto-reloading reader)
      — nothing above needs to change to add it later.
