#!/usr/bin/env bash
# Provisioning-profile arithmetic for release_ios.sh (ADR-379).
#
# ⭐⭐ **Its own file because the release script cannot be run by a test** — it needs a phone. The decision
# that went wrong was pure arithmetic on two timestamps, so it lives where `tests/test_ios_release.py` can
# drive it with synthetic dates. ⚠️ *A rule tested by grepping for its own source text is not tested.*
#
# 🔴 The bug these exist for: on 2026-10-30 the app was reinstalled at 14:35 and stopped launching at
# 14:52. `flutter build ios` had **reused a cached profile created seven days earlier**, so re-signing
# bought seventeen minutes. The script's own docstring promised *"re-running this fixes it in about a
# minute"* — which is only true if the build mints a NEW profile, and it does not.
#
# Pure: no side effects, no `set -e` of its own. Source it and call.

# Where Xcode keeps them. The first is Xcode 15+; the second is the historical location and is still read
# by older toolchains, so both are swept rather than assumed.
IOS_PROFILE_DIRS=(
  "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  "$HOME/Library/MobileDevice/Provisioning Profiles"
)

# How little life makes a cached profile not worth keeping. ⭐ **48 hours, and the direction of the risk
# decides it.** Purging a profile only helps if Apple then issues a new one — so purging one that is still
# *useful* trades a working build for a network round trip that can fail. At under two days the cached
# profile is about to be worthless anyway, so there is nothing left to lose. ⚠️ Deliberately NOT "always
# reissue": that would turn an offline laptop from an inconvenience into a failed release.
IOS_PROFILE_MIN_HOURS="${IOS_PROFILE_MIN_HOURS:-48}"

# ⚠️⚠️⚠️ **The dates are parsed in Python, not by `date`, and that is the second attempt.**
#
# The first version used BSD `date -j -u -f`. It passed the pre-push net on macOS and went **red on CI**,
# which runs Linux, where `-j` does not exist — ⭐⭐ *a net that runs on one platform cannot catch a
# difference between two*, and ADR-359 lists what it misses without listing this.
#
# The obvious patch was "try BSD, fall back to GNU". ⚠️ **I could not verify the GNU branch on this
# machine** — there is no `gdate` here, and a stub that only hides `-j` still falls through to BSD, so the
# fallback tested as broken and would have been pushed on faith. ⭐⭐ *A fallback you cannot exercise is a
# second guess, not a safety net* — and guessing at a platform is exactly what broke it the first time.
#
# ⭐ So: one implementation, on the interpreter this project already requires everywhere. Verifiable here,
# identical on CI, no dialects. Costs ~30 ms a call and is called a handful of times per release.
#
# Degradation is deliberate and already handled: with no `python3` these print nothing, `should_purge`
# refuses to touch anything and `expiry_verdict` says `unknown`.
_PY_EPOCH='import sys,datetime as d;print(int(d.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=d.timezone.utc).timestamp()))'
_PY_PRETTY='import sys,datetime as d;print(d.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%SZ").strftime("%a %d %b, %H:%M UTC"))'

iso_epoch() {   # $1 = 2026-11-06T19:48:46Z  ->  epoch seconds (empty if unparseable)
  python3 -c "$_PY_EPOCH" "$1" 2>/dev/null
}

pretty_date() { # $1 = ISO expiry -> "Fri 06 Nov, 19:48 UTC", or the raw string if it will not parse
  python3 -c "$_PY_PRETTY" "$1" 2>/dev/null || echo "$1"
}

hours_left() {  # $1 = ISO expiry, $2 = optional "now" epoch (for tests)  -> whole hours, may be negative
  local exp now
  exp=$(iso_epoch "$1") || return 1
  [ -n "$exp" ] || return 1
  now="${2:-}"
  [ -n "$now" ] || now=$(python3 -c 'import time;print(int(time.time()))' 2>/dev/null)
  [ -n "$now" ] || return 1
  echo $(( (exp - now) / 3600 ))
}

profile_expiry() {   # $1 = a .mobileprovision (or an app bundle's embedded one) -> ISO expiry
  security cms -D -i "$1" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null
}

profile_name() {     # $1 = a .mobileprovision -> its Name, used to tell ours from other projects'
  security cms -D -i "$1" 2>/dev/null | plutil -extract Name raw - 2>/dev/null
}

should_purge() {     # $1 = ISO expiry, $2 = threshold hours, $3 = optional now epoch. 0 = purge it.
  local left
  left=$(hours_left "$1" "${3:-}") || return 1    # unreadable date → do not touch it
  [ "$left" -lt "$2" ]
}

# ⭐⭐ **The verdict is separated from the wording so the verdict can be tested.** This whole file exists
# because a *message* was wrong — "expires after SEVEN DAYS" on a build with seventeen minutes left — so
# the branch that decides which message to print is the last place to leave untested. Prints one of:
#
#   critical <hours> <iso>   — under a day: the cached-profile bug has recurred, say so loudly
#   ok       <hours> <iso>   — a real week
#   unknown                  — no readable expiry; claim nothing
IOS_PROFILE_ALARM_HOURS="${IOS_PROFILE_ALARM_HOURS:-24}"

expiry_verdict() {   # $1 = ISO expiry (may be empty), $2 = optional now epoch
  local left
  [ -n "${1:-}" ] || { echo "unknown"; return 0; }
  left=$(hours_left "$1" "${2:-}") || { echo "unknown"; return 0; }
  [ -n "$left" ] || { echo "unknown"; return 0; }
  if [ "$left" -lt "$IOS_PROFILE_ALARM_HOURS" ]; then
    echo "critical $left $1"
  else
    echo "ok $left $1"
  fi
}

# ⚠️⚠️ **Matched by the UDID's SHAPE, not by field position** — reads `devicectl list devices` output on
# stdin so a test can feed it synthetic lines (the release script itself needs a phone; this does not).
#
# 🔴 The first version of the caller used `$(NF-3)`, which on a line reading *"iPhone 17 … iPhone 17 Pro
# Max (iPhone18,2) physical"* picks **"Pro"** — and the install failed with *"The specified device was not
# found. (Name: Pro)"*. ⭐ *A column index into human-formatted output is a guess about how long a product
# name is.* Third time a device lookup has been the weak link (ADR-366, the locked device, this).
paired_iphone_udid() {
  awk '
    /available \(paired\)/ && /physical/ && /iPhone/ {
      for (i = 1; i <= NF; i++)
        if ($i ~ /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$/ || $i ~ /^[0-9A-Fa-f]{40}$/) { print $i; exit }
    }'
}

# ⭐⭐ **Why this is a function and not an `if` in the caller.** A test could only grep the caller for the
# word "locked", and a mutant that replaced the *condition* while leaving the *message* in place passed
# every such test. ⚠️ *A test that greps for a string is satisfied by the string, not by the behaviour.*
# Reads `release_ios.sh` output on stdin, prints one of: `ok` · `locked` · `failed`.
install_outcome() {
  local out; out=$(cat)
  if printf '%s\n' "$out" | grep -q "on the phone"; then echo ok; return 0; fi
  if printf '%s\n' "$out" | grep -qi "locked"; then echo locked; return 0; fi
  echo failed
}
