# Rust toolchain store

A composite action that hands a CI job a pinned Rust toolchain from a keyed,
immutable store under the account's home. No job that uses it runs `rustup`
against a home another job can reach.

```yaml
- name: Rust toolchain
  uses: ./.github/actions/rust-toolchain-store        # in this repository
# from another repository, pin a full commit sha on this repository's main:
- uses: qontinui/qontinui-schemas/.github/actions/rust-toolchain-store@<40-hex sha>
```

With no inputs it reads `rust-toolchain.toml` in the step's working directory.
Linux only (x86_64 and aarch64, glibc). The host needs bash 5, `flock` (util-linux),
`curl`, `sha256sum`, `getent`, GNU `stat`, and `timeout` from GNU coreutils or
uutils (Ubuntu 26.04). Only those two: the check tells a binary that could not
be started from one that was started and failed by the message `timeout`
prints, and it knows their two wordings.

## Why it exists

On 2026-12-12 five jobs on one host started within a second of each other. All
five ran as one Unix account, and each ran `rustup default` and
`rustup component add` against that account's one rustup home. Four rolled back
while the fifth was still installing into the same directory. The home was left
listing `cargo` as an installed component with `bin/cargo` gone, `rustup`
answered "up to date" from then on, and Rust jobs on those runners failed from
13:35Z until someone with a shell on the host repaired the toolchain by hand
later that day.

Nothing serialised those writes, nothing checked the toolchain before using it,
and nothing could repair it without a person. The store removes the shared
writer, checks before every use, and repairs itself. Plan:
`2026-12-13-nilan-ci-runners-share-one-rustup-home-so-concurrent-jobs-corrupt-the-toolchain`.

## Layout

```
<store> = <account home>/.cache/qontinui-rust-toolchains/v1
  locks/<key>.lock                          the flock target; never removed
  entries/<key>/                            a published entry: a complete, read-only rustup
                                            home holding one toolchain
  entries/.staging-<key>-<epoch>-<random>   an install in progress, or what a killed one left
  entries/.broken-<key>-<epoch>-<random>    an entry that failed verification, moved aside
  used/<key>                                last-use marker (its mtime)
<key>   = <channel>-<host triple>-<16 hex of sha256 over channel, host triple, profile,
          sorted components, sorted targets>
```

The account home comes from the passwd entry (`getent passwd`), never from
`$HOME`: several jobs replace `$HOME` with a job-local directory, and the store
must be the one place every job of the account agrees on. The store's directory
name does not end in `-ci`, because the host's job-started hook applies its disk
policy to every `<home>/.cache/<name>-ci`; a `store-root` under such a directory
is refused.

An entry is a whole rustup home. `entries/<key>/toolchains/<channel>-<host triple>/`
is the toolchain, `entries/<key>/cargo/bin/` holds the entry's own `rustup` and
its proxies, and `entries/<key>/toolchain-store.manifest` records what was
installed, by which `rustup-init`, when and by which runner.

The key's hashed text is five lines, `channel=`, `host=`, `profile=`,
`components=` and `targets=`, with each list sorted, de-duplicated and joined by
commas. So `["rustfmt", "clippy"]` and `["clippy", "rustfmt"]` are one key, and
a request that adds a target or a component is a different one.

## What the action does on every job

1. **Resolves the request** (see "The request" below) and refuses a moving
   channel, a host without `flock`, and a store root on a network filesystem.
   The last two name the host as at fault.
2. **Shared lock, verify, use.** If `entries/<key>` exists and verifies, it
   touches `used/<key>`. Role `reused`.
3. **Otherwise the exclusive lock**, with a bounded wait (`lock-wait`, 900 s).
   On expiry the step fails and prints the last installer recorded in the lock
   file. It then looks again: an entry another job published meanwhile is
   reused.
4. **A damaged entry is renamed aside** to `.broken-…`. It is never edited in
   place. An entry that could not be verified is left where it is and the
   step fails with exit status 3 (see "Damaged, or not verified").
5. **Installs privately.** It removes any leftover `.staging-<key>-*`, creates a
   new one, downloads the pinned `rustup-init` into it, checks its sha256
   against a literal in `store.sh` before the file is made executable, and runs
   it with `RUSTUP_HOME` and `CARGO_HOME` both inside the staging directory and
   `--no-modify-path`.
