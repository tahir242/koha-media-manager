# Upgrade checklist

Use this checklist when upgrading the plugin on a Koha installation. Work through it on a test instance before upgrading production.

## Before upgrading

- [ ] Note the current plugin version and Koha version.
- [ ] Back up the Koha database and the plugin configuration.
- [ ] Read the release notes for breaking changes.
- [ ] Confirm the MAM is reachable from the Koha server.

## After upgrading

- [ ] Open a record with existing attachments and confirm they still load.
- [ ] Attach a new file to a record and to an item.
- [ ] Confirm the attachment appears in the OPAC.
- [ ] Test single sign-on to the MAM from the staff interface.
- [ ] Check that permissions still limit who can add and remove media.

## If something breaks

Record the Koha version, plugin version, browser, and the exact error message. Restore the backup if attachments are missing, then report the issue with those details.
