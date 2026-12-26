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

Some tests may need a configured Koha instance. If a test cannot run in your environment, say so in your pull request and explain what you checked instead.

Before a release, and for changes that affect the OPAC or the plugin pages, work through the staging checklist in section 10 of the developer guide on a staging Koha instance. You can report the results with the platform report issue form.

If you fix a bug, add a test that covers it where practical.

## Pull requests

1. Fork the repository and create a branch from `main`, named for the change, such as `feature/...`, `fix/...` or `docs/...`.
2. Keep each pull request small and focused on one change. Describe what changed and why, and link any related issue.
3. Follow the style of the surrounding code.
4. Update the README, the developer guide and `CHANGELOG.md` when behaviour changes.
5. Say in the pull request what you tested, including any staging checklist items you ran and anything you could not test.
6. Open the pull request against `main` and be ready to respond to review comments.

## Reporting issues

Use the issue forms. Include your Koha version, koha-media-manager version, operating system and the steps to reproduce the problem. Please remove any tokens, passwords or other secrets from logs before sharing them.

For security vulnerabilities, see [SECURITY.md](SECURITY.md) instead of opening a public issue.
