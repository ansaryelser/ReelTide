# Contributing to ReelTide

[简体中文](CONTRIBUTING.md) · English · [Development](docs/development.md) · [Releases](docs/releasing.md)

Issues and pull requests are welcome in Chinese or English. Small fixes can go straight to a PR. For changes to subscriptions, local storage, player dependencies or major interactions, consider discussing the use case and compatibility plan in an issue first.

## Before opening a PR

1. Fork this repository and branch from the current `main`, for example `fix/resume-position`.
2. Keep each PR focused. Separate unrelated refactoring, bulk formatting and dependency upgrades so each change is easy to review and revert.
3. Describe the observable result in the commit title, for example `fix: keep the current episode when switching streams`. Common prefixes include `fix`, `feat`, `docs`, `test` and `ci`.
4. For code changes, run the following checks on Windows x64. See the [setup instructions](docs/development.md).

```powershell
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --no-pub --fatal-infos
flutter test --no-pub --reporter expanded
```

## Evidence for reviewers

| Change | What to include |
| --- | --- |
| Bug fix | Minimal reproduction, expected and actual behavior, a regression test covering the original issue |
| UI or shortcuts | Before and after screenshots or steps, checks at normal size and 760 × 520, keyboard focus and back navigation |
| Subscriptions, search or storage | Sanitized fixtures, failure cases and compatibility with old data. Prefer local stubs over live services |
| Playback, native plugins or packaging | Windows and Flutter versions, relevant [playback or setup checks](docs/development.md), first-run and upgrade behavior |
| Companion or rules | Use original offline fixtures, cover cancellation, revocation and timeouts, and list runtime requirements. Check `test/examples_test.dart` when changing configuration examples. |
| Performance | Before and after measurements on the same machine with the same input and method |
| Documentation | Verify local links and check both languages when user instructions change |

Describe any skipped checks and remaining risks. Only mark checks you ran. If dependencies change, commit `pubspec.lock` and explain the purpose and license of each new dependency. Leave version bumps to release preparation.

## Privacy and licensing

- Keep real `data/tvbox.json` files, history, API keys, signed URLs, private keys and build outputs out of Git. Sanitize screenshots, logs and crash reports.
- Use original or authorized test media. Credit third-party samples and dependencies, preserve required notices and keep installed player libraries out of uploads.
- Contributors must have the right to distribute their code under this project's [MIT License](LICENSE). [Third-party components](docs/third-party.md) retain their own licenses.

## Pull requests and review

Target `main` and use the PR template to explain the problem, verification steps and risks. Link related issues. Use a draft PR if work is still in progress.

Reviewers should reproduce the change, then check scope, failure handling, compatibility and tests. Label blocking issues separately from suggestions. For workflow or download changes, review permissions, origins, checksums and archive contents.

Push follow-up commits to the same branch and respond to review comments. Before merging, confirm that **Windows CI** passes, blockers are resolved and user-visible changes are verified. GitHub may require maintainer approval for a first-time contributor's workflow.
