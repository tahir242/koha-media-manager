# Troubleshooting

Use this page alongside the manual in the docs folder when an attachment, sign on or OPAC link does not behave as expected.

## First checks

- Confirm you are using the latest version and note the Koha version.
- Check that the media manager and Koha can reach each other over the network.
- Retry with a small test file on a test record before using live records.
- Look for the exact error in the browser console and the server logs.

## Attachments do not appear

Check that the record and item identifiers match, that the file type is supported, and that the published MARC fields were saved. Clear any OPAC cache and reload the record.

## Sign on fails

Check the single sign on settings on both sides, including redirect addresses and clock drift between servers. Do not paste secrets or tokens into an issue.

## Still stuck

Open an issue with your Koha version, this project version or commit, steps to reproduce, and the exact error with secrets removed.
