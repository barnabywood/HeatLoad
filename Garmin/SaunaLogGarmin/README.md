# Sauna Log for Garmin

Connect IQ companion app for Sauna Log. It requires activation from the Sauna Log iPhone app before a session can start.

The app supports sauna and steam-room sessions, four timer presets, live heart rate and calorie metrics where the device provides them, optional temperature and humidity details, cold-shower recording, offline session storage, and session transfer back to the iPhone when the phone is available.

The iPhone sends entitlement and configuration messages through the Garmin Connect IQ companion SDK. Garmin sessions are then added to Sauna Log history and imported into Apple Health by the iPhone app.

## Local Build

The Connect IQ compiler currently requires Java 11 on this Mac. From this directory:

```sh
SDK="$HOME/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262"
KEY="$HOME/Documents/SaunaLogGarminKeys/developer_key.der"
export JAVA_HOME=/opt/homebrew/opt/openjdk@11/libexec/openjdk.jdk/Contents/Home
export PATH="$JAVA_HOME/bin:$PATH"
export JAVA_TOOL_OPTIONS='-Djava.awt.headless=true'
"$SDK/bin/monkeyc" -f monkey.jungle -o /tmp/SaunaLogGarmin.prg -y "$KEY" -d fr165m -w
```

## Activation regression checks

Watch build `activation-2` compares deserialized string values with `.equals()`.
Monkey C `==` compares String object identity; the previous handler silently
rejected dynamically received entitlement/configuration message types. Repeated
entitlements now retain session state and return `saunaLog.activation` to iPhone.
Status acknowledgements use a separate connection listener so they cannot delete
pending session records.

Build tests with `monkeyc -f 'monkey.jungle;tests.jungle' -t -d fr165m -y /path/to/key.der -o /tmp/sauna-log-tests.prg`.
Run them in the simulator with `monkeydo /tmp/sauna-log-tests.prg fr165m -t`.
The three tests cover accepted/persisted activation, invalid activation, and
configuration including deserialized unit strings and floating-point temperatures.
Simulator outbound transmit may show an Android/ADB bridge alert when no simulated
phone transport is configured; this is separate from the physical iPhone BLE link.

## Compatibility update (compatibility-4)

The production manifest targets 115 modern, full-round watch products with Connect
IQ 3 or later. It includes Forerunner 165/165 Music, 265, 965, 55, 255/255S,
955, 965, 970, Venu 2/3/4, Vivoactive 4/5/6, Fenix 5 through 9 round variants,
Epix, Enduro, Instinct AMOLED, Approach, D2 and Descent round watches. Square,
semi-round/cut-out, analogue-hands, bike-computer and handheld profiles are not
selected because their display geometry or input model is not a reliable fit for
this UI.

Touch interaction remains available. On button-led round watches, Enter/Start
selects, Up/Down moves the visible focus, and Esc/Lap goes back. This keeps the
same session flow without pretending that a touch-only layout works on every
device. See `SUPPORTED_DEVICES.md` for the exact manifest list and the validation
matrix used for this release.

## Round-screen layout update (layout-3)

Buttons use screen-relative geometry shared by drawing and tap handling. Their
rectangular bounds are inset to the circular display chord so no corner crosses
the visible bezel. Headers use measured Garmin font widths to fit the circle.
The live screen includes a labelled scroll cue for settings. Forerunner 165 native
resolution is 390 × 390; simulator window scaling is not used for layout values.

`roundButtonsFitVisibleDisplay` verifies every button's bounds on 390- and 215-pixel
circles, tap inclusion/exclusion, and separation of timer/start and control rows.
The Forerunner 165 simulator was also used to inspect the type, timer, live metrics,
controls, and heat-settings screens. Physical touch comfort still needs checking
on the actual watch.
