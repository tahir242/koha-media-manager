# Security Policy

## Supported versions

Security fixes are applied to the latest release of koha-media-manager and to the `main` branch. Older releases do not receive security updates, so please upgrade before reporting an issue that may already be fixed.

| Version | Supported |
| --- | --- |
| Latest release (currently 1.2.x) | Yes |
| Older releases | No |

## Reporting a vulnerability

Please do not report security vulnerabilities through public GitHub issues.

GitHub private vulnerability reporting is not enabled for this repository yet. The maintainer should enable it under Settings, then Code security, so that reports can be made privately through the Security tab. Until then, please contact the maintainer, [@tahir242](https://github.com/tahir242), privately through the contact details on their GitHub profile. If private vulnerability reporting is enabled, use the "Report a vulnerability" option under the Security tab instead, as that keeps the report private until a fix is ready.

A useful report includes a description of the vulnerability and its impact, the plugin and Koha versions affected, and steps to reproduce it. Please remove real credentials, tokens and other secrets from anything you share.

## What to expect

The maintainer will acknowledge your report, investigate, and work on a fix. Please allow a reasonable opportunity to release a fix before disclosing the issue publicly. Reporters who act in good faith will be credited unless they prefer to remain anonymous.

## Scope

This policy covers the koha-media-manager plugin code in this repository. Areas of particular interest include the sign-in hand-off, CSRF protection, the plugin configuration, and the REST endpoints the plugin exposes.

Vulnerabilities in Koha itself, in third party dependencies, or in a particular library's server configuration are out of scope here and should be reported to the relevant project or administrator. If you are not sure whether something is in scope, report it privately and we will help route it.
