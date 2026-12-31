# Nine roll sharing — implementation and device test guide

## Scope

File-based collaboration stays available after the three free personal rolls. Opening, completing and returning a received roll never consumes a free roll. See [Lifetime unlock](LifetimeUnlock.md) for the StoreKit setup and release sequence.

## Using it

1. Finish nine first-pass photographs and tap **Share First Pass**.
2. Choose AirDrop, Messages, Mail, Files, or another destination in the iOS share sheet.
3. After a successful handoff, the sender stays at the first-pass decision: Save First Pass, Begin Second Pass, and Share First Pass remain available. Save First Pass places the roll in Saved Rolls, with no count limit. Cancelling leaves the original roll untouched. A successful handoff is not proof the recipient has downloaded it.
4. In Messages, let the attachment download, then press and hold it, tap **More…**, then tap the **Share** icon (box with the up arrow) and tap **Nine** in the row of apps. If needed, swipe to the end of that row, tap **More**, then select **Nine** from the list. Or choose **Share → Save to Files**, then select the saved file using **Or Import Shared Roll** on Home. You can also drag a single .nineroll file from Files onto the Home screen in Nine. A blue two-person icon marks received rolls in Saved Rolls and Completed Rolls.
5. The recipient opens it and shoots the second pass normally. Progress persists between sessions.
6. In the finished-roll viewer, **Share Completed Roll** shares the nine developed images in a `.nineroll` file. Existing single-image/contact-sheet sharing remains available.
7. The sender imports that file into Completed Rolls. It is a separate archive entry; their original first pass is not overwritten or removed. Imported completed rolls are not automatically added to Photos.

Long-press an untouched saved first pass to share or re-share it. Completed-roll sharing is available only when this device received the first pass and completed the second. It is hidden for self-originated rolls (even if their first pass was shared outward) and imported finished archives. Older completed archives without recorded first-pass origin do not offer this option.

Both people need a Nine build with this feature. The currently published older app cannot import this format.

On two phones, check that Messages and Mail include both the attachment and the appropriate first-pass or completed-roll instructions. Verify that AirDrop and Save to Files offer only the roll. Try Share → Nine with Nine closed and again while a roll is in progress.

## Saved-roll limits

There is no saved-roll count limit, whether rolls are personal or shared. Files still consume device storage. Exporting only to Files also counts as a successful share-sheet handoff; Nine does not track the destination or verify another person received it.

## Privacy

No network client, accounts, identity collection, tracking, analytics, contact access, or backend was added. Nine processes and stores rolls locally. Sharing is an explicit user action via the system share sheet; the selected delivery service has its own handling and privacy practices.

A first-pass file includes nine source photographs, the visible roll title, the style, a random roll identifier, and format/version information. A completed file contains only nine finished images plus those basic roll fields; the contact sheet is recreated on import. Neither contains the underlying source exposures after completion, capture timestamps, camera settings, device identifiers, account details, or embedded GPS/EXIF/IPTC source metadata. Images are re-encoded from pixels to JPEG at 0.98 quality at their existing dimensions. The visible photographs and a user-written title can themselves contain personal information.

The file is not encrypted by Nine. It is intended to be read by the chosen recipient. Do not market the extension as preventing extraction of first-pass photos. No sharing destination or recipient is recorded.

Temporary outgoing files are removed after share-sheet dismissal. Interrupted sessions are cleaned on a later export after one day. Durable rolls remain in Nine's existing local storage and follow existing device-backup behavior.

## Data integrity

- Versioned binary property-list envelope, separate from private storage manifests.
- Only first passes with exactly nine images or completed rolls with exactly nine images are portable.
- Incoming files never choose local paths or local roll identities.
- Repeat imports are recognized by a local content fingerprint; existing progress is retained, including after restart.
- Different incoming completed results are kept as separate archive entries.
- Received JPEGs are checked for count, size, square dimensions, orientation, and decodability, then metadata is stripped.
- File cap: 256 MiB. Image cap: 24 MiB encoded, 25 million pixels, maximum side 6000 pixels. These are safety bounds, not saved-roll count limits.
- External file-provider reads use security-scoped access and file coordination. Nine asks iOS for a copy when opening documents. Only copies in Nine’s Documents/Inbox are removed after a successful import or recognized duplicate. Files picked from external storage remain untouched. Dragged files are read before the provider callback ends.
- Legacy roll manifests default to unshared with no import fingerprint.

## Checks

