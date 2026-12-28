# AFTERGLOW — SideStore troubleshooting (free Apple Account only)

For installing/refreshing the AFTERGLOW `.ipa` with SideStore on a free
Apple Account. No paid Apple Developer Program is assumed anywhere below.

Work top to bottom, in order, and retry **once** after each numbered
section. Do not skip ahead to reinstalling: most failures are the loopback
VPN, Wi-Fi, a stale pairing file, or Apple's sign-in servers, in that order.

> **Never share your Apple Account email/password, a verification code, a
> token, or a pairing file with anyone helping you** — not in chat, not in a
> screenshot, not in a log you post publicly. Nobody needs them to diagnose
> this. See "If it still fails" at the end for what to collect instead.

---

## ⚠️ START HERE if sign-in says your (correct) credentials are invalid

**Symptom:** SideStore sign-in fails with “Your account information was
entered incorrectly”, `-20970`, `503`, `-22441`, or `-45063`, even though
the same email/password works on Apple's own sites.

**Stop retrying.** Repeated attempts can lock the account. Change one thing,
then try **once**.

### What is known (checked 27 Dec 2026)

- **25 Dec 2026 GrandSlam change — community-verified, fix not yet in
  SideStore at last check.** Multiple GitHub reports say that from
  2026-12-25 Apple's GrandSlam sign-in started rejecting requests that do
  not declare a client-app identity, returning `-20970` *before the password
  is checked* — so the message does not mean your password is wrong.
  The detailed report is on LiveContainer's tracker (built-in SideStore):
  https://github.com/LiveContainer/LiveContainer/issues/1824
  It states the same account signed in fine in iloader 2.4.8 on a computer,
  that switching anisette servers / resetting `adi.pb` / reinstalling did
  **not** fix the built-in SideStore sign-in, and that two SideSign pull
  requests (#13 on 2026-12-26, #15 on 2026-12-27) with on-device testing
  were **still unmerged** at that time. Treat “SideStore is fixed” claims
  as unverified until a SideStore release note says so.
- **iloader 2.4.8 fixed it on the computer.** Its release note is
  “Fixed auth error -20970” (26 Dec 2026), per the report above and
  iloader's own issue tracker:
  https://github.com/nab138/iloader/issues/1619
  So: **update iloader to 2.4.8 or newer first.** If iloader signs in but
  SideStore on the phone does not, that split is itself the diagnosis —
  it points at the phone-side SideStore build, not your account.
- **Practical workaround while SideStore sign-in is broken:** install
  AFTERGLOW directly from the computer with iloader (**Import IPA**, §3
  note). You lose on-phone refresh until SideStore sign-in works again, so
  plan to re-install/re-sign from the computer before day 7. Same free
  limits apply (§9).
- **Update SideStore itself** to 0.7.0-alpha or newer — 0.6.4 and earlier
  have broken sign-in (503) per the project's releases page:
  https://github.com/SideStore/SideStore/releases
  Nightly may contain fixes sooner, but the official docs warn nightly is
  unstable and unsupported; only use it if a release note/issue names your
  exact error, and expect to reinstall over it later.
  https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx

### Anisette sequence (official docs, for 503 / -22441 / -45063)

Anisette data is the “this looks like a Mac signing in” data SideStore gets
from a helper server or generates on-device. Apple changes it often, which
breaks sign-in. The official common-issues page gives this exact order:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx

1. SideStore → **Settings → User Customizations → On-Device Anisette: OFF**
2. **Settings → Anisette Servers →** select **“SideStore (new)”**
3. **Settings → Anisette Servers → Enable Auto Rotation: OFF**
4. **Settings → User Customizations → Anisette Client Config →** scroll
   down, tap **“Remote Server Sync”** (Fetch), then **Save as Overrides**
5. **Settings → User Customizations → Reset adi.pb**, keeping header
   customizations (**keep headers**)
6. Force-close SideStore, reopen it, sign in **once**

If that fails, the docs suggest repeating with a different server —
“SideStore (Windows ADI)”, “jkcoxson”, “jkcoxson (Windows ADI)”, or
“Lill q” — one server per attempt, not rapid-fire retries.

**Honest limit:** this sequence fixes anisette/503-class failures. Per the
-20970 report above, it does **not** fix a SideStore build missing the new
client-identity headers. If you get `-20970` after doing it once, stop and
use the iloader workaround / wait for a fixed SideStore build.

### Client Info `macOS;` → `Mac OS X;` (community workaround, 503)

Community reports (Nov–Dec 2026) isolate one trigger for HTTP 503 at
sign-in: a Client Info string containing `<macOS;…>` is rejected before
credentials are read, while `<Mac OS X;…>` passes. Evidence and a manual
workaround are in:
https://github.com/LiveContainer/LiveContainer/issues/1744

Labelled **unverified community workaround** (not in official SideStore
docs): in **Settings → User Customizations → Anisette Client
Configuration**, after Remote Server Sync / Save as Overrides, edit
**Client Info** so every `<macOS;` becomes `<Mac OS X;` (change nothing
else), save overrides, Reset adi.pb keeping headers, restart SideStore,
sign in once. If your build has no such field, skip this — do not install
random “fix” IPAs/profiles from videos or chat links.

### Credential checks that actually matter

- **Email field exact:** type the full Apple Account email yourself; check
  for a trailing space, autocorrect, or an old pre-filled address. The
  install docs note the account is case-sensitive in iloader.
  https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/install.mdx
- **Regular password, not an app-specific password.** SideStore/AltStore
  sign-in uses your normal Apple Account password and then Apple's
  two-factor flow (code on a trusted device). Only create/use an
  app-specific password if you specifically get error **3003**
  (“An app-specific password is required”).
  https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/error-codes.mdx
- **Date & time automatic** on iPhone (Settings → General → Date & Time →
  Set Automatically) and on the computer. The error-code docs blame wrong
  date/time for expired/invalid auth data (3021, 1100, -20101).
- If Apple says the account is locked/disabled, stop and unlock it through
  Apple directly; no sideloading tool can bypass that.

---

## 1. Prerequisites — check all of these first

Official prerequisites:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/prerequisites.mdx

- [ ] iPhone/iPad/iPod touch **with a passcode**, iOS/iPadOS **15.0 or higher**
- [ ] A computer for the **initial** install (Windows 8+, macOS High Sierra+,
      up-to-date Linux, or a recent un-enrolled Chromebook). You will also
      need it again if SideStore expires or the pairing file dies.
- [ ] A free Apple Account (Apple ID). It does not have to be the account
      signed into the phone, but use the **same one** in iloader and in
      SideStore.
- [ ] **Wi-Fi** — mobile data alone is not suitable, per the docs.
- [ ] A USB cable that carries data (not charge-only), phone unlocked.
- [ ] Free storage on the phone: leave several GB free. Error **512**
      (“Failed to write to disk”) means make space and retry.
- [ ] Date & time set automatically (phone and computer).
- [ ] Other VPNs and DNS/ad-blockers **off** for setup and every refresh
      (see §5). iOS runs one VPN at a time; SideStore's loopback VPN must
      be the one that's on.

Computer software, per the prerequisites page:

- **Windows:** iTunes (docs recommend the direct-from-Apple build; Apple
  Devices app is the fallback), then iloader (`.msi` recommended).
  32-bit Windows and Windows 10 on Arm are not supported.
- **macOS:** iloader.
- **Linux:** `usbmuxd`, then iloader for your distro/architecture.

Download iloader/SideStore only via the official docs/GitHub links above —
not from “sidestore download” lookalike sites.

## 2. Loopback VPN: LocalDevVPN if you have it, else WireGuard

SideStore talks to the phone's own developer services through an on-device
(loopback) VPN. It must be **connected every time** you install, update, or
refresh an app. It does not route your traffic to a remote server.

Current official docs have changed here, so follow whichever applies:

- **You already have LocalDevVPN (or StosVPN) installed:** open it, tap
  **Connect**, allow the VPN configuration if iOS asks, and skip the
  WireGuard setup. The install guide explicitly says existing
  LocalDevVPN/StosVPN users connect that instead.
  https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/install.mdx
- **You don't have it:** current prerequisites use **WireGuard**:
  install WireGuard from the App Store, download the `SideStore.conf`
  config linked from the prerequisites page, in WireGuard tap **+ →
  Create from file or archive**, choose `SideStore.conf`, **Allow** the
  VPN configuration, and toggle the SideStore tunnel on. Then, after
  SideStore is installed (§3), in SideStore go to **Settings → User
  Customizations**, enable **“EMProxy (WireGuard) Server”**, tap
  **Restart Now**, and reopen SideStore.
  https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/prerequisites.mdx

Do not run LocalDevVPN and WireGuard (or any other VPN) at the same time.

## 3. Initial install with iloader (computer, one time)

Official install guide:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/install.mdx

On the computer:

1. Update iloader first (**2.4.8+**, see the sign-in box at the top).
2. Connect the phone by USB. On the phone, tap **Trust** and enter the
   passcode if prompted.
3. Open iloader and sign in with your Apple Account (case-sensitive).
   If iloader sign-in fails, fix that first — update iloader, reset its
   anisette state in its settings, turn off computer VPN/proxy, retry once.
4. Select your device.
5. Select **Install SideStore (Stable)**. Accept every confirmation.

On the phone:

6. **Trust the developer profile:** Settings → General → **VPN & Device
   Management** → under “Developer App”, tap your Apple Account →
   **Trust [account] → Trust** (newer iOS: **Allow & Restart**, then enter
   passcode). Without this, apps refuse to launch (“Untrusted Developer”,
   error 1011).
7. **Developer Mode (iOS 16+):** Settings → **Privacy & Security** → scroll
   to the bottom → **Developer Mode** on. The phone restarts; confirm after
   restart if asked.
8. Connect to **Wi-Fi**, connect the loopback VPN (§2).
9. Open SideStore; allow **Local Network** access if prompted.
   (WireGuard users: enable EMProxy and restart SideStore, §2.)
10. Sign in with the **same** Apple Account used in iloader.
    Sign-in error? Go to the box at the top — do not keep retrying.
11. **Refresh SideStore itself first:** My Apps → tap the **7 DAYS**
    counter next to SideStore. If asked to revoke/create a signing
    certificate, tap **Yes / Refresh Now**. Success looks like: phone goes
    to the Home Screen with a notification, SideStore reappears within a
    few seconds. Do this before installing AFTERGLOW — if SideStore can't
    refresh itself, nothing else will work either.

> **iloader direct-install note:** iloader can also **Import IPA** and sign
> AFTERGLOW straight from the computer. That is the fallback while
> phone-side SideStore sign-in is broken, and a good test: if iloader
> installs AFTERGLOW fine, the IPA and your account are fine and the
> problem is SideStore-on-phone. It still expires in 7 days on a free
> account.

Support note from the docs: iloader problems go to the idevice Discord;
the SideStore server does not handle iloader issues.

## 4. Installing AFTERGLOW in SideStore

1. Get the AFTERGLOW `.ipa` onto the phone (Files app). Make sure it is
   really a `.ipa`, fully downloaded, not a `.zip` renamed or a partial
   download.
2. Wi-Fi on, loopback VPN connected, other VPN/DNS blockers off.
3. **Close AFTERGLOW if it's already installed and running** (swipe it away
   in the app switcher). Running apps get skipped/fail during refresh.
