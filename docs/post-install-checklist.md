# Post-install checklist

Use this checklist after installing Koha Media Manager. Work through it with a test record before staff start attaching files to live catalogue records.

## Access and configuration

- Sign in to Koha with an account that has the permissions needed for the plugin.
- Confirm that the media service address and sign-on settings match your deployment.
- Check that any shared secret or token is stored outside public web directories.
- Confirm that staff who should not manage media cannot open the management screens.

## Test record checks

1. Open a test bibliographic record in the staff interface.
2. Attach a small image or document and confirm that the upload completes.
3. Reopen the record and confirm that the attachment is listed with the expected title and type.
4. Open the OPAC view and confirm that only material intended for public display is visible.
5. Test an item level attachment if your library uses item level media.
6. Remove the test attachment and confirm that the record no longer links to it.

## Before go-live

Back up the Koha database and uploaded media, agree who may publish files to the OPAC, and record the plugin and Koha versions in your change log. If a check fails, note the record number, file type, browser and exact error message before opening an issue.
