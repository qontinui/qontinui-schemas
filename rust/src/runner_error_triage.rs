//! What a runner, coord and an investigating session say to each other about
//! an error that the runner logged.
//!
//! - [`Report`]: a runner says that an error needs work. A coord finding with
//!   topic [`REPORT_TOPIC`]; its typed part is `artifact_refs.runner_error`.
//! - [`Outcome`]: a session says what came of it. A coord finding with topic
//!   [`OUTCOME_TOPIC`]; its typed part is `artifact_refs.runner_error_outcome`.
//! - [`Status`]: coord says which errors are open and who works on them. The
//!   answer of `GET /coord/agent-runner-error-triage`.
//!
//! [`check`] is the one validator of the two findings. coord runs it before it
//! stores one, and refuses with the sentence it returns: an answer stored with
//! a typing error would answer nothing, and nobody would hear of it.
//!
//! **A report never holds the text of the error**, because that text can hold
//! anything a server or a program printed. Every field is a number, a date, an
//! id, a name from a closed list, or a place in the runner's public source; a
//! field that is not declared here is refused, and so is anything beside the
//! typed part. The check sees shapes, not meanings: that a report's title, body
//! and module name hold no such text is its writer's duty.
//!
//! coord's copy of this file is usually older than the runner's, so in a report a
//! listed word may be one coord does not know: it only has to look like one
//! ([`is_listed_word`]). Such words are therefore lower-case letters and `_`, at
//! most [`WORD_MAX`] long, for ever. An outcome is written by a session that can
//! correct it, and gets no such leeway.
//!
//! Plain serde types: nothing here is exported to TypeScript or Python. Plan
//! `2026-12-30-runner-errors-start-their-own-investigation`.

use std::collections::BTreeSet;

use chrono::{DateTime, Utc};
use serde::de::DeserializeOwned;
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;
use uuid::Uuid;

/// Topic of a report, a finding of kind [`REPORT_KIND`].
pub const REPORT_TOPIC: &str = "runner-error";
/// Topic of an outcome, a finding of kind [`OUTCOME_KIND`].
pub const OUTCOME_TOPIC: &str = "runner-error:outcome";
pub const REPORT_KIND: &str = "status";
pub const OUTCOME_KIND: &str = "investigation";
/// Where a report stands in the finding's `artifact_refs`.
pub const REPORT_FIELD: &str = "runner_error";
/// Where an outcome stands in the finding's `artifact_refs`.
pub const OUTCOME_FIELD: &str = "runner_error_outcome";

/// Most entries of [`Report::same_minute`] and of [`Report::maybe_same`].
pub const RELATED_MAX: usize = 5;
/// Most entries of [`Report::frames`].
pub const FRAMES_MAX: usize = 10;
/// Most entries of [`Facts::failures`].
pub const FAILURES_MAX: usize = 5;
/// Longest word of a closed list that a report can hold.
pub const WORD_MAX: usize = 24;
/// The repository whose fixes carry a [`mark`].
pub const RUNNER_REPO: &str = "qontinui/qontinui-runner";
/// Longest [`Outcome::cause`] and [`Outcome::reason`], in characters.
pub const SENTENCE_MAX: usize = 1_000;

/// The built-in exceptions of Python 3.13 and of JavaScript. A class of
/// anybody's own is not a fact: its name could say anything.
pub const EXCEPTIONS: &[&str] = &[
    "ArithmeticError",
    "AssertionError",
    "AttributeError",
    "BaseException",
    "BaseExceptionGroup",
    "BlockingIOError",
    "BrokenPipeError",
    "BufferError",
    "ChildProcessError",
    "ConnectionAbortedError",
    "ConnectionError",
    "ConnectionRefusedError",
    "ConnectionResetError",
    "EOFError",
    "EnvironmentError",
    "Exception",
    "ExceptionGroup",
    "FileExistsError",
    "FileNotFoundError",
    "FloatingPointError",
    "GeneratorExit",
    "IOError",
    "ImportError",
    "IndentationError",
    "IndexError",
    "InterruptedError",
    "IsADirectoryError",
    "KeyError",
    "KeyboardInterrupt",
    "LookupError",
    "MemoryError",
    "ModuleNotFoundError",
    "NameError",
    "NotADirectoryError",
    "NotImplementedError",
    "OSError",
    "OverflowError",
    "PermissionError",
    "ProcessLookupError",
    "PythonFinalizationError",
    "RecursionError",
    "ReferenceError",
    "RuntimeError",
    "StopAsyncIteration",
    "StopIteration",
    "SyntaxError",
    "SystemError",
    "SystemExit",
    "TabError",
    "TimeoutError",
    "TypeError",
    "UnboundLocalError",
    "UnicodeDecodeError",
    "UnicodeEncodeError",
    "UnicodeError",
    "UnicodeTranslateError",
    "ValueError",
    "ZeroDivisionError",
    "AggregateError",
    "DOMException",
    "EvalError",
    "InternalError",
    "RangeError",
    "URIError",
];

/// The key both findings carry, by which every session finds them.
pub fn resource_key(sig: &str) -> String {
    format!("runner-error:{sig}")
}

/// The name of the file a fix adds under `src-tauri/runner-error-fixes/`: which
/// error it fixes, and which report it answers.
pub fn mark(sig: &str, report: Uuid) -> String {
    let report = report.simple().to_string();
    format!("{sig}-{}", report.get(..8).unwrap_or_default())
}

/// An error's signature: 16 hex digits.
pub fn is_signature(text: &str) -> bool {
    is_hex(text, 16)
}

/// The name of a mark file, see [`mark`].
pub fn is_mark(name: &str) -> bool {
    name.split_once('-')
        .is_some_and(|(sig, report)| is_signature(sig) && is_hex(report, 8))
}

// ---------------------------------------------------------------- the report

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ReportSchema {
    #[serde(rename = "runner-error-report/v1")]
    V1,
}

/// How the runner met the error.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Source {
    /// An ERROR line of the runner's log.
    Log,
    /// A panic the process survived.
    Panic,
    /// The crash file of an earlier process.
    Crash,
    /// An error in the runner's window.
    Window,
    /// A word this reader does not know yet.
    #[serde(other)]
    Unknown,
}

/// When an error is reported.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Class {
    /// At once.
    Defect,
    /// The network, a sign-in, a full disk: once it was seen on three days.
    Outside,
    /// The failure of something the runner ran for the user: never.
    Relayed,
    /// A word this reader does not know yet.
    #[serde(other)]
    Unknown,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Os {
    Linux,
    Macos,
    Windows,
    /// A word this reader does not know yet.
    #[serde(other)]
    Unknown,
}

