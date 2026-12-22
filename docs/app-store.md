# Uplink for iPhone

## Validate the listing

Run **Actions → Prepare App Store release → Run workflow** on the latest
`main`. It checks the release files on Ubuntu without Apple credentials.
It rejects stale reruns. This step makes no changes in App Store Connect.
Run the same file checks locally from the repository root.

~~~sh
python3 -B scripts/version.py
python3 -B scripts/listing.py
(cd scripts && python3 -B -m unittest test_version test_listing)
~~~

The en-US description, keywords, marketing URL and support URL live in
[fastlane/metadata/en-US](../fastlane/metadata/en-US). Keep review information
and account details out of that directory. The first release has no What’s New
field. Check [Apple’s listing limits](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)
before adding more fields.

Use the [Store graphics command](../CONTRIBUTING.md#app-store-graphics) on
a dedicated simulator to replace the four iPhone screenshots. Inspect every
image for private data, readable text and an accurate match to the candidate.
Copy only the approved, numbered PNGs to `screenshots/appstore/framed/en-US/`.
After inspecting them, record the exact files in order with the following command.

~~~sh
(cd screenshots/appstore/framed/en-US && shasum -a 256 *.png > ../../en-US.sha256)
python3 -B scripts/listing.py
~~~

The Mac compositor checks image decoding, dimensions and opacity. The portable
check compares the framed RGB PNGs to the reviewed checksums. Review image and
checksum changes together. These controls cannot judge the content of a screen.

## Public listing for review

Confirm the name and subtitle in App Store Connect before publication.
The proposed name is **Uplink – Knowledge Capture** and the subtitle is
**Save links, files and notes**. Keep the existing app record and bundle IDs.
Check the [support contact](https://valtteriluomapareto.github.io/uplink/support/)
and obtain approval for the [privacy policy](https://valtteriluomapareto.github.io/uplink/privacy/)
before removing its draft label. Compare both pages to the shipped behavior
and the App Privacy answers.

## Prepare reviewer access privately

Use a dedicated private repository with an initial README and synthetic data.
Grant a fine-grained GitHub token access to that repository alone, with Contents
read and write. Confirm the repository has no personal data, sensitive workflows
or production integrations. Treat every file as writable. Test from a clean
installation and allow enough time for review. Provide the credential only in
the private App Review information in App Store Connect. Keep it out of public
issues, screenshots, logs and this repository. Revoke it after review.

### Suggested notes for App Review

Uplink saves Markdown files directly to a private GitHub repository. The
provided review credential connects to an isolated repository. You do not
need to create a GitHub account or enter a personal token.

1. Tap **Connect to GitHub**, paste the supplied token and tap **Continue**.
   Confirm the review repository and default branch. Tap **Connect**, then **Done**.
2. Enter `https://example.org/` and add the comment “Read again tomorrow”.
   Tap **Save to GitHub**. Check the saved receipt and its path in **History**.
3. In Files, share a small sample document. Select **Uplink** from the share
   sheet, using **More** if needed. Add a comment and save. For a 2 MB file,
   choose **Queue on iPhone** and open Uplink to finish the upload. The share
   sheet queues files over 1 MB through 10 MB.
4. To try offline recovery, turn off connectivity, save a short note and
   check that History shows it as queued. Restore connectivity and reopen
   Uplink. Check that the item becomes saved.

### Maintainer checks

Before submission, verify the sample note, comment and attachment in the
review repository. Check the signed archive and both target versions, privacy
manifests, export compliance and installation on an iPhone. The selected build
must be the exact tested **TestFlight and App Store** archive. Record its number
and source commit. An internal-only archive is ineligible. Check the final
listing, review access, contact details, availability, rights and age rating.
Select manual release. The maintainer submits for review and decides when to
publish after approval.