6. **Verifies, seals, publishes.** It verifies the staging tree, writes the
   entry's manifest, runs `chmod -R a-w`, then renames the staging directory to
   `entries/<key>`. Both names are in one directory, so publication is one
   `rename`. Role `installed`.
7. **Evicts** (see "Eviction").
8. **Hands over.** It exports `RUSTUP_HOME=<entry>` and
   `RUSTUP_TOOLCHAIN=<channel>-<host triple>`, appends three lines to
   `$GITHUB_PATH`, sets its outputs and prints the evidence line.

### Verification

Verification reads the toolchain's own records. `lib/rustlib/components` names
the installed components, and each `lib/rustlib/manifest-<component>` lists that
component's files relative to the toolchain root, one `file:<path>` line each
(a 1.95.0 install with clippy and rustfmt: five components, 157 lines, the
first line of the cargo manifest is `file:bin/cargo`). Every listed file must
exist; `rustc`, `cargo` and `rust-std` and every requested component must be
listed; a requested target must be listed as exactly `rust-std-<target>`;
`rustc -vV` and `cargo -V` must run and report the channel; the entry's own
`rustup` must be present; and a published entry's manifest must name its key.
The incident's state fails at `file:bin/cargo`.

rustup records `clippy` as `clippy-preview-<triple>`, `rustfmt` as
`rustfmt-preview-<triple>`, and a component with no target, such as `rust-src`,
under its bare name. A requested component matches any of those spellings.

### Damaged, or not verified

Verification has three outcomes, and only one of them moves an entry.

| Outcome | What was seen | What the step does |
|---|---|---|
| verified | every check above passed | uses the entry |
| **damaged** | the entry is not a directory; a record, a manifest or a listed file is missing; a manifest holds an unsafe path; `bin/rustc` or `bin/cargo` is not executable; or `rustc -vV` or `cargo -V` **was started** and exited with a status of its own (1 to 123, or 127 without `timeout`'s could-not-start message), or exited 0 without its version line, or reported another version | under the key's exclusive lock, renames the entry aside and installs again |
| **could not verify** | every record and file is present, and `rustc -vV` or `cargo -V` gave no answer of its own: `timeout` stopped it at its 60-second bound (exit 124); `timeout` itself failed (125); the binary could not be invoked (126); `timeout` reported that it could not start it (127 with `failed to run command` from GNU, `failed to execute process` from uutils); it ended with a status of 128 or above (a death by signal: 137 is a kill, which is also what an out-of-memory kill gives, and an abort, 134, or a segmentation fault, 139, is counted here too); or the machine has no `timeout` to run it under | fails **this job** with exit status 3 and the message `could not verify the entry; it was left in place`. The entry is not renamed, not replaced and not edited |

The third row exists because a job does not hold the lock while it builds. Jobs
that verified the entry earlier are still compiling from that path, and a probe
that was stopped on a loaded or memory-short machine says nothing about the
entry. Moving it aside would take the toolchain from those jobs on no evidence.
Every check of what is on disk runs before the first probe, so a tree that
reaches a probe has all its listed files.

The probe runs under `LC_ALL=C`, so `timeout`'s message is the same text in
every locale. The version is read from the binary's own line (`release: ` for
`rustc`, the line whose first word is `cargo` for `cargo`), so a warning or a
loader message printed before it is not taken for a version. A status of 128
or above is always read as "could not verify", whatever sent the signal.
That includes a binary whose own bytes make it crash every time: no job moves
such an entry, every job on the key fails with exit 3, and a person has to act
(see "Repairing by hand"). The other choice, moving an entry aside because a
probe was killed, would take a sound toolchain from running jobs each time a
host ran short of memory.

The same rule holds at the other two places a tree is verified. A fresh install
that could not be verified is not published (exit 3), and one that is damaged
is not published either (exit 1). The entry a job has just published is
verified once more before use: if that could not be done the job fails with
exit 3 and the entry stays; if it is damaged the job fails with exit 1 and the
next job moves it aside.

A job that ends with exit 3 is re-run. If every job on a host ends that way,
the host is short of memory or processes, or the entry's binaries crash or
cannot be invoked there; see "Repairing by hand".

### The evidence line

Every call prints exactly one line, and the same line once more as an
annotation:

