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
Linux only (x86_64 and aarch64, glibc). The host needs `flock` (util-linux),
`curl`, `sha256sum`, `getent` and GNU `stat`.

## Why it exists

On 2026-12-12 five jobs on one host started within a second of each other. All
five ran as one Unix account, and each ran `rustup default` and
`rustup component add` against that account's one rustup home. Four rolled back
while the fifth was still installing into the same directory. The home was left
listing `cargo` as an installed component with `bin/cargo` gone, `rustup`
answered "up to date" from then on, and every Rust job on those runners failed
for 3 hours 37 minutes, until someone with a shell on the host repaired it.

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
4. **A failing entry is renamed aside** to `.broken-…`. It is never edited in
   place.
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
4. An entry is removed only under its exclusive lock and only when unused for
   30 days, which exceeds the longest a job may run (see "Eviction").

So two jobs at once either both read an immutable entry, or one installs
privately while the other waits and then reads, or they hold different keys and
touch disjoint paths.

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
| `components` | Comma-separated components |
| `targets` | Comma-separated targets |
| `profile` | `minimal`, `default` or `complete`. Default: the file's, else `minimal` |
| `store-root` | The store's directory. Default as under "Layout" |
| `lock-wait` | Seconds to wait for another job's install. Default 900 |

Without `channel`, the file supplies the request and a non-empty `components`,
`targets` or `profile` input replaces that one field. With `channel`, the
request is the inputs alone. That is the form for a gate whose compiler must not
come from a file a pull request can edit.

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
```

`store-test.sh` is hermetic: no network, no rustup, no cargo. It runs in the
required `rust-ci` job, prints `<n> cases, 0 failed`, and fails when the number
of cases that ran differs from the number it defines.

```sh
bash .github/actions/rust-toolchain-store/store-test.sh
```

The helper has four **test seams**, environment variables that only
`store-test.sh` sets: `RUST_TOOLCHAIN_STORE_TEST_INSTALLER` (a stand-in for the
download and `rustup-init`), `RUST_TOOLCHAIN_STORE_TEST_INIT_FILE` (a local file
in place of the download; the digest check still applies),
`RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE` and `RUST_TOOLCHAIN_STORE_TEST_FSTYPE`.
`action.yml` unsets all four before it calls the helper, and the helper refuses
to start when one is set while `GITHUB_ACTIONS=true`. A workflow never sets
them.

## Repairing by hand

Nothing needs to be. A damaged entry is detected by the next job, moved aside to
`entries/.broken-…` and replaced by that job. To force a fresh install, rename
`entries/<key>` aside while no job holds `locks/<key>.lock`; never edit an entry
in place, and never remove a lock file.
