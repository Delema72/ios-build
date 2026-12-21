# RRO ImGui Base
ARM64, iOS 15+, Objective-C++, Metal, Dear ImGui.
Run `bash build.sh` on macOS with Xcode, or use the included GitHub Actions workflow. The dependency is downloaded during build. The output is an unsigned dylib for integration into an authorized iOS application. The RRO button toggles the overlay. FPS measures the overlay rendering loop, not the host game's actual frame rate. No game hooks or game modifications. This source has not been compiled or tested on an iPhone. Compatibility with external IPA signing tools is unverified.