```
toolchain-store: key=… entry=… role=… lock_wait_ms=… verified_files=… rustc=… cargo=… runner=…
::notice title=toolchain-store::toolchain-store: key=… …
```

Read the annotation, not the log, when checking a run from outside: the line
prints early, and a log tail of a long job does not reach it. A second line,
`toolchain-store-timing:`, carries the instants that are also outputs.

## The four points: why two jobs at once cannot corrupt each other's toolchain

1. Every rustup write runs with `RUSTUP_HOME` and `CARGO_HOME` inside a staging
   directory that was created under the key's exclusive lock. The lock is held
   by the installing step's own shell and inherited by its children, so it is
   free only when every writer has exited. No detached holder exists.
2. A directory named `entries/<key>` comes into existence only by the rename of
   a staging directory that already passed verification and was already sealed.
   No code path writes under it afterwards.
3. A job reads a toolchain only from `entries/<key>`, after verifying it.
4. An entry leaves `entries/<key>` only under its exclusive lock, and in two
   cases only. It is **deleted** when unused for 30 days, which exceeds the
   longest a job may run (see "Eviction"). It is **renamed aside** when a job
   finds it damaged (see "Damaged, or not verified"), and that can happen while
   other jobs are still building from it: the lock is held for the install,
   not for the build. Those jobs lose the path until the replacement is
   published. That is the cost of repairing without a person, and it is paid
   only on evidence that the entry is damaged: a probe that was stopped at
   its bound, died of a signal, could not be invoked, or that `timeout` said
   it failed to run, never moves an entry.

So two jobs at once either both read an immutable entry, or one installs
privately while the other waits and then reads, or they hold different keys and
touch disjoint paths. The one exception is the rename aside of a damaged entry
in point 4.

## What stays shared, and why it cannot corrupt a toolchain

| Shared state | Who writes it | Why it is safe |
|---|---|---|
| `locks/`, `used/` | every job (a lock, a touch, one line naming the last installer) | They hold no toolchain bytes |
| `entries/<key>` | nobody, after the rename | Read-only. Replaced only by a rename aside and a fresh publish |
| the account's `~/.cargo/bin`: `rustup` and its proxies | nothing in a job that uses this action | It is only executed, and only if something calls a proxy. With the exported variables a proxy resolves into the entry |
| the account's legacy `~/.rustup` | jobs that do not use this action yet | A job that uses it neither reads nor writes it |
| `~/.cargo/registry`, `~/.cargo/git` | every cargo process, under cargo's own package-cache lock | Sources and indexes, not a toolchain |
| the permission bits | the same account could change them back | No step of the helper does. The bits turn an accidental write, such as a stray `rustup component add`, into a loud failure. They are not a security boundary |

The guarantee covers jobs that use the action. A job that still runs `rustup`
against the account's home keeps its exposure.

## The request

| Input | Meaning |
|---|---|
| `toolchain-file` | The `rust-toolchain.toml` to read. Default `rust-toolchain.toml` |
| `channel` | A pinned channel. **When given, the toolchain file is not read at all** |
| `components` | Comma-separated components, on one line |
| `targets` | Comma-separated targets, on one line |
| `profile` | `minimal`, `default` or `complete`. Default: the file's, else `minimal` |
| `store-root` | The store's directory. Default as under "Layout" |
| `lock-wait` | Seconds to wait for another job's install. Default 900 |

Without `channel`, the file supplies the request and a non-empty `components`,
`targets` or `profile` input replaces that one field. With `channel`, the
request is the inputs alone. That is the form for a gate whose compiler must not
come from a file a pull request can edit.

A `components` or `targets` value that holds a line break is refused, in the
input and in `--components` and `--targets` alike. Only its first line would be
read, which would resolve to a narrower toolchain under a different key. Write
the list on one line (`components: clippy, rustfmt`), not as a YAML block.

The toolchain file is read by a strict grammar that refuses what it does not
parse: comments, the `[toolchain]` header, and one `key = value` per line where
the value is a double-quoted string (`channel`, `profile`) or a single-line
array of double-quoted strings (`components`, `targets`). A multi-line array, an
unknown key, a second table and a key before the header are each refused with
the file and line.