4. SideStore → **My Apps → +** (top left) → pick the IPA.
5. Wait for it to finish; don't switch apps, lock the phone, or toggle the
   VPN mid-install. Hangs: see §10.
6. Launch AFTERGLOW once. “Untrusted Developer” → §3 step 6.
   “Unable to Verify App” / won't open after ~7 days → it expired; refresh
   (§8), don't delete it (deleting loses its data).

**Invalid IPA (error 1007, “not a standard .ipa”):** re-download the IPA
from the original source, confirm the file size matches, and don't unzip/
re-zip it. If only this IPA fails while SideStore refreshes itself fine,
the IPA/build is the problem, not SideStore — report the IPA filename/
version and error code, not your credentials.
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/error-codes.mdx

## 5. Connection blockers — the boring causes

Before blaming SideStore, in this order (retry once after each):

1. **Wi-Fi actually connected** (not just Wi-Fi toggle on; open a web page).
   Try a different Wi-Fi network if yours has captive portal / AP isolation.
2. **Loopback VPN connected** (LocalDevVPN shows Connected, or WireGuard
   SideStore tunnel on + EMProxy enabled in SideStore).
3. **Every other VPN off** — including “always-on”, work/school, and
   privacy VPNs. Also turn off DNS/ad-blocker apps and Private Relay-style
   filtering temporarily; official docs list DNS-blockers first for AFC /
   no-Wi-Fi-or-VPN failures.
   https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx
