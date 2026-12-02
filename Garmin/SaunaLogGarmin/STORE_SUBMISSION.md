# Garmin Connect IQ Store submission

## Package

`SaunaLogGarmin-compatibility-1.1.iq` is the production Connect IQ package. It was
built from the production jungle with release stripping, signed with the Sauna Log
developer key, and compiled for every product in `manifest.xml` (including
Forerunner 165 Music, 265 and 965).

The `.prg` package is for local sideloading only and should not be uploaded to
the Store.

The manifest application ID remains `667D6844-184E-40CC-AA46-AC6A98EF68BB` so this
is an update to the existing Garmin Store listing, not a second app.

## Before submitting

1. Confirm the Garmin Developer Program account is active and the developer
   terms are accepted.
2. Confirm the application ID in `manifest.xml` is the intended Store app ID.
   Do not create a second app for an update.
3. Prepare a 512x512 or larger square app icon with the Sauna Log branding.
4. Prepare Store screenshots for the Forerunner 165 and any other devices you
   want to feature. Screenshots must be captured from the real app, not the
   simulator frame.
5. Confirm the iPhone companion app is available to testers and that the Store
   description explains that the Garmin app requires Sauna Log on iPhone.

Prepared creative assets are in the Downloads production folder:

- `SaunaLog-Garmin-cover-500.jpg` — 500 x 500, under 300 KB, for the Store cover.
- `SaunaLog-icon-512.png` — Sauna Log app icon.
- `SaunaLog-icon-128.png` — optional 128 x 128 device icon.
- `SaunaLog-screen-iphone.jpg` and `SaunaLog-screen-garmin.jpg` — Store screen images, each under 150 KB.
- `SaunaLog-Garmin-banner-1440x720.png` — optional Hero Image, 1440 x 720 and under 2 MB.

## Upload steps

1. Sign in to the Garmin Connect IQ Store developer portal.
2. Open the existing Sauna Log application, or choose **Add application** if
   this is the first Store release.
3. Choose **Upload new version**, upload `SaunaLogGarmin-compatibility-1.1.iq`,
   and enter **1.1** in the Store's **App Version** field. The package manifest
   declares version **1.1.0**, the three-part format required by Garmin's SDK.
4. Review the generated compatibility list against `SUPPORTED_DEVICES.md`. Keep
   the round products selected; do not add square, cut-out or analogue profiles
   unless their layout and controls have been tested separately.
5. Enter the Store title, short description, full description, category,
   privacy URL, support URL, icon, screenshots, and release notes.
6. In the description, state that the Garmin companion requires the Sauna Log
   iPhone app for activation, settings, entitlement, and session transfer.
7. Run Garmin's validation checks. Resolve any blocking errors; launcher-icon
   scaling warnings for legacy devices are non-blocking but should be reviewed
   if those devices remain selected.
8. Submit the version for Garmin review.

The package has been compile-checked for Forerunner 165 Music, Forerunner 265,
Forerunner 965, Fenix 7, Fenix 5S, Forerunner 245, Forerunner 55 and Venu 2S.
Physical testing is still recommended for each watch family before enabling a
new product in the Store.

All eight representative profiles also passed all seven regression tests in the
official Garmin simulator on 28 October 2026 (56 passes, no failures/errors).

## Suggested customer-facing description

Sauna Log for Garmin records sauna and steam-room sessions from your watch,
with timer presets, heart-rate and calorie metrics where supported, heat
settings, cold-shower tracking, and offline session storage. Pair it with the
Sauna Log iPhone app to activate the companion, sync settings, and transfer
completed sessions. No subscription.

## Release notes

Compatibility update with expanded round-watch support, button navigation for
button-led watches, large touch targets, sauna and steam-room timers, live
metrics, heat settings, cold-shower tracking, offline session storage, iPhone
activation, and session transfer.

## After approval

1. Copy the public Garmin Store URL into the Garmin download button on
   `website-mockup/garmin.html`.
2. Keep the iPhone App Store link separate; users need both apps.
3. Test installation from the Store on a Forerunner 165 and verify activation,
   session transfer, trial limits, and paid unlock propagation.