A moving channel is refused: `stable`, `beta`, `nightly` and a two-part `1.95`
all move, and a moving name cannot identify an immutable entry. Accepted:
`1.95.0`, `1.96.0-beta.2`, `nightly-2026-12-01`, `beta-2026-12-01`.

## Outputs

`entry`, `toolchain-bin`, `role` (`installed` or `reused`), `key`,
`lock-wait-ms`; and for a reader that needs the sequence of events,
`toolchain`, `verified-files`, `lock-requested-ms`, `lock-acquired-ms`,
`install-started-ms`, `install-ended-ms` and `staging`. The four instants are
epoch milliseconds on the host's clock. The two install instants and `staging`
are empty when the role is `reused`. `lock-acquired-ms` is the acquisition of
the lock under which the role was decided, so a job that waited for another's
install reports an instant after that install ended.

## What a job gets, and what it does not

**Real binaries come first on PATH.** The three `$GITHUB_PATH` lines are, in
the order written: the job's own cargo `bin` (`${CARGO_HOME:-$HOME/.cargo}/bin`),
the entry's `cargo/bin` (its own `rustup` and proxies), and the entry's toolchain
`bin`. `$GITHUB_PATH` prepends, so the last line written comes first: `cargo`,
`rustc`, `cargo-fmt` and `cargo-clippy` are the entry's real binaries, and any
proxy something still calls, the entry's or the account's, resolves into the
same entry through the two exported variables.

Two consequences:

- **`cargo +<toolchain>` is not available.** `+<toolchain>` is a proxy feature;
  the real `cargo` answers ``no such command: `+1.95.0` ``. No line of a job
  that uses this action may carry `cargo +…`. Name the channel as the action's
  input instead.
- **`rust-toolchain.toml` does not choose the compiler on the hot path.**
  Nothing a gate step runs resolves a toolchain file, so a file a pull request
  can edit cannot swap the compiler under it. A job that needs two channels
  calls the action twice.

**The job's `CARGO_HOME` is left alone.** Its registry, its build caches and the
tools it installs stay where they are. The action does not set `CARGO_HOME`,
`CARGO_INCREMENTAL` or `CARGO_TERM_COLOR`; a job that relied on
`dtolnay/rust-toolchain` exporting the last two states them itself.

**The entry path and `RUSTUP_TOOLCHAIN` are cache-key inputs** for a consumer
that hashes its environment. `Swatinem/rust-cache` builds its key from every
environment variable whose name starts with a set of prefixes that includes
`CARGO` and `RUST`, so `RUSTUP_HOME` and `RUSTUP_TOOLCHAIN` enter its key. A job
that adopts this action in place of `dtolnay/rust-toolchain` therefore rebuilds
its cache cold once. After that the key is stable: the entry path depends only
on the account home and the key. `rust-cache` also runs
`rustup toolchain list --quiet` and `rustup run <toolchain> rustc -vV` to build
its key; both answer against a sealed entry.

**A sealed entry refuses writes.** `rustup component add`, `rustup toolchain
install` and `rustup default` against the entry all fail and change nothing. To
get another component or target, ask for it in the request: that is another
key and another entry.

## Eviction

On every call, after its own entry is settled, the helper takes each other
key's lock without waiting and deletes entries whose `used/<key>` marker is
older than 30 days, and broken and staging directories whose name carries an
epoch older than 30 days. A key whose lock is held is skipped. Lock files are
never removed. A directory under `entries/` whose name the store did not write
is never touched.

The age is derived from the longest a job may run. A job does not hold the lock
while it builds; what protects the entry it verified is that its marker is
fresh. GitHub ends a self-hosted job at **5 days** of execution time
("Job execution time", self-hosted, in
<https://docs.github.com/en/actions/reference/limits>, read 2026-12-13; the
hosted limit is 6 hours). An entry in use therefore has a marker at most 5 days
old, and 30 days is six times that. If GitHub raises the limit, raise
`EVICT_AGE_DAYS` in `store.sh` to stay well above it, and change the eviction
test's 29 and 31 with it.

The store costs one entry (about 630 MiB for 1.95.0 with clippy and rustfmt) per
distinct request per account per host.

## Bumping the `rustup-init` pin

The installer's version and its sha256 for each architecture are literals at the
top of `store.sh`. The digest is never fetched from the host that serves the
binary at run time.

