# The macOS runner: what is available, and what the queue is

The build needs a Mac with Xcode 27.2 and the iOS 27.2 SDK. This records what was checked, what was found, and why
the wait is a queue rather than a mistake in the workflow.

## What the host requires

`README.md` of the official app, at `36221093f07f`: *"You need Xcode 27.2. There are no dependencies to fetch."*
Its own CI pins the same toolchain:

```yaml
env:
  DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer
jobs:
  build:
    runs-on: xcode-27
```

And the code needs it: `NowPlayingScreen` and its layouts use `if #available(iOS 27.1, *)` around `ArrangementView`
and `.arrangementViewStyle(.split)`, which do not exist in an iOS 26 SDK. A compiler with the 26 SDK cannot build it,
even with the availability guard, because the symbols themselves are missing.

## The two hosted macOS images, as they are today

From `actions/runner-images`, `images/macos/xcode-27-arm64-Readme.md` and
`images/macos/macos-26-arm64-Readme.md`:

| | `xcode-27` (macOS 27) | `macos-26` / `macos-latest` (macOS 26.7.2) |
|---|---|---|
| Xcode | 27.2, 27.1, 27.0 | 26.6 (default), 26.5, 26.4.1, 26.3, 26.2, 26.1.1, 26.0.1 |
| iOS SDK | iphoneos27.2, 27.1, 27.0 | iphoneos26.5 at most |
| Simulators | iPhone 17, iPhone 18 Pro, iPhone Duo, iPad… | iPhone 16e, iPhone 17, iPad… (iOS 26.x) |

So `macos-latest` is **not** a substitute: it has no iOS 27 SDK, and swapping the label would fail on the host's own
code before it ever reached the design. `xcode-27` is the right and only hosted image, and it is what both workflows
use.

## Why runs waited, and what was done about it

Three different causes, each with its own fix:

1. **A GitHub Actions incident.** On 2026-12-07, 19:29–20:09 UTC, Actions was at `major_outage`, with a note that
   workflow-triggering events from earlier in the incident were not processed and may need a new commit to run
   (`githubstatus.com` incident `53t083fsgv4t`). The first cancellations fall in that window.
2. **Our own concurrency setting.** `concurrency: { group: lily-design-${{ github.ref }}, cancel-in-progress: true }`
   replaced the queued macOS job with a newer one on every push, so the queue was never reached:
   *"Canceling since a higher priority waiting request for lily-design-refs/heads/integration/lilydesign exists"*.
   One group with `cancel-in-progress: false` was not enough either: GitHub holds one *pending* run per group and
   drops an older pending one without a word, so a push still replaced the delivery that was waiting — run 34 was
   dropped that way when run 35 was created. Both workflows are now keyed by the commit
   (`group: lily-design-delivery-${{ inputs.commit || github.sha }}`, `lily-design-kit-${{ github.sha }}`), so no run
   can replace another, and `workflow_dispatch` with its `commit` input repeats a delivery for a commit already
   pushed without touching the branch.
3. **Capacity of the image, which turned out to be a host fault rather than a queue.** `xcode-27` is a smaller pool
   than `ubuntu-latest`, and a job can sit queued for a long time before a runner is free — the first successful
   macOS run took 8 m 26 s of work after a long wait. Since then the macOS arm64 jobs have been cancelled after
   exactly 15 minutes with `The job was not acquired by Runner of type hosted even after multiple attempts`, which
   `actions/runner-images#15291` documents: *"In these jobs a macOS arm64 machine is assigned but never comes online,
   so the job is re-queued and cancelled after 15 minutes. Your `timeout-minutes` doesn't cause this. It's
   intermittent on the hosting side and not caused by the image… Until it's fixed, re-running the cancelled job
   usually gets a working machine."* Other projects in that thread report needing up to seven attempts. Nothing in
   the workflow causes or fixes it; a longer `timeout-minutes` does not help, because no step ever starts.

## What was done about the acquisition failures

Two things, both of them about not spending a machine on the wrong work:

- **A workflow that only makes the IPA.** `lily-ipa-fast.yml` does the nine things a file needs and nothing else —
  extract, adapt, pack, install, verify, compile, package, validate, publish — so a runner that is acquired is
  spent on the file rather than on the kit's tests, the official tests, the lint and the ZIP gate. Those stay in
  `lily-design-delivery.yml`, which is now started by hand, so a push no longer queues two macOS jobs for one
  machine.
- **Re-running, not re-committing.** The documented recovery is to re-run the cancelled job. A new commit would make
  a new run, and a new run does not get a machine any sooner; the commit also stays the same, so a re-run builds
  exactly the sources the first attempt would have.

## What runs where, and why

| Job | Runner | What it does | Why there |
|---|---|---|---|
| kit checks | `ubuntu-latest` | extract, adapt, rename audit, installer tests, plan, install, verify, second install, inventory, pack, publish, and the same kit on v1.0.7 | none of it needs Xcode, and it finishes in about half a minute |
| IPA | `xcode-27` | extract, adapt, pack, install the ZIP, verify, compile Release for iphoneos with the official `scripts/build-ipa.sh`, package, validate, publish | only a Mac with Xcode 27.2 can compile this app |
| delivery | `xcode-27` | the kit's own tests, the official tests, the lint, the build, the IPA, and the ZIP gate in a second clean checkout | the same, and it is the fuller gate a release needs |

The kit is published by the Linux job, so a kit exists whether or not a Mac is free.

