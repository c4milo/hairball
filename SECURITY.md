# Security policy

## How to report a vulnerability

Use GitHub's private vulnerability reporting: open the [Security tab](https://github.com/c4milo/hairball/security) of the repository and click "Report a vulnerability". The report stays private, and an advisory comes out of the same thread if one is needed.

If you cannot use GitHub, email camilo.aguilar@gmail.com with the same details.

Do not open a public issue for a vulnerability.

A good report has the smallest file that shows the problem, the command, and what `hairball --version` prints. Send only code that you may share.

## What to expect

One maintainer runs this project. You get an acknowledgment within 7 days, and an assessment within 30: confirmed, not a vulnerability, or more information needed. The fix date comes out of the assessment.

## Scope

hairball trusts the person who runs it and the options they give. It does not trust the files that it reads. A CI job may run it on a pull request from a stranger.

In scope:

- **A source file or a baseline file** that makes hairball crash, trip an assertion, read or write outside a buffer, or run without end. This holds for the C code that hairball links too: tree-sitter and the SystemVerilog grammar.
- **A file that makes hairball touch something else.** hairball reads the files and folders that it was given and the file of `--baseline`. It writes its report and the file of `--write-baseline`. In a folder, it does not follow symbolic links. It opens no network connection and starts no other program.
- **A file that changes how the output looks**: a name, a path, a comment or a line of a baseline that reaches a terminal or a log as a control character, or that adds a line to the report.
- **The release archives**, the workflow that builds them, and the job of [Run it in CI](README.md#run-it-in-ci).

Out of scope, so triage stays fast:

- A wrong score, or a file that does not parse. Those are bugs, and an [issue](https://github.com/c4milo/hairball/issues/new/choose) is the place for them.
- A pull request that gets past the limit with a waiver, a new line in the baseline or a change to the CI job. All three are in the diff, and a reviewer decides on them.
- A file over a stated limit. hairball does not score a source file over 64 MiB or one whose syntax tree is deeper than 8,192 levels, and it does not read a baseline over 16 MiB. It names the file and exits with status 2.
- `tools/`, `docs/demo/` and `examples/`. No release archive holds them.

## Supported versions

The latest release only. One maintainer does not promise fixes for older ones.