1. Read the current version: <https://static.rust-lang.org/rustup/release-stable.toml>.
2. Take a version that has been public for more than 14 days (the fleet's
   cooldown for pinned binaries). The `Last-Modified` header of
   `https://static.rust-lang.org/rustup/archive/<version>/<triple>/rustup-init`
   is its publication time.
3. Read both digests from
   `https://static.rust-lang.org/rustup/archive/<version>/x86_64-unknown-linux-gnu/rustup-init.sha256`
   and the `aarch64-unknown-linux-gnu` one.
4. Change `RUSTUP_INIT_VERSION`, both `RUSTUP_INIT_SHA256_*` literals and the
   comment above them, and the digest literal in `store-test.sh`'s digest case.
5. Run the real installer once in a scratch directory, never in an account's
   real `~/.rustup`: `bash store.sh ensure --channel <a pinned channel>
   --store-root <a fresh directory on a local disk>`, then build a small crate
   with the printed PATH. A new `rustup-init` may change its flags or the shape
   of the records verification reads.

The pin is not part of the key, so a bump does not invalidate published
entries. They keep the toolchain they were verified with.

Current pin: `rustup-init` 1.29.3, published 2026-11-03.

## Running it by hand, and the tests

`store.sh` runs outside Actions. With no `$GITHUB_ENV`, `$GITHUB_PATH` or
`$GITHUB_OUTPUT` it prints what it would have exported:

```sh
bash .github/actions/rust-toolchain-store/store.sh ensure     # install or reuse, from rust-toolchain.toml
bash .github/actions/rust-toolchain-store/store.sh resolve    # print the request and its key; touches nothing
bash .github/actions/rust-toolchain-store/store.sh verify --rustup-home <dir> --channel 1.95.0
bash .github/actions/rust-toolchain-store/store.sh fetch-init --dest <dir>/rustup-init
```

`fetch-init` downloads the pinned `rustup-init`, checks it against the literal
and makes it executable; a file that differs is removed and never run. The
destination must be named `rustup-init`, because the binary picks its role from
its own name. The proof's control legs take the installer this way, so the pin
is written in one place.

`store-test.sh` is hermetic: no network, no rustup, no cargo. It runs in the
required `rust-ci` job, prints `<n> cases, 0 failed`, and fails when the number
of cases that ran differs from the number it defines. The proof's two tests,
`proof-verdict-test.py` and `proof-leg-test.sh`, run beside it under the same
rule (see "The proof").

```sh
bash .github/actions/rust-toolchain-store/store-test.sh
python3 -I -B .github/actions/rust-toolchain-store/proof-verdict-test.py
bash .github/actions/rust-toolchain-store/proof-leg-test.sh
```

The helper has four **test seams**, environment variables that only
`store-test.sh` sets: `RUST_TOOLCHAIN_STORE_TEST_INSTALLER` (a stand-in for the
download and `rustup-init`), `RUST_TOOLCHAIN_STORE_TEST_INIT_FILE` (a local file
in place of the download; the digest check still applies),
`RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE` and `RUST_TOOLCHAIN_STORE_TEST_FSTYPE`.
`action.yml` unsets all four before it calls the helper, and the helper refuses
to start when one is set while `GITHUB_ACTIONS=true`. A workflow never sets
them.

## The proof

The four points above are an argument. `.github/workflows/rust-toolchain-store-proof.yml`
(`Rust toolchain store proof`) makes the thing happen on real runners and
refuses any run in which it did not.

### What a run shows

Two jobs, `leg-a` and `leg-b`, run at once on two runners of one host, as that
host's one Unix account. That is the condition of the 2026-12-12 incident. Each
leg runs `proof-leg.sh`:

1. **Meets the other leg.** It writes an arrival file under
   `<account home>/.cache/qontinui-toolchain-proof/<run id>-<attempt>/legs/` and
   waits up to 10 minutes for the other's. Both then sleep to one start
   instant: the later arrival plus 20 seconds, which each computes from the
   same two files. No peer in time fails the leg. It is never a pass.
2. **Races the install.** Both call this action at that instant with
   `store-root` set to `<run directory>/store`. The key is absent there, so
   one leg installs a real toolchain with the real `rustup-init` and the other
   waits on the key's lock and then reuses the entry.