/// The named failures: the same one whatever language the system speaks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Failure {
    AllocationFailed,
    Certificate,
    ChannelClosed,
    ConnectionRefused,
    ConnectionReset,
    MissingField,
    NameNotResolved,
    NoSpaceLeft,
    NoSuchFile,
    PermissionDenied,
    RequestNotSent,
    TimedOut,
    Unreachable,
    /// A word this reader does not know yet.
    #[serde(other)]
    Unknown,
}

/// What is known about an error without its words.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Facts {
    /// The HTTP status a server answered with.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub http: Option<u16>,
    /// An operating-system error number that has no name in [`Failure`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub os_error: Option<i32>,
    /// The database's five-character code.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sqlstate: Option<String>,
    /// The exit status of a process.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exit: Option<i64>,
    /// One of [`EXCEPTIONS`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exception: Option<String>,
    /// The code of the Windows exception that ended a process, `0xc0000005`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exception_code: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub failures: Vec<Failure>,
}

/// The last answer to an error that is reported again.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Previous {
    pub finding_id: Uuid,
    pub at: DateTime<Utc>,
    /// `None`: an outcome this reader does not know.
    #[serde(deserialize_with = "if_known")]
    pub outcome: Option<OutcomeKind>,
}

/// One error of one runner that needs work.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Report {
    pub schema: ReportSchema,
    /// The same for the same error on every computer.
    pub sig: String,
    pub source: Source,
    pub class: Class,
    /// The module that logged it.
    pub target: String,
    /// The source file, from the root of its repository. The error's text is
    /// there, at [`Self::git_sha`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub line: Option<u32>,
    /// For a window error: `file.js:line:column` in the built window.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub frames: Vec<String>,
    #[serde(default)]
    pub facts: Facts,
    /// It stands for all further errors of its file, after the first five of
    /// one call.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub more: bool,
    /// How often it was seen since the last report.
    pub count: u32,
    /// On how many different days.
    pub days: u32,
    pub first_seen: DateTime<Utc>,
    pub last_seen: DateTime<Utc>,
    /// The build that met it last.
    pub git_sha: String,
    pub build_id: String,
    pub os: Os,
    /// Errors first seen in the same minute: usually one cause.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub same_minute: Vec<String>,
    /// Errors this build has a fix for in the same source file: this one may
    /// be such an error in new words.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub maybe_same: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub previous: Option<Previous>,
}

impl Report {
    fn check(&self) -> Result<(), String> {
        signature_fault("sig", &self.sig)?;
        for (name, list) in [
            ("same_minute", &self.same_minute),
            ("maybe_same", &self.maybe_same),
        ] {
            ensure(list.len() <= RELATED_MAX, || {
                format!("`{name}` holds at most {RELATED_MAX} signatures.")
            })?;
            list.iter().try_for_each(|sig| signature_fault(name, sig))?;
        }
        ensure(self.class != Class::Relayed, || {
            "An error of class `relayed` is not reported.".into()
        })?;
        ensure(is_word(&self.target, "_:.-"), || {
            "`target` is the name of a module.".into()
        })?;
        ensure(self.file.as_deref().is_none_or(is_source_path), || {
            "`file` is a path from the root of the repository, not one on a computer.".into()
        })?;
        ensure(self.line.is_none() || self.file.is_some(), || {
            "`line` needs `file`.".into()
        })?;
        ensure(
            self.frames.len() <= FRAMES_MAX && self.frames.iter().all(|f| is_frame(f)),
            || format!("`frames` holds at most {FRAMES_MAX} places like `index.js:10:5`."),
        )?;
        self.facts.check()?;
        ensure(1 <= self.days && self.days <= self.count, || {
            "`days` is at least 1 and at most `count`.".into()
        })?;
        ensure(self.first_seen <= self.last_seen, || {
            "`first_seen` is not later than `last_seen`.".into()
        })?;
        ensure(is_hex(&self.git_sha, 40), || {
            "`git_sha` is a whole commit id of 40 hex digits.".into()
        })?;
        ensure(is_build_id(&self.build_id), || {
            "`build_id` is the id the runner's `/health` names.".into()
        })
    }
}

impl Facts {
    fn check(&self) -> Result<(), String> {
        ensure(self.http.is_none_or(|s| (100..600).contains(&s)), || {
            "`facts.http` is a status between 100 and 599.".into()
        })?;
        ensure(
            self.sqlstate.as_deref().is_none_or(|s| {
                s.len() == 5
                    && s.bytes()
                        .all(|b| b.is_ascii_digit() || b.is_ascii_uppercase())
            }),
            || "`facts.sqlstate` has five characters.".into(),
        )?;
        ensure(
            self.exception
                .as_deref()
                .is_none_or(|name| EXCEPTIONS.contains(&name)),
            || "`facts.exception` is a built-in exception of Python or JavaScript.".into(),
        )?;
        ensure(
            self.exception_code
                .as_deref()
                .is_none_or(|c| c.strip_prefix("0x").is_some_and(|hex| is_hex(hex, 8))),
            || "`facts.exception_code` is `0x` and 8 hex digits.".into(),
        )
    }
}

// ---------------------------------------------------------------- the outcome

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum OutcomeSchema {
    #[serde(rename = "runner-error-outcome/v1")]
    V1,
}

/// How an investigation ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OutcomeKind {
    /// A fix is written, or is on main already.
    FixProposed,
    /// It belongs to a recurring problem that has a dossier.
    Dossier,
    /// Somebody else's plan or pull request already changes this.
    Owned,
    /// Nothing is to change.
    Noted,
    /// Looked at, cause not found.
    Unknown,
}

/// What came of one error. An outcome of kind `dossier` names the dossier in
/// the finding's own `dossier_slug`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Outcome {
    pub schema: OutcomeSchema,
    pub sig: String,
    pub outcome: OutcomeKind,
    /// One plain sentence. Absent when the cause was not found: a guess would
    /// become the title under which people see the error.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cause: Option<String>,
    /// A fix in the runner: the file it adds, see [`mark`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mark: Option<String>,
    /// The fix was on main before anybody looked, in [`Self::commit`].
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub already_landed: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub commit: Option<String>,
    /// `owner/name`, for [`Self::pr`] and for a fix in another repository.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub repo: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pr: Option<u32>,
    /// The plan's name, without a folder and without `.md`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plan: Option<String>,
    /// Why nothing is to change, or what was tried and what would be needed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