4. Restart SideStore (force-close, reopen). Then restart the VPN app
   (disconnect, reconnect).
5. Restart the phone. Reconnect Wi-Fi + loopback VPN, retry.
6. Still failing with connection/AFC errors → replace the pairing file (§6).

## 6. Pairing file — replace it (iloader, then idevice_pair)

The pairing file is how SideStore proves the phone trusts it. It expires
after iOS updates/resets and sometimes at random; when it dies, refresh
fails with errors that look like network problems (1006, 1414, AFC 27,
“No valid pairing file”, “pairing file format is ambiguous”).

### 6a. With iloader (official pairing-file guide)

https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/advanced/pairing-file.mdx

1. Update iloader if it offers an update. Connect phone by USB (most
   reliable), unlock it, tap **Trust** if prompted.
2. In iloader, click **Delete Stored Pairing** (discard the old one — do
   not just re-place the stored file).
3. Click your device in the list; accept **Trust** on the phone.
4. Click **Manage Pairing File**.
5. Click **Place** next to **SideStore** (or Place in All Apps). Wait for
   “Pairing file placed successfully!” in green.
6. On the phone: Wi-Fi + loopback VPN on, open SideStore, refresh
   SideStore itself first (§8).
7. Still erroring: restart phone **and** computer, repeat steps 1–6 once.

