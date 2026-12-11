#!/usr/bin/env bash
# Renew the iPhone's free-provisioning profile, but only when it is nearly out (ADR-381).
#
# ⭐⭐ **Daily, not weekly, and the reason is the phone.** `release_ios.sh` cannot install to a **locked**
# device — `CoreDeviceError 10003`, hit on 2026-10-30 — and it cannot install to one that is not on the
# network at all. A weekly slot that catches the phone locked leaves the app dark for a week; a daily run
# that **acts only when renewal is due** needs just one of its attempts to land.
#
# ⚠️ So this is not an unattended renewal. It is an opportunistic renewal with a **notification fallback**:
# when the certificate is nearly out and the phone cannot be reached, it says so. ⭐ *A scheduled job that
# cannot complete its work should tell someone, not log quietly and look healthy.*
#
# 🔴 It renews a **certificate**, not a release. The profile's seven days has nothing to do with the FPL
# deadline — it runs from whenever the last install happened. Acting on "under 48 h left" therefore tracks
# the thing that actually expires, and lands 0–2 days before it does whatever day of the week that falls on.
#
# Install:  see scripts/install_ios_renew_agent.sh
# Log:      ~/Library/Logs/madboots-ios-renew.log
set -uo pipefail
cd "$(dirname "$0")/.."

LOG="$HOME/Library/Logs/madboots-ios-renew.log"
mkdir -p "$(dirname "$LOG")"
say() { printf '%s  %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >>"$LOG"; }

notify() {   # $1 = title, $2 = body
  if command -v terminal-notifier >/dev/null 2>&1; then
    terminal-notifier -title "$1" -message "$2" -group madboots-ios >/dev/null 2>&1
  else
    osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null 2>&1
  fi
}

. scripts/lib/ios_profile.sh

# ── 1. is anything due? ───────────────────────────────────────────────────────────────────────────
# ⭐ The threshold is `IOS_PROFILE_MIN_HOURS` — the SAME constant `release_ios.sh` purges on. Reusing it
# means the scheduler and the script cannot disagree about what "due" means; a second number here would
# drift and nobody would notice until the app died on a Saturday.
best=""
shopt -s nullglob
for dir in "${IOS_PROFILE_DIRS[@]}"; do
  [ -d "$dir" ] || continue
  for prof in "$dir"/*.mobileprovision; do
    case "$(profile_name "$prof")" in *com.madboots.fpl*) ;; *) continue ;; esac
    exp=$(profile_expiry "$prof"); [ -n "$exp" ] || continue
    left=$(hours_left "$exp") || continue
    if [ -z "$best" ] || [ "$left" -gt "$best" ]; then best="$left"; fi
  done
done

if [ -z "$best" ]; then
  say "no com.madboots.fpl profile cached — treating as due"
  best=-1
elif [ "$best" -ge "$IOS_PROFILE_MIN_HOURS" ]; then
  say "nothing to do — ${best}h left (threshold ${IOS_PROFILE_MIN_HOURS}h)"
  exit 0
fi
say "renewal due — ${best}h left"

# ── 2. is the phone there? ────────────────────────────────────────────────────────────────────────
# ⭐ Discovered, never hard-coded — ADR-316: *a device id in prose is a device id that goes stale the day
# the phone is replaced.* Asks `devicectl`, which ADR-366 established is the honest source.
# ⚠️⚠️ **Matched by the UDID's SHAPE, not by field position.** The first version used `$(NF-3)`, which on
# a line reading *"iPhone 17 … iPhone 17 Pro Max (iPhone18,2) physical"* picks **"Pro"** — and
# `release_ios.sh` dutifully reported *"The specified device was not found. (Name: Pro)"*. ⭐ *A column
# index into human-formatted output is a guess about how long a product name is.* Third time a device
# lookup has been the weak link here (ADR-366, the locked device, this).
device=$(xcrun devicectl list devices 2>/dev/null | paired_iphone_udid)
if [ -z "$device" ]; then
  say "FAILED — no paired iPhone available"
  notify "MADBOOTS: iPhone renewal needed" \
         "Certificate has ${best}h left and the phone is not reachable. Connect it and unlock."
  exit 1
fi

# ── 3. renew ──────────────────────────────────────────────────────────────────────────────────────
out=$(scripts/release_ios.sh "$device" 2>&1)
printf '%s\n' "$out" | sed 's/^/    /' >>"$LOG"
case "$(printf '%s\n' "$out" | install_outcome)" in
  ok)
    until_line=$(printf '%s\n' "$out" | grep -o "stops launching on [^(]*" | head -1)
    say "RENEWED — ${until_line:-ok}"
    notify "MADBOOTS renewed on your iPhone" "${until_line:-Good for another seven days.}"
    exit 0 ;;
  locked)
    # ⚠️ The commonest failure, and one a human fixes in two seconds (ADR-366 / CoreDeviceError 10003).
    say "FAILED — device locked"
    notify "MADBOOTS: unlock your iPhone" \
           "Certificate has ${best}h left. Unlock the phone — this retries tomorrow."
    exit 1 ;;
  *)
    say "FAILED — see the log above"
    notify "MADBOOTS: iPhone renewal failed" \
           "Certificate has ${best}h left. See ~/Library/Logs/madboots-ios-renew.log"
    exit 1 ;;
esac
