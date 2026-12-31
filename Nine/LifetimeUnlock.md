# Nine Camera • Lifetime unlock

The live app stays paid until you change its price in App Store Connect. The development project uses StoreKit 2. Apple handles payment and ownership. Nine stores up to three local roll IDs in its own preferences. No account, analytics service or purchase server is added.

## 1. Test locally without a real payment

1. Open Nine.xcodeproj. Add Nine/Tests/Nine.storekit via File → Add Files to “Nine”. Reference the file in its current location, with no target membership.
2. Select the Nine scheme. Choose Product → Scheme → Edit Scheme → Run → Options → StoreKit Configuration → Nine.storekit. This is for development runs only.
3. Run on a test phone with no important photos in Nine. Look for “3 free rolls left · Unlock Nine”. Tap it to check the US test price of $4.99, then close. You can purchase early. The actual store price always comes from Apple.
4. Start a roll and leave after a few shots. Resume and complete the first nine frames. Save it. Check for two remaining. Repeat twice. Leave the third roll saved and relaunch. New starts should now require a purchase. Finish saved passes, open existing work and import a friend's roll. None should cost another roll. Deleting a roll should never replenish the allowance.
5. Cancel a test purchase, then purchase. Check for unlimited starts and no offer on relaunch. Use Xcode’s StoreKit transaction manager to simulate a refund, a pending purchase and approval. Check that refund removes the unlock and approval grants access. Try Restore Purchases from the offer. Clearing StoreKit transactions does not clear Nine’s local roll count. Never delete a working installation just to reset the trial.
6. Set Run → Options → StoreKit Configuration back to None before sandbox testing. Use a TestFlight build and a separate test device to verify real product lookup and purchase restoration. TestFlight uses sandbox purchases. Existing paid customers will appear as trial users in sandbox because Apple does not supply the true original build there.

## 2. Set up the real product

Use the existing Nine Camera record in App Store Connect. Check the Paid Apps agreement, banking and tax status. Under Monetization → In-App Purchases, add one product.

| Field | Value |
| --- | --- |
| Type | Non-Consumable |
| Reference name | Nine Lifetime Unlock |
| Product ID | com.afterimage.camera.lifetime |
| Base territory and price | United States, USD 4.99 |
| English display name | Unlimited Rolls |
| English description | Start unlimited rolls with a single lifetime purchase. |

Make the product available wherever Nine is available. Add a screenshot of the unlock screen and review notes explaining the early purchase link, restoration and the three first passes. Check the Nine target’s Signing & Capabilities for In-App Purchase. The local StoreKit file does not create a live product.

## 3. Protect previous buyers

Before upload, check the build numbers of every paid release in App Store Connect. The proposed first free build is **100**. Every paid iOS build must be below 100. If necessary choose a higher number and update RollAccess.firstFreeBuild and the boundary tests before archiving. Keep this cutoff fixed for all later versions. Marketing version 1.1 is separate. Set the Xcode app target to version 1.1, build 100 for the first candidate. Confirm the archived build number after upload.

A verified original production build below the cutoff unlocks Nine permanently. Sandbox and Xcode receipts do not trigger the paid-app exception. If the original purchase cannot be verified, the app withholds the purchase button and offers restoration. Test an existing buyer’s update and a fresh installation with the original Apple Account after release. Never ask a previous buyer to repurchase.

## 4. Release order

1. Test the upgrade with existing saved work. Run the app tests and resolve the old three-saved-roll assertion in NineTests using Tests/UnlimitedSavedRolls-XcodeTests.patch if still present. The independent checks run with `zsh Tests/run-roll-sharing-checks.sh`.
2. Update screenshots, app description, website and support copy. Explain that three personally initiated rolls are free, each counts on completion of its first pass, receiving rolls remains free, and the unlock is a one-time purchase. The allowance is local and may reset on reinstall or another device.
3. Select manual release. Attach the first non-consumable to the same new version in App Store Connect and submit both for review. Keep the existing app paid during review.
4. After approval, coordinate the download price change to Free before releasing build 100. Confirm free pricing across territories first. Some people may receive the old build for free in this interval and retain lifetime access. This is intentional to avoid charging anyone twice. Do not release a build at or above the cutoff while downloads still cost money.
5. Verify the live price, restored access, product availability and existing users’ saved rolls. Keep a record of the first free build with the release notes.