### 6b. With idevice_pair (if iloader placement doesn't take)

Official common-issues resolution for “No valid pairing file / ambiguous”:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx

1. SideStore → **Settings → Pairing File Management → Reset Pairing
   Files**, then force-close SideStore.
2. Download/install **idevice_pair** on the computer; connect phone by USB,
   select it, tap **Trust** if prompted.
3. Create the right kind for your iOS version:
   - **iOS < 17.4:** choose **Lockdown** → click **Load**
   - **iOS ≥ 17.4:** choose **Remote Pairing** → click **Create**
     (may ask you to trust the computer)
4. Place it into SideStore from idevice_pair if offered; otherwise relaunch
   SideStore, and when it asks for a pairing file, tap Select and import:
   - Standalone SideStore: `On My iPhone/iPad > SideStore > ALTPairingFile.mobiledevicepairing`
   - LiveContainer+SideStore: `On My iPhone/iPad > LiveContainer > SideStore > Documents > ALTPairingFile.mobiledevicepairing`
5. Restart SideStore again, then refresh SideStore itself first.

Never send your pairing file to anyone; treat it like a key to the phone.

## 7. Error-code quick reference

Official list:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/error-codes.mdx

| Code | Meaning | Do this |
|---|---|---|
| **1004** | Not signed in | SideStore Settings → sign in (same account as iloader). Sign-in rejected? Top box. |
| **1006** | Can't determine device UDID — pairing file corrupted | §6 in full: Reset Pairing File in SideStore, Delete Stored Pairing in iloader, re-pair, Place, refresh SideStore. Docs' later steps: Settings → Connection Config → Device IP `10.7.0.1` (or your VPN config's IP) → Confirm; then try anisette server “Jkcoxson”; then reboot. LiveContainer+SideStore: docs say this path currently needs the Nightly channel. |
| **1007** | Invalid app format | IPA problem — §4. Re-download; don't rename a zip. |
| **1009 / 3013** | 10 App IDs in 7 days reached | §9. Wait for App IDs to expire; they cannot be deleted manually. Check expiry in My Apps → App IDs. |
| **1011** | Denied permission to launch | Trust developer profile (§3 step 6); don't tap Cancel on “SideStore wants to open…”. |
| **1412** | Can't connect to V3 anisette server | Retry once, or switch anisette server (top box sequence). Check Wi-Fi/blockers (§5). |
| **1414** | No Wi-Fi / loopback VPN | Connect Wi-Fi + LocalDevVPN, or WireGuard tunnel + EMProxy enabled. Still failing → replace pairing file (§6). |
| **AFC 4** (`minimuxer 4`) | AFC can't manage files — docs: JIT on unsupported iOS | SideStore JIT is only supported on iOS 17.4–18.6 per docs. AFTERGLOW doesn't need JIT; don't enable it. If you see AFC 4 outside JIT, treat as AFC 27 below and note the exact context when reporting. |
| **AFC 27** (`minimuxer 27`) | AFC can't manage files | Wi-Fi + loopback VPN connected, DNS blockers off, restart SideStore + VPN, then replace pairing file (§6). Docs: on iOS 26.4+, update to SideStore nightly for this error. |
| **3002 / -20101** | Incorrect Apple ID or password | Check email exactness, caps, date/time automatic. But if credentials work on Apple's sites and it started ~25 Dec 2026, see -20970 in the top box before assuming a typo. Docs also suggest a fresh dedicated Apple Account as a last resort. |
| **3003** | App-specific password required | Only then create one at appleid.apple.com and use it. Otherwise use the regular password + 2FA. |
| **3021 / 1100** | Anisette/session expired or invalid | Date/time automatic (phone + computer), anisette sequence (top box), sign in once. |
| **512** | Failed to write to disk | Free up phone storage, retry. |
| **503 / -22441 / -45063** | Login/anisette breakage | Top box anisette sequence; update SideStore (0.6.4 and earlier are broken); `Mac OS X;` community workaround if applicable. |
| **-20970** | “Account information entered incorrectly” | Top box. Since 25 Dec 2026 this can mean the app didn't declare its identity and Apple rejected it before checking the password. Update iloader (2.4.8+); SideStore fix was pending in SideSign PRs at last check. Stop retrying. |

## 8. Refreshing — the weekly routine that keeps AFTERGLOW alive

1. Refresh **before** expiry, ideally with >1 day left. If SideStore itself
   expires, on-phone refresh is impossible and you're back to the computer
   (§3/§11).
2. **Close the apps you're refreshing** (AFTERGLOW included) in the app
   switcher — running apps can be skipped.
3. Wi-Fi on, loopback VPN connected, other VPN/DNS blockers off.
4. SideStore → My Apps → refresh **SideStore itself first** (tap its day
   counter), let it finish and reopen, then refresh AFTERGLOW / Refresh All.
5. Certificate revoke/create prompt → **Yes / Refresh Now**. Note: revoking
   a certificate can stop other apps signed with it until they're refreshed
   too — refresh everything right after.
6. Background refresh is best-effort only (iOS decides when it runs).
   Check the day counters yourself every few days; don't trust it blindly.

## 9. Free-account limits — no tool removes these

These are Apple's free (Personal Team) limits. SideStore, AltStore, and
Sideloadly all live under them; switching tools does not reset them.

- **7-day expiry:** each app's provisioning profile expires 7 days after
  signing/refresh. Expired apps stay installed with data intact but won't
  open until refreshed/re-signed. Don't delete an expired app to “fix” it.
- **3 active sideloaded apps per device** — and **SideStore counts as one**,
  leaving 2 slots (e.g. AFTERGLOW + one more). A 4th app means deactivating/
  removing one first.
- **10 App IDs per 7 days** (errors 1009/3013). App extensions (widgets,
  share extensions, etc.) can each consume an App ID, so one app can use
  several. Deleting an app does **not** free its App IDs early; they expire
  on their own schedule. Check My Apps → App IDs for expiry times and wait.
  Repeated install/delete cycles while troubleshooting burn App IDs — one
  more reason to retry once per change.
- Capabilities tied to paid membership (e.g. some push/iCloud entitlements)
  may simply not work in a free-signed build. That's an AFTERGLOW build/
  entitlement question, not a SideStore fault.

Sideloadly's FAQ states the same free limits (7 days, 3 apps):
https://sideloadly.io/faq.html

## 10. Hangs, stuck installs, clear cache

Official order for “hangs partway through installation”:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx

1. Update SideStore if an update is available; otherwise force-close and
   restart SideStore. Retry once (Wi-Fi + VPN on, target app closed).
2. **Clear Cache** in SideStore settings. Retry once.
3. Change anisette server (top box sequence).
4. Reset `adi.pb` (keep headers), sign out of SideStore, sign back in —
   once.
5. Restart the phone. Reconnect Wi-Fi + VPN. Retry once.
6. Recreate/replace the pairing file (§6).
7. Reinstall SideStore with iloader (§11) — install **over** the existing
   SideStore first; deleting first loses SideStore's data/state.

Also check the unglamorous stuff: storage not full (512), IPA fully
downloaded (§4), phone not in Low Power Mode / not overheating, and don't
lock the phone or leave SideStore during a long install.

“Could not locate signing certificate / context.targetAppBundle is nil”
(per docs): for an IPA-installed app, tap **+** and reinstall the same IPA
over it — do **not** delete the app if you want to keep its data. For
source-installed apps / SideStore itself: long-press → Reinstall → From
Source.

## 11. Clean reinstall (last resort, in this order)

Only after §§5–6 and §10. Back up anything in AFTERGLOW you care about
first if the app offers export — a clean reinstall of SideStore shouldn't
delete AFTERGLOW, but the docs' nuclear option below does delete
SideStore-installed apps.

1. Update iloader (2.4.8+). USB-connect, Trust, sign in.
2. **Install SideStore (Stable) over the existing install.** Re-trust the
   profile / re-check Developer Mode if prompted (§3 steps 6–7).
3. Replace the pairing file (§6a: Delete Stored Pairing → re-pair → Place).
4. Wi-Fi + loopback VPN on → open SideStore → sign in once → refresh
   SideStore itself first (§8) → then refresh/reinstall AFTERGLOW over the
   existing app (keeps data).

If SideStore won't launch at all, official docs' clean-refresh path:
https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx

1. Confirm SideStore was installed through iloader; reinstall it (§3).
2. If still broken: delete SideStore **and all apps installed from it**
   (data loss for those apps — last resort only), reinstall SideStore.
3. Import pairing file and sign in; if prompted to refresh SideStore,
   select **No**.
4. Download `SideStore.ipa` to the phone and import it into SideStore like
   any other IPA (**My Apps → +**) to force a clean refresh of SideStore
   itself.
5. Then install AFTERGLOW fresh.

## 12. Free fallbacks if SideStore stays broken

Same free limits (§9) — these change *where* signing happens, not Apple's
rules. Use the same Apple Account and, where possible, install over the
existing AFTERGLOW (same bundle ID) to keep its data.

- **iloader Import IPA (computer):** simplest fallback, and currently the
  one with the -20970 sign-in fix (2.4.8+). Sign + install AFTERGLOW over
  USB; repeat before day 7. No on-phone refresh.
- **AltStore Classic + AltServer (computer):** install AltStore via
  AltServer on Mac/Windows, trust profile + Developer Mode (§3 steps 6–7),
  then My Apps → **+** → AFTERGLOW IPA. Refresh needs AltServer reachable
  (same Wi-Fi or USB) unless your version/setup offers a remote option.
  AltStore counts toward the 3-app limit; deactivating an app frees a slot
  while keeping its data backed up. Official AltStore FAQ repo:
  https://github.com/altstoreio/faq/blob/HEAD/altstore-world/how-to-install-altstore-macos/README.md
- **Sideloadly (computer, Windows/macOS):** drag the IPA in, sign with the
  free Apple Account, install over USB/Wi-Fi; re-sign before day 7 (its
  daemon can auto-refresh while the computer is on and the phone is
  reachable). Free limits per its FAQ: https://sideloadly.io/faq.html

Warning that applies to all three: if a tool asks you to revoke a
certificate, apps signed with the old certificate stop opening until
refreshed/reinstalled with the new one. Do the refresh of everything
immediately after, and don't bounce between tools repeatedly — that burns
certificates and App IDs (§9).

## 13. If it still fails — collect this (and only this)

Send/report exactly this, with credentials and codes left out:

- Exact error **code and full message text** (screenshot is fine only if it
  shows no email/password/code; otherwise type the message)
- **Step** where it fails (iloader install / SideStore sign-in / refresh
  SideStore / install AFTERGLOW / launch AFTERGLOW)
- **iOS version** (Settings → General → About) and device model
- **SideStore version** (Settings in SideStore) and stable vs nightly
- **iloader version** on the computer, and computer OS
- Loopback VPN used: LocalDevVPN / WireGuard+EMProxy / StosVPN, and whether
  it showed Connected
- Whether iloader sign-in works while SideStore sign-in fails (or vice versa)
- Anisette server selected, On-Device Anisette on/off — only if sign-in error
- AFTERGLOW IPA filename/version and file size — only if install error
- What you already tried from this guide, by section number

**Never include:** Apple Account password, app-specific password,
two-factor codes, tokens, pairing file, or full logs you haven't checked
for identifiers. Anyone asking for those is not helping you.

## Sources

Official SideStore docs (GitHub mirror of the docs site):

- Prerequisites — https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/prerequisites.mdx
- Install — https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/installation/install.mdx
- Pairing file — https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/advanced/pairing-file.mdx
- Common issues — https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/common-issues.mdx
- Error codes — https://github.com/sidestore/sidestore-docs/blob/HEAD/docs/troubleshooting/error-codes.mdx
- SideStore releases — https://github.com/SideStore/SideStore/releases

Current sign-in breakage (community/GitHub reports, labelled as such above):

- -20970 after 2026-12-25, SideSign PRs pending — https://github.com/LiveContainer/LiveContainer/issues/1824
- 503 / `macOS;` Client Info — https://github.com/LiveContainer/LiveContainer/issues/1744
- iloader issue noting the 2.4.8 fix — https://github.com/nab138/iloader/issues/1619

Fallbacks:

- AltStore FAQ (macOS install) — https://github.com/altstoreio/faq/blob/HEAD/altstore-world/how-to-install-altstore-macos/README.md
- Sideloadly FAQ — https://sideloadly.io/faq.html

*Honest limits: SideStore is community software riding on Apple's
developer services. Apple can (and repeatedly does) change sign-in/anisette
behaviour without notice, breaking free sideloading until tools catch up.
This guide reflects official docs and reports checked 27 Dec 2026; menu
names and the “fixed / not fixed” status of -20970 can change with the next
release. When in doubt, trust the current official docs and release notes
over this file, and retry once per change.*
