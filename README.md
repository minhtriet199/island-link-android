# island-link-android

Pixel / Android side of **Island Link**: a light phone ↔ PC link for the Island shell (Hyprland, CachyOS).

<p>
  <img src="docs/screenshots/home.png" width="200" alt="Home screen">
  <img src="docs/screenshots/downloads.png" width="200" alt="Download mode progress">
  <img src="docs/screenshots/remote.png" width="200" alt="Remote">
</p>
<p>
  <img src="docs/screenshots/power.png" width="200" alt="Power controls">
  <img src="docs/screenshots/clipboard.png" width="200" alt="Clipboard">
  <img src="docs/screenshots/alerts.png" width="200" alt="Phone alerts">
</p>

- Phone notifications → Island bubbles on the PC
- Download mode: live progress bar in a notification, what-happens-after buttons, a countdown before the PC shuts down
- Remote: the PC screen live (GPU video), used like a touchscreen: tap, double tap, drag, long press, pinch zoom, two-finger scroll; keyboard; pick which PC screen
- Music, volume, brightness, lock, sleep, restart, shut down
- Clipboard both ways, files with Share → Island Link
- Terminal: one visible kitty on the PC, mirrored here, behind your fingerprint
- Screen: share the phone's screen to the PC and control it from there with live touch (needs Island Link's
  Accessibility switch); the permission is kept between viewings
- App updates sent from the PC, installed after you confirm
- Hotspot: an icon and a Quick Settings tile that open Android's Hotspot & tethering page (Android lets only
  system apps switch tethering on)
- Fitness: kcal / protein / water left today, tap-to-log foods, weight, gym, steps, the week and your eating habits.
  Works offline and syncs with the PC's `fit` tracker on every connect and after every entry

Flutter (Dart) app, with a small native Android part for the always-on pieces. No Google Play Services. Pairs once by QR code with the PC helper:
[island-link-pc](https://github.com/minhtriet199/island-link-pc). Works on the same Wi-Fi, USB tethering or the
phone's hotspot: when the PC's address changes, its knock tells the phone where it is now, no new QR needed.

Status: just started.
