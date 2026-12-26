# Contributing to koha-media-manager

Thanks for helping improve koha-media-manager. This guide covers local setup, testing and opening a pull request.

Before you start, read [docs/DEVELOPER_GUIDE.md](docs/DEVELOPER_GUIDE.md). It is the main reference for setup, architecture and testing, and section 13 sets out how contributions are expected to be made.

## Setup

This is a Koha plugin written in Perl, with tests in `t/`. You will need a Koha development environment to run the plugin end to end. See the README and the developer guide for installation and configuration details.

## Tests

Run the test suite from the repository root with:

```bash
prove -r t/
```

The tests do not need a Koha instance: they run against the mock in `t/lib/MockKoha.pm`. Only `t/integration/concurrency.t` needs a database, and it skips when none is configured. If a test cannot run in your environment, say so in your pull request and explain what you checked instead.

Before a release, and for changes that affect the staff pages, the sign-in flow, or the plugin pages, work through the staging checklist in section 10 of the developer guide on a staging Koha instance. You can report the results with the platform report issue form.

If you fix a bug, add a test that covers it where practical.

## Building the KPZ

Build the package with the `scripts/build_kpz.*` builders. They build from an allowlist, so add any new runtime file to the allowlist in all four builders, otherwise it will not ship in the KPZ.

## Translations

User facing strings in templates should use the translation functions, `t()` in templates and `tx()` where a string takes placeholders, so that they can be translated. Do not hard code user facing text without them.

## Pull requests

1. Fork the repository and create a branch from `main`, named for the change, such as `feature/...`, `fix/...` or `docs/...`.
2. Keep each pull request small and focused on one change. Describe what changed and why, and link any related issue.
3. Follow the style of the surrounding code.
4. Update the README, the developer guide and `CHANGELOG.md` when behaviour changes, and add a `CHANGELOG.md` entry for your change in Keep a Changelog format.
5. Say in the pull request what you tested, including any staging checklist items you ran and anything you could not test.
6. Open the pull request against `main` and be ready to respond to review comments.

## Reporting issues

Use the issue forms. Include your Koha version, MAM plugin version, MAM daemon version (if you know it), operating system and the steps to reproduce the problem. Please remove patron data, tokens, passwords or other secrets from logs before sharing them.

For security vulnerabilities, see [SECURITY.md](SECURITY.md) instead of opening a public issue.
