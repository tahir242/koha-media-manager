# Contributing to koha-media-manager

Thanks for helping improve koha-media-manager. This guide covers local setup, testing, and opening a pull request.

## Setup

This is a Koha plugin written in Perl, with tests in `t/`. You will need a Koha development environment to run the plugin end to end. See the README and the `docs/` folder for installation and configuration details.

## Tests

Run the test suite from the repository root with:

```bash
prove -r t/
```

Some tests may need a configured Koha instance. If a test cannot run in your environment, say so in your pull request and explain what you checked instead.

If you fix a bug, add a test that covers it where practical.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Keep each pull request focused on one change. Describe what changed and why, and link any related issue.
3. Follow the style of the surrounding code, and update the README or `docs/` when behaviour changes.
4. Open the pull request against `main` and be ready to respond to review comments.

## Reporting issues

Use the issue templates. Include your Koha version, operating system, and steps to reproduce the problem. Please remove any tokens, passwords, or other secrets from logs before sharing them.

For security vulnerabilities, see [SECURITY.md](SECURITY.md) instead of opening a public issue.
