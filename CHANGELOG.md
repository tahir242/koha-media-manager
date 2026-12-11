# Changelog

All notable changes to Media Asset Management (MAM) for Koha are recorded here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). The release workflow publishes the section that matches the
tagged version as the GitHub release notes.

Companion application: [koha-mam](https://github.com/tahir242/koha-mam).

## [Unreleased]

## [1.2.3] - 2026-12-11

Packaging and metadata for the Koha plugin store; no change in behaviour for libraries.

### Changed

- The `.kpz` now contains `README.md`, `CHANGELOG.md` and `LICENSE` in the plugin folder, so the documentation
  travels with the plugin (the Koha plugin store looks for it there). All four package builders do this.
- `maximum_version` is declared (`26.11.00`). Koha only warns about it, in the plugin list on newer Koha; it
  never blocks installation.
- Release tags are GPG-signed.

## [1.2.2] - 2026-12-11

Fixes for the Koha plugin store's checks; no change in behaviour for libraries.

### Fixed

- The Koha plugin store still could not check the plugin: it reads `minimum_version` as a Koha release tag, and
  Koha's tags have three parts (`v22.11.00`). `minimum_version` is now `22.11.00`.

### Changed

- All text on the plugin's pages goes through Koha's translation macros (`t()`, `tx()` from `i18n.inc`).
- The page fragments are now `layout.inc` and `breadcrumbs.inc` (Koha's naming for includes); every `.tt` page
  includes Koha's `doc-head-close.inc`.
- Checked with Koha's Perl::Critic policy (`.perlcriticrc`): no findings.
- README: stable status, the Koha Plugin Store as a way to get the plugin, minimum Koha 22.11.00.

## [1.2.1] - 2026-12-11

Fixes for the Koha plugin store; no change in behaviour for libraries.

### Fixed

- The Koha plugin store could not check the plugin: `minimum_version` was in Koha's internal number format
  (`22.1100000`), which the store read as the non-existent Koha tag `v22.1100000`. It is now `22.11`. Koha
  compares dotted versions part by part, so installation is unaffected.
- The plugin metadata now declares its license (`GPL-3.0-or-later`), which the plugin store requires.
- **Test connection** now uses Koha's `Mojo::UserAgent` instead of opening sockets with `IO::Socket`, which the
  plugin store does not allow. It is still pinned to the approved address and still verifies the certificate
  against the hostname.

## [1.2.0] - 2026-12-11

First stable release. Works with MAM 1.2.0 (needed for Koha session checks); older MAMs still sign in.

### Security

- A MAM sign-in now ends when the Koha staff session behind it ends. Each sign-in carries a session
  reference, and the new `POST /api/v1/contrib/media-manager/session` route tells the MAM whether that
  Koha session is still open (not logged out or timed out) and what the person may do now. Removed
  Koha permissions end the MAM session; changed ones take effect at the next check. Needs MAM 1.2.0
  for enforcement; older MAMs ignore the reference. Schema 5 adds the `grants` table and
  `codes.session_grant`. Plugin version 1.2.0.

### Added

- **Reviewer patron categories** setting: cataloguers in the listed Koha patron categories may also
  review, approve and publish in the MAM (`media.manage`), so approvers no longer have to be
  superlibrarians. Blank by default (unchanged behaviour).

### Changed

- Licensed under the GNU General Public License v3.0 or later (GPL-3.0-or-later), like Koha: `LICENSE`
  file and a license notice in every Perl module.

### Fixed

- `t/integration/concurrency.t` failed against a real database because its test table lacked the
  `item_id`, `biblio_id` and `session_grant` columns added in later schemas. It now matches schema 5
  and also checks that a used code's session reference is cleared.

## [1.1.0] - 2026-10-26

**Go to MAM** needs MAM 1.1.0 or later (it must accept sign-ins without a record); record and item
sign-ins work with any MAM.

### Changed

- **Go to MAM** on the dashboard now signs the administrator in to the MAM (like **Attach Media**, but
  without a record) and opens it in a new tab. Before, it was a plain link that showed the MAM's
  "Sign in through Koha" page unless you had already used **Attach Media** in that browser session.
- Database schema 4: `biblio_id` of initiations and codes may be empty (dashboard sign-ins). Applied
  automatically on upgrade.
- Releases: `-beta` tags are published as the **Latest** release, so the repository page shows the `.kpz`.
  Only `-alpha`, `-rc` and `-dev` tags are pre-releases.
- Exchange response schema (`openapi.json`): `context.biblio_id` may be `null` (dashboard sign-ins).

### Fixed

- Item-level **Attach Media** was missing on the record page when Koha draws a plain **Edit** button
  instead of an Actions dropdown (Koha does this unless `LocalCoverImages` or `OPACLocalCoverImages` is on).
  The entry now appears as a button next to **Edit** in that case.

## [1.0.0] - 2026-10-24

First public release (beta).

### Added

- **Attach Media** button on the record details toolbar of the Koha staff interface.
- **Attach Media** entry in each item's **Actions** menu, on the record's holdings table and on the
  add/edit item page; items are identified by item number, so no barcode is needed.
- Secure single sign-on to the MAM application (code-v2): opaque single-use codes, browser binding,
  server-to-server exchange, permissions re-checked at every step.
- Record and item context in the sign-in, verified by Koha at initiation, completion and exchange.
- Permission policy: cataloguers (`catalogue` + `plugins → tool` + `editcatalogue → edit_catalogue`) and
  superlibrarians, mapped to MAM capabilities.
- Configuration page with validation, hashed client secret and a rotation overlap window.
- Dashboard with status, connection test and a paginated, filterable audit log with correlation IDs.
- Test-only **Allow HTTP** switch for isolated networks without TLS.
- Rate limits for sign-ins and exchanges; daily maintenance script with audit retention.
- Self-contained package builders for Windows (`.bat`, `.ps1`), Linux/macOS (`.sh`) and Python.
- GitHub Actions workflow that tests every push and publishes a release with the `.kpz` for every tag.
- User Manual and Developer Guide.
