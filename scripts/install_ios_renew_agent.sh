#!/usr/bin/env bash
# Install (or reinstall) the daily iPhone-renewal LaunchAgent (ADR-381).
#
# ⭐ A script rather than a hand-made plist, for the reason ADR-316 gave about the iPhone release itself:
# *a step that must happen and lives only in prose is a step that gets skipped* — and a plist written by
# hand once is a plist nobody can reproduce after a machine move. This repo has already survived one
# (~/Projects/fpl-assistant → ~/Projects/fpl/fpl-assistant, 24 Nov).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$(pwd -P)"
LABEL="com.tonysheridan.madboots-ios-renew"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
HOUR="${RENEW_HOUR:-9}"

# ⚠️ `/bin/zsh -lc` on purpose, matching the other com.tonysheridan agents: launchd's own PATH is minimal
# and this needs `xcrun`, `flutter` and `terminal-notifier`. A login shell is how the existing agents get
# them, so this fails the same way they would rather than in a new way.
cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/zsh</string>
    <string>-lc</string>
    <string>$REPO/scripts/renew_ios_if_due.sh</string>
  </array>
  <key>StartCalendarInterval</key>
  <dict>
    <key>Hour</key><integer>$HOUR</integer>
    <key>Minute</key><integer>0</integer>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>/tmp/madboots-ios-renew.out</string>
  <key>StandardErrorPath</key><string>/tmp/madboots-ios-renew.err</string>
</dict>
</plist>
PLIST_EOF

launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID" "$PLIST"
echo "  ✅ $LABEL installed — daily at ${HOUR}:00, repo $REPO"
echo "     it acts only when the profile has under \${IOS_PROFILE_MIN_HOURS:-48}h left"
echo "     log: ~/Library/Logs/madboots-ios-renew.log"