3. **Uses the entry at the same time.** The legs meet again and, at a second
   common instant, each runs `cargo build`, `cargo test`, `cargo fmt --check`
   and `cargo clippy -- -D warnings` on a copy of `proof-fixture/` (a crate
   with a build script and no dependency): once by PATH, where `cargo` is the
   entry's real binary, and once through the entry's own proxy with the real
   binaries taken off PATH. Each pass has a target directory of its own under
   the job's temp directory.
4. **Tries a write.** `rustup component add rust-src` against the entry must
   exit non-zero.
5. **Emits evidence** as a job output, one JSON document: runner name,
   hostname and boot id, account and its home, the entry path and its inode,
   role, the instants of lock request, lock acquisition, install start and end
   and use start and end, the entry's file digest before and after its use,
   where `cargo` and `rustc` resolved, each cargo command's exit code, and the
   write attempt's exit code and first error line.

The file digest is one sha256 over every directory, file and symlink in the
entry: type, mode and modification time of each, the size and content sha256 of
every regular file, and every link target. All content is hashed, about 630 MiB
twice per leg.

### What the verdict requires

`verdict` runs `proof-verdict.py` on the two documents. It prints one row per
check, `PASS` or `FAIL` with both legs' values, and exits 0 only when every row
passes:

| Row | Requires |
|---|---|
| both legs reported | each leg's evidence is present, JSON, and that leg's |
| both leg jobs succeeded | each leg job's own result is `success` |
| the evidence is from this run | both documents name this run id and attempt |
| two different runner names | the legs did not share a runner |
| one host | one hostname and one kernel boot id |
| one account | one account name and one home |
| exactly one leg installed | roles are one `installed` and one `reused` |
| the waiter asked for the lock before the install ended | it was a race, not a late arrival |
| the waiter got the lock only after the install ended | the lock excluded it for the whole install |
| the use windows overlap | the later start is before the earlier end |
| one entry | one path and one inode |
| the entry is inside the scratch store | under `<run directory>/store/entries/`, by path component |
| RUSTUP_HOME is the entry | what the action exported is what was used |
| cargo resolved inside the entry | under the entry's `toolchains/`: the real binary, not a proxy |
| rustc resolved inside the entry | the same |
| the entry digest is equal across legs | both legs read the same bytes |
| the entry digest is unchanged by use | before equals after, in each leg |
| the write attempt failed in both legs | non-zero, and not stopped, killed or not started (exit 124, 125, 126, 127, or 128 and above) |
| every cargo command succeeded in both legs | all eight ran and exited the integer 0 |

Evidence that is missing or of the wrong type fails the row that needs it. A
leg that failed, was skipped or was cancelled leaves no evidence, so the run is
refused. A refused run is red and says so: it means the run did not demonstrate
the property, which is not evidence that the store is unsafe.

### Reading a run

The `verdict` job's log holds the table. Its check run carries one annotation:

```
::notice title=proof-verdict::conclusion=proved run=<id>-<attempt> runners=<a>,<b> host=<h> roles=<a>,<b> use_windows=<start>-<end>,<start>-<end> checks=19/19 first_failed=none
```

`conclusion` is `proved` or `refused`; `first_failed` names the first row that
failed. Each leg's check run also carries the action's own `toolchain-store`
annotation, with its role and its lock wait.

### Running it

It runs on a pull request that touches this directory or the workflow, and by
dispatch:

```sh
gh workflow run "Rust toolchain store proof" --repo qontinui/qontinui-schemas --ref main
gh workflow run "Rust toolchain store proof" --repo qontinui/qontinui-schemas --ref main -f host-label=<a label that names one host>
gh workflow run "Rust toolchain store proof" --repo qontinui/qontinui-schemas --ref main -f control=true
```

`host-label` defaults to `qontinui-host-nilan`. The legs need two idle runners
that carry `self-hosted`, `Linux`, `X64`, that label and `ram-2g`, and the
first install needs `static.rust-lang.org`. A `control=true` dispatch needs
**four** idle matching runners on the host: the two control legs carry the
same labels and queue at the same moment, so with fewer a control leg can take
the runner a leg's peer needs, that leg finds no peer in time, and the run is
refused. It has no push trigger and no
schedule, and it is not a required check. To repeat a run, re-run **all** jobs:
a re-run of the failed jobs alone gives one leg a new attempt with no peer.

