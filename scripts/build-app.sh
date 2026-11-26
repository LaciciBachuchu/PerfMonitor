#!/bin/zsh
# Builds a release PerfMonitor.app next to the package.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product PerfMonitor
WIDGET_BUILD="$PWD/.build/widget"
VERSION=1.7.8
BUILD_NUMBER=29
xcodebuild -project WidgetExtension/PerfMonitorWidget.xcodeproj -target PerfMonitorWidget \
  -configuration Release -quiet CONFIGURATION_BUILD_DIR="$WIDGET_BUILD" OBJROOT="$WIDGET_BUILD/Intermediate" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build
APP="${1:-PerfMonitor.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/PerfMonitor "$APP/Contents/MacOS/PerfMonitor"
# Same binary acts as the CLI / MCP server when invoked as "perfmon".
ln -s PerfMonitor "$APP/Contents/MacOS/perfmon"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>PerfMonitor</string>
  <key>CFBundleDisplayName</key><string>性能监控</string>
  <key>CFBundleIdentifier</key><string>local.perfmonitor</string>
  <key>CFBundleExecutable</key><string>PerfMonitor</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>local.perfmonitor</string>
    <key>CFBundleURLSchemes</key><array><string>perfmonitor</string></array>
  </dict></array>
</dict></plist>
PLIST
mkdir -p "$APP/Contents/PlugIns"
ditto "$WIDGET_BUILD/PerfMonitorWidget.appex" "$APP/Contents/PlugIns/PerfMonitorWidget.appex"
scripts/signing.sh "$APP"
echo "Built ${APP:A}"
