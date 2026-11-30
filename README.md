# 实况导入 / LivePairImporter

A minimal iOS 17+ app that imports an existing JPEG/HEIC + MOV/MP4 Live Photo pair into Photos. Files must already contain matching Live Photo metadata. No third-party dependencies, networking, recompression, frame extraction, or metadata rewriting.

1. Unzip a Live Photo pair in Files. Choose the matching image and movie (may select separately).
2. Validate using Apple's `PHLivePhoto.request` and long-press the native preview.
3. Tap Save, grant add-only Photos permission, and verify LIVE in Photos.

Cloud workflow builds simulator + arm64 device targets and creates an unsigned IPA. A successful build is not a guarantee of bug-free operation or successful import on a particular iPhone. The IPA requires a supported signing/sideloading method.

The `.photo` + `.pairedVideo` import pattern follows Apple's PhotoKit API and the small MIT-licensed reference [niw/photo_importer](https://github.com/niw/photo_importer). `LICENSE.reference` includes that project's license. All implementation code here was prepared for this specific pair-import workflow; no media or account credentials are included.
