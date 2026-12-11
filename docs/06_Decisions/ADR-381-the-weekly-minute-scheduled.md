# ADR-381 — The weekly minute, scheduled

**Decision ID:** ADR-381
**Date:** 2026-12-11
**Status:** ✅ **Accepted and built.** A LaunchAgent checks **daily** and renews the iPhone's
free-provisioning profile only when it is nearly out, notifying the owner when it cannot.
**From:** the owner — *"can you set up a schedule to refresh my iphone on a weekly basis before the
deadline?"*
**Superseded By / Replaces:** Automates the ritual [ADR-316](./ADR-316-a-release-that-reached-two-platforms.md)
scripted and [ADR-379](./ADR-379-seventeen-minutes.md) made trustworthy. Does **not** replace the
£79/yr TestFlight decision ([ADR-239](./ADR-239-a-phones-localhost-is-the-phone.md)) — it prices it.
**Deciders / Participants:** Tony Sheridan (Owner), Claude Code (Implementation)

---

### 📌 Why this was asked for, in numbers

Seven renewals on seven consecutive Fridays (30 Oct → 11 Dec), every one needing a human at a terminal,
and on **four** of them the app had already gone dark before the owner noticed. ADR-379 made the renewal
*reliable*; it could not make it *rarer*.

---

### 🎯 Daily, not weekly — and the phone decides that

The request said *weekly*. It is built **daily**, because of a constraint rather than a preference:

🔴 **`release_ios.sh` cannot install to a locked phone** (`CoreDeviceError 10003`, 2026-10-30) and cannot
install to one that is off the network. ⭐⭐ **A WEEKLY SLOT THAT CATCHES THE PHONE LOCKED LEAVES THE APP
DARK FOR A WEEK; A DAILY RUN THAT ACTS ONLY WHEN DUE NEEDS JUST ONE OF ITS ATTEMPTS TO LAND.**

So it is not an unattended renewal. It is an **opportunistic renewal with a notification fallback**: when
the certificate is nearly out and the phone cannot be reached, it says so. ⭐ *A scheduled job that cannot
complete its work should tell someone, not log quietly and look healthy.*

With a 48-hour trigger that gives **two days of daily attempts**, each one announcing itself if it fails.

### ⚠️ And "before the deadline" is not what expires

The profile's seven days runs from **whenever the last install happened** — it has no relation to the FPL
deadline, which moves between Saturday 11:00 and midweek 18:30. Acting on *"under 48 h left"* therefore
tracks the thing that actually expires and lands 0–2 days before it does, whatever day that is. ⭐ *A fixed
weekday would have been a proxy for a clock that is not weekly.*

🔴 **One constant, not two.** The trigger is `IOS_PROFILE_MIN_HOURS` — the *same* threshold
`release_ios.sh` purges on. ⚠️ *A second threshold here would drift, and nobody would notice until the app
died on a Saturday.* A test fails if a bare `-lt 48` ever appears alongside it.

---

### 🧩 What was built

| file | job |
|---|---|
| `scripts/renew_ios_if_due.sh` | daily: is it due → is the phone there → renew → log and notify |
| `scripts/install_ios_renew_agent.sh` | writes and bootstraps the LaunchAgent, repo-path-relative |
| `scripts/lib/ios_profile.sh` | gained `paired_iphone_udid` and `install_outcome` |
| `~/Library/Logs/madboots-ios-renew.log` | one timestamped line per run |

⭐ The agent is **installed by a script, not by hand**, for the reason ADR-316 gave about the release
itself: *a step that must happen and lives only in prose is a step that gets skipped* — and a plist written
once by hand cannot be reproduced after a machine move. ⚠️ This repo has already survived one
(`~/Projects/fpl-assistant` → `~/Projects/fpl/fpl-assistant`, 24 Nov), which is why the installer writes
the **current** repo path rather than a remembered one.

It matches the three existing `com.tonysheridan.*` agents, `/bin/zsh -lc` included: launchd's own PATH is
minimal and this needs `xcrun`, `flutter` and `terminal-notifier`, so it fails the same way they would
rather than in a new way.