### The control

With `control=true` two more legs, `control-a` and `control-b`, run the recipe
the incident's jobs ran (`rustup default <channel>`, then `rustup component
add` once per component) at one instant against **one** scratch rustup home,
`<run directory>/control/rustup`, never the account's. Each reports a
`proof-control` annotation: whether a command errored and its first error line,
whether `bin/cargo` exists afterwards, and what this action's own integrity
check says of the home (`verified`, `refused`, or `unknown` when the check
could not judge it, which is not counted as the fault). A command that has not returned after three minutes is
stopped and reported as an error. `fault_reproduced=yes` is written only for
the incident's own signature. That is rustup's `could not rename` error in a
command's output; or a home that claims the toolchain (its
`lib/rustlib/components` lists a `cargo-` component) while `bin/cargo` is
absent or the integrity check refuses the home. A home that never got the
toolchain also has no `bin/cargo` and is also refused, and that is not counted.
A command that errored with no part of the signature (no network, stopped at
its bound) reads `errored=yes fault_reproduced=no`. When nothing went wrong the annotation reads
`fault_reproduced=not reproduced in this attempt`. One clean attempt shows
nothing about that recipe. The control legs carry `continue-on-error`, and
`verdict` does not read them, so they never change the run's conclusion.

### State neutrality

A run writes outside its jobs' temp directories in one place only, its own run
directory. `cleanup` runs last, whatever the other jobs did, removes exactly
that directory and prints the parent's listing. A cleanup that fails is red.
The parent, `<account home>/.cache/qontinui-toolchain-proof/`, stays, empty.
Each leg first removes run directories older than two days, so a run whose
cleanup never ran leaves nothing for long. The account's real store, its
`~/.rustup` and its `~/.cargo` are never read or written: the legs move `HOME`,
`TMPDIR` and `CARGO_HOME` under the job's temp directory, and a leg refuses an
entry that is not under its run's scratch store.

### Its tests

`proof-verdict-test.py` feeds the checker literal evidence: a good pair, which
must be accepted, and every shape it must refuse, each of which must fail at
the row that names it. `proof-leg-test.sh` covers the sweep's filter, the
cleanup's path guard, the digest, the start instant and the no-peer failure,
then runs two whole legs at once against a stand-in toolchain and hands their
evidence to the checker, and runs the two control legs against a stand-in
`rustup`: a clean attempt, one that removes `bin/cargo`, one whose home the
store's check could not judge, rustup errors with none of the incident's
signature (in a home with a toolchain and in one without), and a rustup
installer that fails. Both are hermetic and run in the required `rust-ci`
job. `proof-leg.sh` has three test seams (`PROOF_LEG_TEST_ACCOUNT_HOME`,
`PROOF_LEG_TEST_OFFSET_S`, `PROOF_LEG_TEST_WAIT_S`) and refuses to start when
one is set while `GITHUB_ACTIONS=true`.

## Repairing by hand

An entry the checks find **damaged** needs no repair by hand: the next job
detects it, moves it aside to `entries/.broken-…` and replaces it. That covers
a name that is not a directory, a missing record or listed file, a `rustc` or
`cargo` with no execute bit, one that was started and exits with a status of
its own (1 to 123, or 127), and one that prints no version line or reports
another version.

An entry that jobs **could not verify** is not replaced by them (see "Damaged,
or not verified"), and three cases of it do not heal without a person:

- a `rustc` or `cargo` that dies of a signal on every run (exit status 128 or
  above, for example 139 for a segmentation fault);
- one that cannot be invoked (exit 126), or that `timeout` reports it failed
  to run (exit 127 with `timeout: failed to run command`, or uutils'
  `timeout: failed to execute process`), on every run;
- one that reaches the 60-second bound on every run (exit 124).

All three look the same from a job: every job on the key ends with exit status 3 and
the message `could not verify the entry; it was left in place`, followed by
the reason. First look at the host: free memory, the account's process count,
and whether `entries/<key>/toolchains/<toolchain>/bin/rustc -vV` answers from
a shell. If the host is sound and the binary still does not answer, the entry
is the problem: rename `entries/<key>` aside while no job is using it, and the
next job installs a fresh one.

To force a fresh install for any other reason, do the same. Never edit an entry
in place, and never remove a lock file.
