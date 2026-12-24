#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[ -d imgui ] || git clone --depth 1 --branch v1.91.9b https://github.com/ocornut/imgui.git
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang++ -std=c++17 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 -fobjc-arc -dynamiclib -Iimgui -Iimgui/backends Overlay.mm imgui/imgui.cpp imgui/imgui_draw.cpp imgui/imgui_tables.cpp imgui/imgui_widgets.cpp imgui/backends/imgui_impl_metal.mm -framework UIKit -framework CoreGraphics -framework Metal -framework MetalKit -framework QuartzCore -framework Foundation -install_name @rpath/RROOverlay.dylib -o RROOverlay.dylib
file RROOverlay.dylib
