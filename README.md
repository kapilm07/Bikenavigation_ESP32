# RideNav 2.4 · iPhone and ZARAA

This is a SwiftUI source project for iOS 26 with an optional ESP32 sketch. There is no speech engine, voice toggle or background audio mode. The dashboard uses a generated R15 V4 illustration. Replace App/R15.png with a wide photo of your own bike using the same filename.

## Build on GitHub from Windows

1. Extract the ZIP. Use a new branch or a new private repository. Put the contents of RideNav at the repository root so project.yml, App, Widget, Shared and .github are siblings. Include the hidden .github/workflows/build.yml file. It replaces the old BikeNav build. The old standalone BikeNavApp.swift is no longer needed.
2. Commit and push. In Actions, open RideNav iOS and the build job. The macOS runner generates the project with XcodeGen, builds both targets and verifies that the extension and image are packaged.
3. Download the RideNav-unsigned artifact and extract the IPA. This is an unsigned build. It needs signing before installation. Preserve the embedded RideLive.appex and sign it with its own matching provisioning profile. Some sideloading tools strip extensions, which removes the Lock Screen and Dynamic Island UI.

## Build and sign on a Mac

Install Xcode 26 with the iOS 26 SDK and XcodeGen. From the directory containing project.yml run

    mkdir -p Generated
    xcodegen generate
    open RideNav.xcodeproj

Choose your development team for both targets. If needed, change com.bikenav.app to a unique ID and use that ID plus .RideLive for the widget. Update project.yml to retain changes across regeneration. Select the RideNav scheme and run on iPhone. The original app identifier was kept for continuity. Using the same signing team and ID can replace a previous installation.

## Stationary checks before riding

- Allow Bluetooth and precise location. Enable weather in Settings if desired. Open-Meteo receives rounded coordinates. Apple handles search, geocoding and directions. Map mode with a connected display requests nearby roads from the public Overpass service using precise coordinates. Public services can be unavailable. Review service terms before distribution.
- Open Device and tap Test display. The original BikeNav firmware works with the same service and characteristic UUIDs. Its Bluetooth name stays BikeNav. The app labels the companion ZARAA.
- Optional firmware in Firmware/ZARAA uses the original wiring and libraries including the ESP32 Bluedroid BLE stack. It advertises ZARAA with the board's own MAC. Flash it with your existing Arduino setup only if you want the new name and frame acknowledgements. Notification 3 means drawing finished. Notifications 1 and 2 remain zoom in and out. Use this firmware with the new app because the old app interprets 3 as zoom out.
- Use Home or Office to assign a place. Hold the shortcut to change it. Search under Favourites to save a new place. Swipe to delete a favourite. Start a Ride records without a destination. End and save from Navigate.
- Try a nearby destination, compare available routes, start, then check the direction banner and device preview. MapKit uses automobile routes. Check motorcycle access independently. ETA is estimated using remaining distance and the selected route's initial pace. The TFT map can lack side streets if Overpass is unavailable.
- Lock the phone during a test ride and check Live Activities. The system controls visibility and update frequency. Active tracking requests background location. Force-quitting the app interrupts recording. A local draft is attempted every 30 seconds and recovered into Rides on relaunch. Rides are stored in the app container, with no custom cloud sync. Deleting the app may remove them.
- Check GPS loss, reconnect, zoom, all three layouts and ride history. The phone preview shows generated frames. It cannot prove that a frame was physically displayed. Keep the phone stowed during travel.

## Validation scope

The source was syntax parsed on Linux. Apple SDK type checking, signing, Live Activities, GPS, weather and physical BLE/TFT behaviour require the build and device checks above. The optional firmware has not been compiled on a board. This is a development build for personal testing.