Run `zsh Tests/run-roll-sharing-checks.sh` from the Nine source folder on a Mac with Xcode. It builds a standalone Mac Catalyst executable against the production core code and uses temporary test storage. It does not launch Nine or alter real rolls.

Coverage includes both file round trips, metadata removal, unlimited personal and shared saves, repeat imports, preservation of active work, partial second-pass restart, share cancellation/success, completed return, invalid files, old manifest decoding, and temporary-export cleanup. Image blending itself is outside this harness: completed-transfer tests use known fixture images.

Production core passes an iOS simulator SDK typecheck. A temporary UI-check copy also typechecks using the equivalent SwiftUI State property wrapper through a type alias, because this execution environment prevents Xcode's new State macro helper from launching. This is not a substitute for a normal Xcode build. Simulator execution and end-to-end device sharing were not available in this session.

## Two-iPhone acceptance checklist

- Build and run in Xcode, then install this build on both phones.
- On phone B, keep three personal Saved Rolls and an unrelated partial roll.
- On phone A, finish a first pass. Cancel sharing once: confirm the decision screen and all nine frames remain.
- Share by AirDrop. On A, tap Save First Pass to retain the shared roll; confirm B receives a fourth Saved Roll without losing its unrelated partial roll.
- Repeat the import: no duplicate, reset, or overwrite.
- On B, shoot two second-pass frames; return Home, force-quit, reopen, and continue from frame three. Repeat-import the original file and verify those two frames remain.
- Finish on B and share the completed roll back. Confirm A has nine images and a contact sheet in Completed Rolls, with its original saved first pass retained.
- Test opening from Messages/Mail and from Files with Nine both closed and already running. File-provider delivery depends on the selected service; use Import Shared Roll as a fallback.
- Check a drop from Files while on Home. Verify the original remains in Files and dropping it again preserves progress. Try Messages → Share → Nine with the same attachment, then repeat with Save to Files and the in-app picker.
- Re-share from a saved first-pass row and confirm completed-roll sharing is hidden for self-shot rolls.
- Test invalid/truncated/newer-version files: a readable error, no damaged existing rolls.
- Verify share-sheet errors, cancellation, app backgrounding, large real-camera rolls, low storage, and camera preview restart after dismissal.
- Check layout and larger text on a small iPhone. Verify the first-pass dialog and completed-roll button are reachable.

## Before publishing

Add a brief explanation of collaborative roll sharing to the app description/help and privacy page, emphasizing user-initiated file transfer and the inclusion of first-pass photos. Review the App Store privacy answers against the final shipping build. No website edits or App Store submissions were performed here.

## Build 102 — Save to Nine

Quit Xcode and run Nine/ShareExtension/Install.command once from Finder. It applies the checked project-file patch, keeps a backup of the previous project file, and sets both targets to inherit the project-level version and build. For later releases change those numbers under PROJECT → Nine → Build Settings → Versioning. Keep the original paid-app cutoff at 100.

Under Signing & Capabilities, select the same developer team and automatic signing for Nine and NineShare. Register group.com.afterimage.camera in App Groups if needed and check it for both targets, including Release. The extension's bundle ID is com.afterimage.camera.share. No other apps should join the group. Build and run the Nine scheme.

The extension stages one binary roll at a time, writes a protected partial file in a backup-excluded group directory, then publishes it by renaming it. Confirmation means the file was staged. Only Nine validates and develops the photos. On activation it imports completed copies without interrupting the active roll. Temporary copies are removed after a successful import, duplicate detection or rejection of malformed data. Retryable failures and future formats remain for a later attempt. Stale partial files are cleaned after a day on activation.

Device check before distribution:
1. Install build 102 on the recipient. Use an existing Messages attachment from build 101. Press and hold → More… → Share (box with the up arrow) → Nine (or **More** at the end of the app row → **Nine**). Verify the extension shows its confirmation.
2. Verify Roll received appears, tap Done, then open Nine. Check Saved Rolls and the free-roll count. Send the same file again and check progress is preserved.
3. Repeat with Nine already running and an unfinished personal roll. Test a large real-camera file. Complete the imported roll and send it back to a second device running 102. Check Completed Rolls.
4. Test Files → Share → Nine separately to isolate Messages behavior. If a provider offers generic data, Nine requires the .nineroll filename and binary header. Test a non-roll file and ensure no unrelated files are saved.
5. Confirm Save to Files → Or Import Shared Roll still works. Check TestFlight on both devices before releasing.