impl Outcome {
    fn check(&self, dossier: Option<&str>) -> Result<(), String> {
        signature_fault("sig", &self.sig)?;
        ensure(
            self.cause.is_none() == (self.outcome == OutcomeKind::Unknown),
            || "Every outcome says the `cause`, except `unknown`, which has none.".into(),
        )?;
        ensure(self.cause.as_deref().is_none_or(is_sentence), || {
            format!("`cause` is one plain sentence of at most {SENTENCE_MAX} characters.")
        })?;
        ensure(self.reason.as_deref().is_none_or(is_sentence), || {
            format!("`reason` is one line of at most {SENTENCE_MAX} characters.")
        })?;
        ensure(
            self.mark
                .as_deref()
                .is_none_or(|m| is_mark(m) && m.starts_with(&self.sig)),
            || "`mark` is `<sig>-<first 8 characters of the report's id>`.".into(),
        )?;
        ensure(self.commit.as_deref().is_none_or(|c| is_hex(c, 40)), || {
            "`commit` is a whole commit id of 40 hex digits.".into()
        })?;
        ensure(self.repo.as_deref().is_none_or(is_repo), || {
            "`repo` is `owner/name`.".into()
        })?;
        ensure(
            self.plan
                .as_deref()
                .is_none_or(|p| is_word(p, "_.-") && !p.ends_with(".md")),
            || "`plan` is the plan's name, without a folder and without `.md`.".into(),
        )?;
        ensure(self.pr.is_none() || self.repo.is_some(), || {
            "`pr` needs `repo`.".into()
        })?;
        let on_main = self.already_landed && self.commit.is_some();
        let named = self.plan.is_some() || self.pr.is_some();
        // Without a mark no runner could tell whether its build has the fix.
        let elsewhere = self
            .repo
            .as_deref()
            .is_some_and(|repo| !repo.eq_ignore_ascii_case(RUNNER_REPO));
        match self.outcome {
            OutcomeKind::FixProposed => ensure(
                self.mark.is_some() || on_main || (elsewhere && named),
                || {
                    "`fix_proposed` needs `mark`, or `already_landed: true` with `commit`, or, for \
                     another repository than the runner's, `repo` with `pr` or `plan`."
                        .into()
                },
            ),
            OutcomeKind::Dossier => ensure(dossier.is_some(), || {
                "`dossier` needs the finding's own `dossier_slug`.".into()
            }),
            OutcomeKind::Owned => ensure(named, || {
                "`owned` needs `plan`, or `repo` with `pr`.".into()
            }),
            OutcomeKind::Noted | OutcomeKind::Unknown => ensure(self.reason.is_some(), || {
                "`noted` and `unknown` need `reason`.".into()
            }),
        }
    }
}

// ---------------------------------------------------------------- the check

/// A finding as coord stores it. `artifact_refs` carries the finding's
/// `dossier_slug`, which is where coord keeps it.
#[derive(Debug, Clone, Copy)]
pub struct Posted<'a> {
    pub kind: &'a str,
    pub topic: &'a str,
    pub title: &'a str,
    pub body: &'a str,
    pub resource_keys: &'a [String],
    pub artifact_refs: &'a Value,
    pub supersedes: Option<Uuid>,
}

/// The typed part of a finding that fits.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Checked {
    Report(Box<Report>),
    Outcome(Outcome),
}

/// The typed part of `finding`, or the first thing that is wrong with it, in
/// one sentence its writer can act on. That sentence can quote the finding: it
/// goes back to the writer and into nobody else's log. `Ok(None)`: another
/// topic, not ours.
pub fn check(finding: &Posted) -> Result<Option<Checked>, String> {
    let (kind, checked, sig) = match finding.topic {
        REPORT_TOPIC => {
            let report: Report = typed(finding.artifact_refs, REPORT_FIELD)?;
            report.check()?;
            listed_words(&finding.artifact_refs[REPORT_FIELD])?;
            let parts = finding.artifact_refs.as_object();
            ensure(parts.is_some_and(|parts| parts.len() == 1), || {
                format!("The `artifact_refs` of a report hold `{REPORT_FIELD}` and nothing else.")
            })?;
            ensure(finding.supersedes.is_none(), || {
                "A report supersedes nothing.".into()
            })?;
            let sig = report.sig.clone();
            (REPORT_KIND, Checked::Report(Box::new(report)), sig)
        }
        OUTCOME_TOPIC => {
            let outcome: Outcome = typed(finding.artifact_refs, OUTCOME_FIELD)?;
            let dossier = finding.artifact_refs.get("dossier_slug");
            outcome.check(dossier.and_then(Value::as_str))?;
            ensure(finding.supersedes.is_some(), || {
                "An outcome names the report it answers in `supersedes`.".into()
            })?;
            let sig = outcome.sig.clone();
            (OUTCOME_KIND, Checked::Outcome(outcome), sig)
        }
        _ => return Ok(None),
    };
    ensure(finding.kind == kind, || {
        format!(
            "A finding with topic `{}` has kind `{kind}`.",
            finding.topic
        )
    })?;
    let key = resource_key(&sig);
    ensure(finding.resource_keys.contains(&key), || {
        format!("`resource_keys` holds `{key}`.")
    })?;
    // coord takes two findings with one title and one text for the same, and
    // two errors with one cause would otherwise get the same words.
    ensure(
        finding.title.contains(&sig) || finding.body.contains(&sig),
        || format!("The title or the text names the signature `{sig}`."),
    )?;
    Ok(Some(checked))
}

fn typed<T: DeserializeOwned>(refs: &Value, field: &str) -> Result<T, String> {
    let part = refs
        .get(field)
        .ok_or_else(|| format!("`artifact_refs.{field}` is missing."))?;
    T::deserialize(part).map_err(|e| format!("`artifact_refs.{field}`: {e}."))
}

fn ensure(holds: bool, fault: impl FnOnce() -> String) -> Result<(), String> {
    if holds {
        Ok(())
    } else {
        Err(fault())
    }
}

fn signature_fault(field: &str, sig: &str) -> Result<(), String> {
    ensure(is_signature(sig), || {
        format!("`{field}` is a signature of 16 hex digits.")
    })
}

fn is_hex(text: &str, len: usize) -> bool {
    text.len() == len && text.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// ASCII letters, digits and the characters of `more`: too little for a
/// sentence, a path on a computer or a line break.
fn is_word(text: &str, more: &str) -> bool {
    (1..=200).contains(&text.len())
        && text
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || more.contains(c))
}

/// The shape of a word from one of the closed lists: `snake_case`, and too short
/// for a sentence or a secret.
fn is_listed_word(word: &Value) -> bool {
    word.as_str().is_some_and(|w| {
        (1..=WORD_MAX).contains(&w.len()) && w.bytes().all(|b| b.is_ascii_lowercase() || b == b'_')
    })
}