---

### 🔴 Three things broke on the way, all mine

**1 — The device lookup picked a product name.** `$(NF-3)` on a line reading *"iPhone 17 … iPhone 17 Pro
Max (iPhone18,2) physical"* yields **"Pro"**, and the installer duly reported *"The specified device was
not found. (Name: Pro)"*. ⭐⭐ *A column index into human-formatted output is a guess about how long a
product name is.* ⚠️ Third time a device lookup has been the weak link here (ADR-366, the locked device,
this) — now matched by the **UDID's shape** and moved into the library so a test can feed it synthetic
lines.

**2 — A test that greps for a string is satisfied by the string.** My locked-phone test asserted the word
`"locked"` appeared in the script. A mutant that replaced the *condition* and left the *message* in place
passed it. ⭐ Fixed by extracting `install_outcome`, which can be **driven** rather than read.

**3 — A filter taking credit for another filter's work.** My test claimed to prove simulators were skipped;
deleting the `/physical/` check did not break it, because the shut-down simulator was being excluded by
`available (paired)` all along. Adding an *available* simulator to the fixture exposed that — and then
showed `/physical/` is **genuinely redundant**, since simulator identifiers are UUIDs
(`27F2143F-C5B9-…`) which the shape filter already rejects. ⭐ Kept as cheap insurance and recorded as an
equivalent mutant, not a hole.

---

### 🧪 Definition of Done

**1 — Automated tests.** 7 new in `tests/test_ios_release.py`. **7 deliberate defects, 6 caught:** dashed
UDID pattern removed · the `/iPhone/` filter removed · `locked` no longer classified · success no longer
recognised · threshold hard-coded instead of shared · the unlock notification removed · the agent pointing
at a missing script. ⭐ The seventh (`/physical/` removed) is **equivalent** — see above.

**2 — Manual smoke test.** Three runs, all real: the no-op path (*"nothing to do — 167h left"*); the full
renewal path forced with `IOS_PROFILE_MIN_HOURS=200`, which purged, rebuilt, installed and notified; and a
**launchd-executed** run via `launchctl kickstart`, confirming exit 0, the expected log line and empty
stderr. ⭐ That last one matters: the owner's own notes record a launchd script dying with **exit 126**
under `~/Documents`, so *"it runs in my shell"* is not evidence that launchd can run it.

**3 — Docs.** This ADR, index, PROJECT_STATUS, README counts.

---

### 📊 Consequences

**Good:** the renewal happens without being asked, two days before it matters, and announces itself when it
cannot. The failure mode is a notification rather than a dark app.

**Costs / limits:**
- 🔴 **It cannot renew a phone that is locked or away.** That is the whole reason for the daily cadence and
  the notification, and it is a limit, not a bug: the fallback is still a human unlocking a phone.
- ⚠️ **It needs the Mac awake.** Currently `pmset` shows `sleep 0` (prevented by `caffeinate`), so this
  holds today and would quietly stop holding if that changed — ⭐ *a dependency on another machine's
  settings that nothing here asserts.*
- ⚠️ **It builds and installs a release every renewal** — ~2 minutes of CPU weekly, and it reinstalls the
  app whether or not `mobile/` changed. Acceptable; worth knowing.
- ⚠️ **One more scheduled thing to forget.** The log is the only place it reports success.
- 🔴 **This does not solve the problem, it prices it.** Seven renewals in six weeks is now a scheduled
  weekly build instead of a scheduled weekly interruption. ⭐ *TestFlight remains the fix; this is the
  workaround made cheap enough to live with*, which is an argument for ADR-239 either way.

---

### 🔗 Links

- [ADR-379](./ADR-379-seventeen-minutes.md) — why a renewal is trustworthy at all
- [ADR-316](./ADR-316-a-release-that-reached-two-platforms.md) — the script this schedules
- [ADR-366](./ADR-366-flutter-lost-a-phone-that-was-right-there.md) — the first device-lookup failure
- [ADR-239](./ADR-239-a-phones-localhost-is-the-phone.md) — free provisioning, and the £79/yr it defers
