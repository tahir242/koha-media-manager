# Upgrade checklist

Use this checklist when moving a production Koha site to a new release of this plugin.

## Before upgrading

- [ ] Note the current plugin version, Koha version, and MAM version.
- [ ] Read the release notes and `CHANGELOG.md` for the target version.
- [ ] Back up the Koha database and the plugin configuration.
- [ ] Confirm the MAM is reachable from the Koha server and single sign-on still works.
- [ ] Try the upgrade on a test instance first when one is available.

## After upgrading

- [ ] Open a record with existing attachments and confirm they still list correctly.
- [ ] Attach a small test file to a record and to an item.
- [ ] Check the published link appears in the OPAC for both cases.
- [ ] Confirm MARC 856 and 952$u values look right on the test record.
- [ ] Remove the test attachment and confirm the link is cleaned up.
- [ ] Check staff permissions: users without the right permission cannot attach or delete.

## If something breaks

Record the plugin, Koha, and MAM versions, the exact error message, and whether existing attachments are affected. That detail makes a bug report much faster to act on.
