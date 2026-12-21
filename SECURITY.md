# Security policy

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Use
[**Report a vulnerability**](../../security/advisories/new) on the *Security* tab of this
repository, which reaches the maintainer privately. Include what an attacker could do, the steps to
reproduce it and the version of Declic (*About* in the menu).

You should get an answer within a week. Once a fix is released, the advisory is published with
credit to you, if you wish.

## Supported versions

Only the latest release gets fixes: the app updates itself, so please update before reporting.

## What Declic does with your data

- Permissions: *Screen Recording*; *Accessibility* for auto-scroll; microphone, camera and speech recognition only when first used.
- Data: captures, history and Studio projects stay in `~/Library/Application Support/Declic`; OCR and captions run on your Mac.
- Updates are downloaded from this repository's GitHub releases and installed only if the new app
  is signed with the same certificate as the running one.
