# Inkwell

A quick, private picture and comic book viewer for Android, and especially good at `.cbz` comics. It is the Android version of FerroOS's viewer.

## What it does

- Reads `.cbz` comics in place, unpacking each page in memory only
- Remembers your page if you want it to, by a scrambled fingerprint of the comic rather than its name
- Shows PNG, JPEG, WebP, GIF, BMP, HEIF and AVIF, animated ones included
- Browses folders as thumbnails, and swipes through a whole folder
- Makes comics from a folder of pictures
- Crops, blacks out and turns pictures, saving a clean copy with no location or camera details
- Manga mode, pinch zoom and keyboard page turning

## Privacy

Inkwell has no internet permission and uses no libraries. It writes nothing to the phone's log, keeps nothing out of cloud backups, and is hidden from screenshots and recent apps unless you turn that off. It only sees the files and folders you open with it. [docs/DETAILS.md](docs/DETAILS.md) has the full details.

## Install

Download `inkwell-android.apk` from the [latest release](https://github.com/anti-ghostsec/inkwell/releases/latest). It works on Android 8 and newer.

## Build

```bash
cd android
./gradlew testDebugUnitTest assembleRelease
```

Needs the Android SDK (platform 36) and JDK 21.

## License

MIT or Apache-2.0, at your option.
