# Passport and Journal

[English (U.S.) iPhone preview](01-passport-journal.mp4) · 24 seconds · [SHA-256](01-passport-journal.mp4.sha256)

Set the poster to **00:00:01:00** (1.00 s at 30 fps). The Passport map, trip totals and stamps for Japan and Morocco are visible before the scroll.

## Source

Recorded WorldNiche 2.0 (23) at `f4fe5aaec7a2` on December 15, 2026 with `simctl io recordVideo` on an iPhone 17 Pro Max simulator running iOS 27.2. The [travel fixture](../../../../apps/ios/WorldNiche/Services/Social/SocialUITestFixture.swift) supplied Mira, seven visits, notes and two illustrated thumbnails. The postcard stayed in the composer.

Both recordings play at normal speed with pauses trimmed. Short captions include the Apple sign-in requirement. The original instrumental uses synthesized sounds without samples. No live account, device photo library, microphone or third-party media was used.

## Local QA

- Reviewed the map, stamps, timeline, postcard selection, drag to first place and return to Passport, including playback on mute and the poster frame.
- Checked all 720 frames and both audio channels with AVFoundation and FFmpeg against [Apple’s specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/). Reviewed [Apple’s content guidance](https://developer.apple.com/app-store/app-previews/).
- Portrait MP4, 886 × 1920, 30 fps progressive, H.264 High 4.0 at 10.7 Mbps target, AAC-LC stereo at 48 kHz and 256 kbps target.