/// The words of a report that may be newer than this reader.
fn listed_words(report: &Value) -> Result<(), String> {
    let failures = report.pointer("/facts/failures").and_then(Value::as_array);
    let different: BTreeSet<_> = failures.into_iter().flatten().map(Value::as_str).collect();
    let all = failures.map_or(0, Vec::len);
    ensure(all <= FAILURES_MAX && all == different.len(), || {
        format!("`facts.failures` holds at most {FAILURES_MAX} words, each once.")
    })?;
    let words = ["/source", "/class", "/os", "/previous/outcome"]
        .into_iter()
        .filter_map(|at| report.pointer(at))
        // a runner older than coord does not know the last answer's outcome
        .filter(|word| !word.is_null())
        .chain(failures.into_iter().flatten());
    ensure(words.into_iter().all(is_listed_word), || {
        "`source`, `class`, `os`, `facts.failures` and `previous.outcome` hold words like \
         `timed_out`."
            .into()
    })
}

/// `<short commit>-<milliseconds>`, or `unstamped-<short commit>`.
fn is_build_id(id: &str) -> bool {
    let is_commit = |c: &str| (7..=40).contains(&c.len()) && is_hex(c, c.len());
    id.split_once('-').is_some_and(|(first, rest)| {
        (first == "unstamped" && is_commit(rest))
            || (is_commit(first) && rest.len() <= 20 && is_number(rest))
    })
}

fn is_number(text: &str) -> bool {
    !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit())
}

/// A source file, seen from the root of its repository.
fn is_source_path(path: &str) -> bool {
    let is_source = path
        .rsplit_once('.')
        .is_some_and(|(_, end)| ["rs", "js", "mjs", "ts", "tsx", "py"].contains(&end));
    let first = path.split('/').next();
    is_word(path, "_./@+-")
        && is_source
        && !matches!(first, Some("" | "home" | "Users"))
        && !path.split('/').any(|part| part == "..")
}

fn is_frame(frame: &str) -> bool {
    let mut parts = frame.rsplitn(3, ':');
    let mut number = || parts.next().is_some_and(|n| n.len() <= 9 && is_number(n));
    number() && number() && parts.next().is_some_and(is_source_path)
}

fn is_repo(repo: &str) -> bool {
    repo.split_once('/')
        .is_some_and(|(owner, name)| is_word(owner, "_.-") && is_word(name, "_.-"))
}

fn is_sentence(text: &str) -> bool {
    !text.trim().is_empty()
        && text.chars().count() <= SENTENCE_MAX
        && !text.chars().any(char::is_control)
}

// ---------------------------------------------------------------- coord's answer

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum StatusSchema {
    #[serde(rename = "runner-error-triage-status/v1")]
    V1,
}

/// What coord knows about the errors of one repository's runners.
///
/// A reader can be older than coord: a field, a reason or an outcome it does
/// not know does not make the whole answer unreadable. `None` in a list means
/// that coord could not read it, and [`Self::unread`] says why; it never means
/// "nothing there".
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Status {
    pub schema: StatusSchema,
    pub as_of: DateTime<Utc>,
    pub repo: String,
    pub errors: Option<Vec<ErrorState>>,
    /// More errors than one answer holds. The state of one that is missing is
    /// not known; it is never "not open".
    pub truncated: bool,
    /// The names of the files in `runner-error-fixes` on main.
    pub marks_on_main: Option<Vec<String>>,
    pub session: Option<Session>,
    /// Why no session starts now.
    pub not_starting: Option<NotStarting>,
    /// The last start, when a computer took it and could not open it.
    pub failed_start: Option<FailedStart>,
    /// Starts in a row that answered nothing.
    pub ended_without_answer: u32,
    pub unread: Vec<Unread>,
}

/// One error, from the reports and outcomes of the last 60 days.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErrorState {
    pub sig: String,
    /// A report has no later outcome.
    pub open: bool,
    /// When the first unanswered report was posted.
    pub since: Option<DateTime<Utc>>,
    /// The newest report.
    pub report_id: Uuid,
    /// It is on the list of the session that waits or runs now.
    pub on_list: bool,
    /// It was on the list of a session that ended without answering it.
    pub left_over: bool,
    /// The newest outcome, also when a newer report came after it.
    pub answer: Option<Answer>,
}

