# Contribute to hairball

Reports and pull requests are welcome. This page says what helps most in a report, and how to build and check a change. The [code of conduct](CODE_OF_CONDUCT.md) holds for issues and pull requests.

## Report a problem

[Open an issue](https://github.com/c4milo/hairball/issues/new/choose). Three kinds help most, and each has a form that asks for what is needed:

- **A score that looks wrong to you.** Paste the block, the score that hairball gives it, and the score you expected. `hairball --explain` shows where each point comes from.
- **A file that did not parse.** `hairball --explain` lists the lines that were not parsed. Paste those lines and a few around them.
- **A wrong report.** Give the command, what it printed, and the output of `hairball --version`.

A file that makes hairball crash can be a vulnerability, so do not open an issue for it. [SECURITY.md](SECURITY.md) says how to report it in private.

Issues are public. Paste only code that you may share. A few lines with other names that show the same problem are enough.

## Build and test

You need [Zig](https://ziglang.org/download/) 0.16. The first build downloads the packages that `build.zig.zon` pins.

```bash
zig build test
```

This runs everything a change has to pass:

- The tests of each module. `zig build test-score` and the like run one module alone.
- A comparison of what the program prints for `testdata/` and `examples/` with the stored expected results in `testdata/expected/`. After a change of behaviour, `zig build test -Dupdate-golden` writes them again, and the stored baseline `testdata/baseline/same.txt` with them. Read the diff before you commit it.
- The lint and the cognitive complexity limit of [pepegrillo](https://github.com/c4milo/pepegrillo) over hairball's own Zig code. A function scores 15 or less, a file holds 500 lines or less, a number over 1 has a name, a module imports another by its name, and a name uses the standard term, such as `idle_timeout_ns` and not `silence_ns`. `tools/lint.zig` holds the rules and their settings.
- The format check, `zig fmt`.

CI runs the same command on Linux (x86-64 and aarch64), for each push to `main` and each pull request, once for the debug build and once with `-Drelease`. CI has no macOS job, because GitHub rarely has a free macOS machine. If your change can behave differently on macOS, run the command on a Mac. `.github/workflows/ci.yml` holds the steps, and `tools/install_zig.sh` installs the pinned Zig release there.

## Change a scoring rule

[docs/metric.md](docs/metric.md) defines the score, and the code follows it. A rule change starts there, with the reason for the rule. Open an issue first, because a new rule changes the scores that people have in their limits and baselines.

Then change the code and the tests with it. Section 7 of that document gives the score of each file in `testdata/snippets/`, and `src/score/score_test.zig` checks those scores. When one changes, change it in both.

Test input is code written for this project, or open-source RTL with its license noted.

## Write the commit message

Commit messages are [Conventional Commits](https://www.conventionalcommits.org): `type(scope): description`, for example `feat(score): count generate loops`. `zig build lint-commits` checks the commits of a branch, and `zig build hooks` installs a pre-push hook that does the same, and then runs the format check and the lint. `tools/commit_lint.zig` lists the scopes, and the trailers that a message may have.

## Find your way in the code

| Path | What is there |
|:---|:---|
| `docs/metric.md` | the rules of the score and the worked examples |
| `docs/demo/` | the video at the top of the README and its source |
| `examples/` | a UART receiver before and after a cleanup, its testbench, and a proof that the two behave the same. Written for this project |
| `src/prefilter/` | blanks the arguments of macro calls before the parser sees the file |
| `src/score/` | the scorer: one walk over the syntax tree of a file |
| `src/baseline/` | the baseline file, and the comparison of its lines with the scores of a run |
| `src/report/` | the table, the `--explain` list, the JSON and the SARIF |
| `src/cli/` | the arguments, the search for files and the exit status |
| `testdata/snippets/` | the 16 examples of `docs/metric.md`, written for this project |
| `testdata/limits/` | a file with one unit at the default limit and one unit over it |
| `testdata/baseline/` | a small design and two baselines for it: one that is up to date and one that is older |
| `testdata/waivers/` | a file with two waivers that hold, and a file with each fault that a waiver can have |
| `testdata/expected/` | the stored expected results |
| `tools/` | hairball's settings for pepegrillo's lint, complexity score and commit linter, and the script that installs Zig in CI |

## Keep the example and the demo in step

Three places show what hairball prints for `examples/`: the README, the video, and the files `testdata/expected/example_*`. `zig build test` checks the last of the three. When it reports a change there, update the samples in the README and the three scenes in `docs/demo/compositions/`. They hold a copy of the code, of the report and of the points that `hairball --explain` lists. The last scene holds the sums of those points.

`docs/demo/` is a [HyperFrames](https://github.com/heygen-com/hyperframes) project: HTML that renders to video. To render the video again you need Node.js 22 or later and FFmpeg:

```bash
npx hyperframes@0.9.52 render docs/demo --format mp4 --fps 30 --quality looks -o docs/demo/hairball.mp4
```

`npx` downloads HyperFrames the first time. The render also needs the network: the page loads the GSAP animation library from the jsDelivr CDN, and HyperFrames fetches the JetBrains Mono font from Google Fonts.

GitHub shows a video player in the README only for a file that was uploaded to GitHub as an attachment. A link to `docs/demo/hairball.mp4` stays a link. After a render, drag the new file into a comment box on github.com, for example in a new issue of this repository. GitHub uploads the file and writes its URL into the box. Put that URL in place of the one at the top of the README, on a line of its own.

## Publish a release

This part is for the maintainer.

`zig build dist` builds the archives of a release in `zig-out/dist`: the program for Linux and macOS, each on x86-64 and aarch64, and `SHA256SUMS`. The Linux programs are static. Each archive also holds the licenses of the code that the program links.

A tag `v<version>` pushed to GitHub runs `.github/workflows/release.yml`, which runs the tests, builds the archives and publishes them as a release. Started by hand on a branch, the workflow does the same and publishes nothing.

After a release, write its version and the SHA-256 of its x86-64 Linux archive into the job of [Run it in CI](README.md#run-it-in-ci) and into `.github/workflows/readme.yml`. That workflow runs the same job on `examples/after` when the README changes, and it fails when the two jobs differ.