/// An [`Outcome`] with what became of it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Answer {
    pub finding_id: Uuid,
    pub at: DateTime<Utc>,
    /// `None`: an outcome this reader does not know. The error is answered all
    /// the same, and it is not [`OutcomeKind::Unknown`].
    #[serde(deserialize_with = "if_known")]
    pub outcome: Option<OutcomeKind>,
    pub cause: Option<String>,
    pub mark: Option<String>,
    pub already_landed: bool,
    pub commit: Option<String>,
    pub repo: Option<String>,
    pub pr: Option<u32>,
    pub plan: Option<String>,
    pub reason: Option<String>,
    pub dossier: Option<String>,
    /// Whether the fix is on the main branch of its repository. `None` when
    /// there is none to land or coord could not read it.
    pub landed: Option<bool>,
    pub landed_at: Option<DateTime<Utc>>,
    /// Whether the build named in the request contains [`Self::commit`]. `None`
    /// when there is no commit, no build was named or coord could not tell.
    pub in_build: Option<bool>,
    /// Whether somebody is on the named plan or pull request. `None` when none
    /// is named or coord could not read it.
    pub under_way: Option<bool>,
    /// When the named plan was written.
    pub planned_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Session {
    pub state: SessionState,
    pub since: DateTime<Utc>,
    /// The gate that started it.
    pub gate_id: Uuid,
    /// The name of the computer that took it.
    pub computer: Option<String>,
    pub session_id: Option<Uuid>,
    /// Why no computer has taken it yet. `None`: it is on its way, or taken.
    pub waits_for: Option<WaitsFor>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WaitsFor {
    /// No computer takes agent work now.
    Computer,
    /// Other starts come first.
    Turn,
    /// The fleet works on something else.
    Focus,
    /// The computer it was sent to declined it.
    Refused,
    #[serde(other)]
    Unknown,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FailedStart {
    pub at: DateTime<Utc>,
    pub gate_id: Uuid,
    pub computer: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SessionState {
    /// No computer has taken it yet.
    Waiting,
    Running,
    #[serde(other)]
    Unknown,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct NotStarting {
    pub code: ReasonCode,
    /// When this reason ends by itself.
    pub until: Option<DateTime<Utc>>,
}

/// Why coord starts no session now, in the order it asks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReasonCode {
    OwnerUnknown,
    SwitchedOff,
    SwitchUnreadable,
    PlaybookMissing,
    ReportsUnreadable,
    NothingOpen,
    ReportsStillArriving,
    SessionWaiting,
    SessionRunning,
    /// Five starts in a row came to nothing; the next report or answer ends it.
    GaveUp,
    Pause,
    /// No computer that may take the session is there.
    NoComputer,
    StoreError,
    #[serde(other)]
    Unknown,
}

/// A part of the answer coord could not read.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Unread {
    pub part: String,
    pub reason: String,
}

fn if_known<'de, D: Deserializer<'de>>(word: D) -> Result<Option<OutcomeKind>, D::Error> {
    let word = Value::deserialize(word)?;
    Ok(OutcomeKind::deserialize(word).ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const SIG: &str = "89165ab284ec61ed";
    const REPORT_ID: &str = "2c1f320f-1c85-4923-ac43-344878a77a41";

    fn report() -> Value {
        json!({
            "schema": "runner-error-report/v1",
            "sig": SIG,
            "source": "log",
            "class": "defect",
            "target": "qontinui_runner::mcp::query_tool",
            "file": "src-tauri/src/mcp/query_tool.rs",
            "line": 112,
            "facts": {"sqlstate": "42501", "failures": ["permission_denied"]},
            "count": 3,
            "days": 2,
            "first_seen": "2026-12-26T12:26:53Z",
            "last_seen": "2026-12-27T12:26:53Z",
            "git_sha": "4e1f0f53128472a5c64bf22558399fa4d5c69c07",
            "build_id": "4e1f0f531-1798075267351",
            "os": "linux",
            "same_minute": ["1fee0def51f9a10b"],
        })
    }

    fn outcome() -> Value {
        json!({
            "schema": "runner-error-outcome/v1",
            "sig": SIG,
            "outcome": "fix_proposed",
            "cause": "The tool let a question about a forbidden table reach the database.",
            "mark": "89165ab284ec61ed-2c1f320f",
            "plan": "2026-12-31-example",
        })
    }

    /// The form with some fields changed; `null` takes one away.
    fn with(mut form: Value, changes: Value) -> Value {
        for (field, value) in changes.as_object().unwrap() {
            if value.is_null() {
                form.as_object_mut().unwrap().remove(field);
            } else {
                form[field] = value.clone();
            }
        }
        form
    }

    fn checked(topic: &str, refs: Value) -> Result<Option<Checked>, String> {
        let report = topic == REPORT_TOPIC;
        check(&Posted {
            kind: if report { "status" } else { "investigation" },
            topic,
            title: "mcp::query_tool asked for a forbidden table",
            body: "Runner error 89165ab284ec61ed.",
            resource_keys: &["runner-error:89165ab284ec61ed".into()],
            artifact_refs: &refs,
            supersedes: (!report).then(|| REPORT_ID.parse().unwrap()),
        })
    }

    fn report_fault(changes: Value) -> String {
        checked(
            REPORT_TOPIC,
            json!({"runner_error": with(report(), changes)}),
        )
        .unwrap_err()
    }

    fn outcome_fault(changes: Value) -> String {
        let part = with(outcome(), changes);
        checked(OUTCOME_TOPIC, json!({"runner_error_outcome": part})).unwrap_err()
    }

    #[test]
    fn a_report_that_fits_comes_back_typed() {
        let Ok(Some(Checked::Report(typed))) =
            checked(REPORT_TOPIC, json!({"runner_error": report()}))
        else {
            panic!("the report fits");
        };
        assert_eq!(typed.facts.failures, vec![Failure::PermissionDenied]);
        assert_eq!(typed.previous, None);
        assert_eq!(serde_json::to_value(&typed).unwrap(), report());
    }

    #[test]
    fn a_report_about_the_window_has_frames_instead_of_a_file() {
        let part = with(
            report(),
            json!({
                "source": "window", "target": "window", "file": null, "line": null,
                "facts": {"exception": "TypeError"},
                "frames": ["assets/index-Dk3x_9aZ.js:10:52311"],
                "previous": {
                    "finding_id": REPORT_ID, "at": "2026-12-20T00:00:00Z", "outcome": "noted",
                },
            }),
        );
        assert!(checked(REPORT_TOPIC, json!({"runner_error": part})).is_ok());
    }

    #[test]
    fn a_report_that_does_not_fit_is_refused_with_the_reason() {
        for (changes, fault) in [
            (
                json!({"sig": "89165AB284EC61ED"}),
                "`sig` is a signature of 16 hex digits.",
            ),
            (
                json!({"same_minute": ["x"]}),
                "`same_minute` is a signature of 16 hex digits.",
            ),
            (
                json!({"maybe_same": [SIG, SIG, SIG, SIG, SIG, SIG]}),
                "`maybe_same` holds at most 5 signatures.",
            ),
            (
                json!({"class": "relayed"}),
                "An error of class `relayed` is not reported.",
            ),
            (
                json!({"target": "could not open /home/user/x"}),
                "`target` is the name of a module.",
            ),
            (
                json!({"file": "/home/user/src/x.rs"}),
                "`file` is a path from the root of the repository, not one on a computer.",
            ),
            (
                json!({"file": "C:\\src\\x.rs"}),
                "`file` is a path from the root of the repository, not one on a computer.",
            ),
            (
                json!({"file": "src-tauri/../../x.rs"}),
                "`file` is a path from the root of the repository, not one on a computer.",
            ),
            (
                json!({"file": "Users/jane.doe/app/x.rs"}),
                "`file` is a path from the root of the repository, not one on a computer.",
            ),
            (
                json!({"file": "ghp_abcdefghij"}),
                "`file` is a path from the root of the repository, not one on a computer.",
            ),
            (
                json!({"same_minute": [SIG, SIG, SIG, SIG, SIG, SIG]}),
                "`same_minute` holds at most 5 signatures.",
            ),
            (json!({"file": null}), "`line` needs `file`."),
            (
                json!({"frames": vec!["index.js:10:5"; 11]}),
                "`frames` holds at most 10 places like `index.js:10:5`.",
            ),
            (
                json!({"frames": ["index.js:+10:5"]}),
                "`frames` holds at most 10 places like `index.js:10:5`.",
            ),
            (
                json!({"facts": {"failures": ["the", "password", "of", "the", "admin"]}}),
                "`facts.failures` holds at most 5 words, each once.",
            ),
            (
                json!({"facts": {"failures": ["a", "b", "c", "d", "e", "f"]}}),
                "`facts.failures` holds at most 5 words, each once.",
            ),
            (
                json!({"days": 0}),
                "`days` is at least 1 and at most `count`.",
            ),
            (
                json!({"frames": ["the password is x"]}),
                "`frames` holds at most 10 places like `index.js:10:5`.",
            ),
            (
                json!({"facts": {"http": 42}}),
                "`facts.http` is a status between 100 and 599.",
            ),
            (
                json!({"facts": {"sqlstate": "42p01"}}),
                "`facts.sqlstate` has five characters.",
            ),
            (
                json!({"facts": {"exception": "MyError"}}),
                "`facts.exception` is a built-in exception of Python or JavaScript.",
            ),
            (
                json!({"facts": {"exception_code": "0xC0000005"}}),
                "`facts.exception_code` is `0x` and 8 hex digits.",
            ),
            (
                json!({"days": 4}),
                "`days` is at least 1 and at most `count`.",
            ),
            (
                json!({"first_seen": "2026-12-28T00:00:00Z"}),
                "`first_seen` is not later than `last_seen`.",
            ),
            (
                json!({"git_sha": "4e1f0f531"}),
                "`git_sha` is a whole commit id of 40 hex digits.",
            ),
            (
                json!({"build_id": "a b"}),
                "`build_id` is the id the runner's `/health` names.",
            ),
            (
                json!({"build_id": "ghp-abcdefghij"}),
                "`build_id` is the id the runner's `/health` names.",
            ),
        ] {
            assert_eq!(report_fault(changes), fault);
        }
    }

    /// The text of an error has no way in: not as a field of its own, and not
    /// as a fact.
    #[test]
    fn a_report_has_no_room_for_text() {
        let fault = report_fault(json!({"message": "SECRET"}));
        assert!(
            fault.starts_with(
                "`artifact_refs.runner_error`: unknown field `message`, expected one of"
            ),
            "{fault}"
        );
        let fault = report_fault(json!({"facts": {"message": "SECRET"}}));
        assert!(
            fault.starts_with(
                "`artifact_refs.runner_error`: unknown field `message`, expected one of"
            ),
            "{fault}"
        );
    }

    /// coord's copy is older than the runner's: a new word passes, a text does not.
    #[test]
    fn a_report_may_hold_a_listed_word_this_reader_does_not_know() {
        let previous = |outcome: &str| json!({"finding_id": REPORT_ID, "at": "2026-12-20T00:00:00Z", "outcome": outcome});
        let part = with(
            report(),
            json!({
                "source": "a_new_source", "class": "a_new_class", "os": "a_new_os",
                "facts": {"failures": ["a_new_failure"]}, "previous": previous("a_new_outcome"),
            }),
        );
        let Ok(Some(Checked::Report(typed))) = checked(REPORT_TOPIC, json!({"runner_error": part}))
        else {
            panic!("new words fit");
        };
        assert_eq!(typed.source, Source::Unknown);
        assert_eq!(typed.class, Class::Unknown);
        assert_eq!(typed.os, Os::Unknown);
        assert_eq!(typed.facts.failures, vec![Failure::Unknown]);
        assert_eq!(typed.previous.unwrap().outcome, None);
        for changes in [
            json!({"source": "SECRET"}),
            json!({"class": "the password is x"}),
            json!({"os": "/home/user"}),
            json!({"facts": {"failures": ["timed_out", "abc123"]}}),
            json!({"facts": {"failures": ["a_word_that_is_longer_than_forty_characters"]}}),
            json!({"previous": previous("could not open x")}),
        ] {
            assert_eq!(
                report_fault(changes),
                "`source`, `class`, `os`, `facts.failures` and `previous.outcome` hold words like `timed_out`."
            );
        }
    }

    /// The runner is older than coord: it could not read the outcome of the last
    /// answer, and says so.
    #[test]
    fn an_error_can_be_reported_again_after_an_outcome_its_runner_does_not_know() {
        let mut typed: Report = serde_json::from_value(report()).unwrap();
        typed.previous = Some(Previous {
            finding_id: REPORT_ID.parse().unwrap(),
            at: "2026-12-20T00:00:00Z".parse().unwrap(),
            outcome: None,
        });
        let part = serde_json::to_value(&typed).unwrap();
        assert_eq!(part["previous"]["outcome"], Value::Null);
        let read = checked(REPORT_TOPIC, json!({"runner_error": part}));
        assert_eq!(read, Ok(Some(Checked::Report(Box::new(typed)))));
    }

    #[test]
    fn a_report_stands_alone_and_supersedes_nothing() {
        let refs = json!({"runner_error": report(), "message": "SECRET"});
        assert_eq!(
            checked(REPORT_TOPIC, refs).unwrap_err(),
            "The `artifact_refs` of a report hold `runner_error` and nothing else."
        );
        let refs = json!({"runner_error": report()});
        let finding = Posted {
            kind: "status",
            topic: "runner-error",
            title: "89165ab284ec61ed",
            body: "",
            resource_keys: &["runner-error:89165ab284ec61ed".into()],
            artifact_refs: &refs,
            supersedes: Some(REPORT_ID.parse().unwrap()),
        };
        assert_eq!(check(&finding).unwrap_err(), "A report supersedes nothing.");
        let other_kind = Posted {
            kind: "investigation",
            supersedes: None,
            ..finding
        };
        assert_eq!(
            check(&other_kind).unwrap_err(),
            "A finding with topic `runner-error` has kind `status`."
        );
    }

    #[test]
    fn a_crash_and_the_entry_for_further_errors_have_their_own_form() {
        for changes in [
            json!({
                "source": "crash", "target": "crash", "file": null, "line": null,
                "facts": {"exception_code": "0xc0000005"},
            }),
            json!({
                "source": "crash", "target": "crash", "file": null, "line": null,
                "facts": {"failures": ["allocation_failed"]},
            }),
            json!({"more": true, "line": null, "facts": {}}),
            json!({"build_id": "unstamped-4e1f0f531"}),
        ] {
            let part = with(report(), changes);
            let Ok(Some(Checked::Report(typed))) =
                checked(REPORT_TOPIC, json!({"runner_error": part}))
            else {
                panic!("the report fits: {part}");
            };
            assert_eq!(serde_json::to_value(&typed).unwrap(), part);
        }
    }

    #[test]
    fn an_outcome_that_fits_comes_back_typed() {
        for (changes, dossier) in [
            (json!({}), None),
            (
                json!({"mark": null, "already_landed": true, "commit": "4e1f0f53128472a5c64bf22558399fa4d5c69c07"}),
                None,
            ),
            (
                json!({"mark": null, "plan": null, "repo": "qontinui/qontinui-coord", "pr": 7}),
                None,
            ),
            (
                json!({"mark": null, "repo": "qontinui/qontinui-coord"}),
                None,
            ),
            (
                json!({"outcome": "dossier", "mark": null, "plan": null}),
                Some("a-dossier"),
            ),
            (json!({"outcome": "owned", "mark": null}), None),
            (
                json!({"outcome": "noted", "mark": null, "reason": "It is a warning now."}),
                None,
            ),
            (
                json!({
                    "outcome": "unknown", "cause": null, "mark": null,
                    "reason": "It needs a Windows computer.",
                }),
                None,
            ),
        ] {
            let part = with(outcome(), changes);
            let mut refs = json!({"runner_error_outcome": part});
            if let Some(slug) = dossier {
                refs["dossier_slug"] = slug.into();
            }
            let Ok(Some(Checked::Outcome(typed))) = checked(OUTCOME_TOPIC, refs) else {
                panic!("the outcome fits: {part}");
            };
            assert_eq!(serde_json::to_value(&typed).unwrap(), part);
        }
    }

    #[test]
    fn an_outcome_that_does_not_fit_is_refused_with_the_reason() {
        let where_is_it = "`fix_proposed` needs `mark`, or `already_landed: true` with `commit`, or, for another repository than the runner's, `repo` with `pr` or `plan`.";
        let plan = "`plan` is the plan's name, without a folder and without `.md`.";
        for (changes, fault) in [
            (json!({"sig": ""}), "`sig` is a signature of 16 hex digits."),
            (
                json!({"cause": null}),
                "Every outcome says the `cause`, except `unknown`, which has none.",
            ),
            (
                json!({"outcome": "unknown", "reason": "It may be the disk."}),
                "Every outcome says the `cause`, except `unknown`, which has none.",
            ),
            (
                json!({"cause": " "}),
                "`cause` is one plain sentence of at most 1000 characters.",
            ),
            (
                json!({"cause": "one\ntwo"}),
                "`cause` is one plain sentence of at most 1000 characters.",
            ),
            (
                json!({"reason": ""}),
                "`reason` is one line of at most 1000 characters.",
            ),
            (
                json!({"mark": "89165ab284ec61ed"}),
                "`mark` is `<sig>-<first 8 characters of the report's id>`.",
            ),
            (
                json!({"mark": "1fee0def51f9a10b-2c1f320f"}),
                "`mark` is `<sig>-<first 8 characters of the report's id>`.",
            ),
            (
                json!({"commit": "4e1f0f531"}),
                "`commit` is a whole commit id of 40 hex digits.",
            ),
            (json!({"repo": "qontinui-coord"}), "`repo` is `owner/name`."),
            (
                json!({"cause": "x".repeat(1001)}),
                "`cause` is one plain sentence of at most 1000 characters.",
            ),
            (json!({"plan": "plans/2026-12-31-example"}), plan),
            (json!({"plan": "2026-12-31-example.md"}), plan),
            (
                json!({"mark": null, "repo": "Qontinui/qontinui-runner", "pr": 7}),
                where_is_it,
            ),
            (json!({"pr": 7}), "`pr` needs `repo`."),
            (json!({"mark": null}), where_is_it),
            (json!({"mark": null, "already_landed": true}), where_is_it),
            (
                json!({"mark": null, "plan": null, "repo": "qontinui/qontinui-coord"}),
                where_is_it,
            ),
            (
                json!({"outcome": "dossier"}),
                "`dossier` needs the finding's own `dossier_slug`.",
            ),
            (
                json!({"outcome": "owned", "plan": null}),
                "`owned` needs `plan`, or `repo` with `pr`.",
            ),
            (
                json!({"outcome": "noted"}),
                "`noted` and `unknown` need `reason`.",
            ),
            (
                json!({"outcome": "unknown", "cause": null}),
                "`noted` and `unknown` need `reason`.",
            ),
        ] {
            assert_eq!(outcome_fault(changes), fault);
        }
        let fault = outcome_fault(json!({"outcome": "fixed"}));
        assert!(fault.starts_with("`artifact_refs.runner_error_outcome`: unknown variant `fixed`, expected one of `fix_proposed`"), "{fault}");
    }

    /// The finding around the typed part: where a reader looks for it.
    #[test]
    fn the_finding_itself_has_to_fit_too() {
        let refs = json!({"runner_error": report(), "runner_error_outcome": outcome()});
        let keys = ["runner-error:89165ab284ec61ed".to_string()];
        let fits = Posted {
            kind: "investigation",
            topic: "runner-error:outcome",
            title: "The query tool asked for a forbidden table",
            body: "Runner error 89165ab284ec61ed.",
            resource_keys: &keys,
            artifact_refs: &refs,
            supersedes: Some(REPORT_ID.parse().unwrap()),
        };
        assert!(check(&fits).is_ok());
        let in_the_title = Posted {
            title: "mcp::query_tool (89165ab284ec61ed)",
            body: "",
            ..fits
        };
        assert!(check(&in_the_title).is_ok());
        for (finding, fault) in [
            (
                Posted {
                    kind: "status",
                    ..fits
                },
                "A finding with topic `runner-error:outcome` has kind `investigation`.",
            ),
            (
                Posted {
                    body: "Fixed.",
                    ..fits
                },
                "The title or the text names the signature `89165ab284ec61ed`.",
            ),
            (
                Posted {
                    resource_keys: &[],
                    ..fits
                },
                "`resource_keys` holds `runner-error:89165ab284ec61ed`.",
            ),
            (
                Posted {
                    supersedes: None,
                    ..fits
                },
                "An outcome names the report it answers in `supersedes`.",
            ),
            (
                Posted {
                    artifact_refs: &Value::Null,
                    ..fits
                },
                "`artifact_refs.runner_error_outcome` is missing.",
            ),
        ] {
            assert_eq!(check(&finding).unwrap_err(), fault);
        }
        assert_eq!(
            check(&Posted {
                topic: "merge-engine",
                ..fits
            }),
            Ok(None)
        );
    }

    #[test]
    fn a_mark_names_the_error_and_the_report() {
        let name = mark(SIG, REPORT_ID.parse().unwrap());
        assert_eq!(name, "89165ab284ec61ed-2c1f320f");
        assert!(is_mark(&name));
        for other in ["89165ab284ec61ed", "89165ab284ec61ed-2C1F320F", "README.md"] {
            assert!(!is_mark(other), "{other}");
        }
    }

    /// The form as the plan states it, with one word of each kind that this
    /// reader does not know.
    #[test]
    fn a_reader_older_than_coord_still_reads_the_rest() {
        let answer = json!({
            "schema": "runner-error-triage-status/v1",
            "as_of": "2026-12-30T07:00:00Z",
            "repo": "qontinui/qontinui-runner",
            "errors": [{
                "sig": SIG, "open": false, "since": null, "report_id": REPORT_ID,
                "on_list": false, "left_over": false,
                "answer": {
                    "finding_id": REPORT_ID, "at": "2026-12-30T06:00:00Z",
                    "outcome": "a_new_outcome", "cause": "It was full.", "mark": null,
                    "already_landed": false, "commit": null, "repo": null, "pr": null,
                    "plan": null, "reason": null, "dossier": null, "landed": null,
                    "landed_at": null, "under_way": null, "planned_at": null, "in_build": null,
                    "a_new_field": 1,
                },
            }],
            "truncated": false,
            "marks_on_main": null,
            "session": {
                "state": "a_new_state", "since": "2026-12-30T06:00:00Z", "gate_id": REPORT_ID,
                "computer": null, "session_id": null, "waits_for": "a_new_cause",
            },
            "failed_start": null,
            "not_starting": {"code": "a_new_reason", "until": null},
            "ended_without_answer": 0,
            "unread": [{"part": "marks_on_main", "reason": "no mirror"}],
        });
        let status: Status = serde_json::from_value(answer).unwrap();
        let errors = status.errors.unwrap();
        assert_eq!(errors[0].answer.as_ref().unwrap().outcome, None);
        let session = status.session.unwrap();
        assert_eq!(session.state, SessionState::Unknown);
        assert_eq!(session.waits_for, Some(WaitsFor::Unknown));
        assert_eq!(status.not_starting.unwrap().code, ReasonCode::Unknown);
        assert_eq!(status.marks_on_main, None);
    }

    /// Every field with a value, so that none is lost by a new name.
    #[test]
    fn a_status_has_these_names_on_the_wire() {
        let answer = json!({
            "schema": "runner-error-triage-status/v1",
            "as_of": "2026-12-30T07:00:00Z",
            "repo": "qontinui/qontinui-runner",
            "errors": [{
                "sig": SIG, "open": true, "since": "2026-12-30T05:00:00Z", "report_id": REPORT_ID,
                "on_list": true, "left_over": true,
                "answer": {
                    "finding_id": REPORT_ID, "at": "2026-12-30T06:00:00Z",
                    "outcome": "fix_proposed", "cause": "It was full.",
                    "mark": "89165ab284ec61ed-2c1f320f", "already_landed": true,
                    "commit": "4e1f0f53128472a5c64bf22558399fa4d5c69c07",
                    "repo": "qontinui/qontinui-coord", "pr": 7, "plan": "2026-12-31-example",
                    "reason": "None.", "dossier": "a-dossier", "landed": true,
                    "landed_at": "2026-12-30T06:30:00Z", "in_build": false, "under_way": true,
                    "planned_at": "2026-12-30T06:10:00Z",
                },
            }],
            "truncated": true,
            "marks_on_main": ["89165ab284ec61ed-2c1f320f"],
            "session": {
                "state": "waiting", "since": "2026-12-30T06:00:00Z", "gate_id": REPORT_ID,
                "computer": "one", "session_id": REPORT_ID, "waits_for": "turn",
            },
            "not_starting": {"code": "pause", "until": "2026-12-30T08:00:00Z"},
            "failed_start": {"at": "2026-12-30T04:00:00Z", "gate_id": REPORT_ID, "computer": "two"},
            "ended_without_answer": 2,
            "unread": [{"part": "marks_on_main", "reason": "no mirror"}],
        });
        let status: Status = serde_json::from_value(answer.clone()).unwrap();
        assert_eq!(serde_json::to_value(&status).unwrap(), answer);
    }

    /// A list and its words on the wire. A word renamed on one side would read
    /// as `Unknown` on the other, and nobody would hear of it.
    fn words<T>(expected: &[(T, &str)])
    where
        T: Serialize + DeserializeOwned + PartialEq + std::fmt::Debug,
    {
        for (value, word) in expected {
            let wire = json!(word);
            assert_eq!(serde_json::to_value(value).unwrap(), wire);
            assert_eq!(&serde_json::from_value::<T>(wire.clone()).unwrap(), value);
            // else an older coord would refuse a report that holds it
            assert!(is_listed_word(&wire), "{word}");
        }
    }

    #[test]
    fn every_list_has_its_wire_words() {
        words(&[
            (Source::Log, "log"),
            (Source::Panic, "panic"),
            (Source::Crash, "crash"),
            (Source::Window, "window"),
        ]);
        words(&[
            (Class::Defect, "defect"),
            (Class::Outside, "outside"),
            (Class::Relayed, "relayed"),
        ]);
        words(&[
            (Os::Linux, "linux"),
            (Os::Macos, "macos"),
            (Os::Windows, "windows"),
        ]);
        words(&[
            (Failure::AllocationFailed, "allocation_failed"),
            (Failure::Certificate, "certificate"),
            (Failure::ChannelClosed, "channel_closed"),
            (Failure::ConnectionRefused, "connection_refused"),
            (Failure::ConnectionReset, "connection_reset"),
            (Failure::MissingField, "missing_field"),
            (Failure::NameNotResolved, "name_not_resolved"),
            (Failure::NoSpaceLeft, "no_space_left"),
            (Failure::NoSuchFile, "no_such_file"),
            (Failure::PermissionDenied, "permission_denied"),
            (Failure::RequestNotSent, "request_not_sent"),
            (Failure::TimedOut, "timed_out"),
            (Failure::Unreachable, "unreachable"),
        ]);
        words(&[
            (OutcomeKind::FixProposed, "fix_proposed"),
            (OutcomeKind::Dossier, "dossier"),
            (OutcomeKind::Owned, "owned"),
            (OutcomeKind::Noted, "noted"),
            (OutcomeKind::Unknown, "unknown"),
        ]);
        words(&[
            (SessionState::Waiting, "waiting"),
            (SessionState::Running, "running"),
        ]);
        words(&[
            (WaitsFor::Computer, "computer"),
            (WaitsFor::Turn, "turn"),
            (WaitsFor::Focus, "focus"),
            (WaitsFor::Refused, "refused"),
        ]);
        words(&[
            (ReasonCode::OwnerUnknown, "owner_unknown"),
            (ReasonCode::SwitchedOff, "switched_off"),
            (ReasonCode::SwitchUnreadable, "switch_unreadable"),
            (ReasonCode::PlaybookMissing, "playbook_missing"),
            (ReasonCode::ReportsUnreadable, "reports_unreadable"),
            (ReasonCode::NothingOpen, "nothing_open"),
            (ReasonCode::ReportsStillArriving, "reports_still_arriving"),
            (ReasonCode::SessionWaiting, "session_waiting"),
            (ReasonCode::SessionRunning, "session_running"),
            (ReasonCode::GaveUp, "gave_up"),
            (ReasonCode::Pause, "pause"),
            (ReasonCode::NoComputer, "no_computer"),
            (ReasonCode::StoreError, "store_error"),
        ]);
    }
}
