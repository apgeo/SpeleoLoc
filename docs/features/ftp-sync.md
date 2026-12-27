# FTP / SFTP sync

[← Back to index](../README.md)

SpeleoLoc can keep a whole team in step through an ordinary FTP or SFTP
folder: each device leaves a snapshot of its database there and
picks up the snapshots the others left. This page covers setting up a
server profile, running a sync, and reading what came of it.

> There is no SpeleoLoc server. Any FTP or SFTP account will do — a
> club NAS, a web host, a machine at home — as long as everyone on the
> team can read **and write** in the same folder.

For archives you carry by hand (a file on a stick, a file sent by
e-mail), see [Manual sync and the change log](sync-and-change-log.md).

## What one run does

1. Connects to the **default** server profile and lists the folder.
2. Downloads every archive it has not seen before, checks it against its
   checksum, and merges it into your database.
3. If — and only if — you have made changes on this device since your
   last upload, builds a fresh snapshot of your whole database and
   uploads it, along with a small checksum file beside it. Changing a
   [place-code or QR code setting](place-code-identifiers.md) counts as a
   change, since those travel with your data; settings that stay on this
   phone, such as the server profiles, do not.

Every archive is a **complete snapshot** of the device that made it, not
a list of recent changes. The receiving device works out what is new
when it merges, so nothing is lost if you skip a few syncs; the price is
that every upload carries the whole dataset again.

## Setting up a server profile

**Settings → FTP / SFTP sync** opens the profile list. On a build you
installed yourself it reads **No FTP profiles yet** until you add one;
press **Add profile**.

Builds handed out for an event or by a club can arrive with the shared
account already set up: a profile is in the list from the very first
start, already marked as the default, and there is nothing to type in —
the sync card in the app menu reads **Sync now** rather than **Configure
FTP to enable sync**. Edit it like any other profile and your changes
stay, password included. Delete it and it comes back, as the default
again, the next time the app starts — and likewise after anything that
replaces the whole database, such as restoring from a backup.

> 📷 [The list of FTP profiles](../screenshots/06-sync-and-sharing.md#ftp-sync-profile-list) — The FTP / SFTP sync settings screen listing the configured server profiles.

| Field | What to put in it |
|---|---|
| **Name** | Required free-form label, e.g. "Team NAS". It shows on the profile row, on the sync card in the app menu, and under the heading on the sync screen. |
| **Protocol** | **FTP** or **SFTP (over SSH)**. FTPS is no longer offered — see [Moving an FTPS profile to SFTP](#moving-an-ftps-profile-to-sftp). |
| **Host** | Required. The server name or address, without a protocol prefix. |
| **Port** | Leave empty to use the protocol's default — 21 for FTP, 22 for SFTP. The box is not filled in for you: the default appears only as grey hint text. A number outside 1–65535 is rejected with **Invalid port**. |
| **Username** | Required. |
| **Password** | Required on a new profile. It is kept in the device's secure keystore, not in the database. On a saved profile the box shows a `********` placeholder with the helper text **Leave blank to keep the current password** — tap it to type a new one, or leave it alone to keep the old one. |
| **Remote folder** | The folder where SpeleoLoc reads and writes archives, for example `/speleo_loc/sync/`. Leave it empty and it falls back to the server root, `/`. Everyone on the team must point at the *same* folder. |
| **Passive mode** | FTP only, on by default. "Recommended when the server is behind NAT" — it is what makes FTP work through home routers and mobile networks. Turn it off only if your server insists on active mode. |
| **Server host key** | SFTP only. The key your server identified itself with, recorded on the first connection, as `ssh-ed25519 SHA256:…` with the address and date it was recorded for. Before the first connection it reads **Not recorded yet**. **Forget host key** drops it, so the next connection records whatever key the server presents. |

The eye button beside the password fetches the stored password and shows
it on screen in clear, so use it only when nobody is looking over your
shoulder.

If the remote folder does not exist yet, SpeleoLoc tries to create it the
first time it connects — including during a connection test. If your
account may not create folders, the connection fails; create the folder
by hand, or point at one that already exists.

### Test connection

**Test connection** is a button inside the add/edit form, not an item in
the profile list's menu. It signs in, lists the remote folder, then
writes a tiny probe file and deletes it again — so it proves you can
**write** there, not merely read. The verdict appears as a green
**Connection successful** or a red **Connection failed** /
**Authentication failed** message at the bottom of the screen. On a
brand-new profile you must type the password before the test will run,
otherwise you get **Password is required**.

On an SFTP profile that has no host key recorded yet, the test first
asks **Trust this server?** and shows the key the server presented, for
example `ssh-ed25519 SHA256:Ok29…sZI`. Compare it with the fingerprint
your server's administrator gives you (on the server,
`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` prints it in the same
form) and press **Trust**. **Cancel** stops the test with **Server key not
trusted; nothing was sent to it** — your password is not sent before the
key is accepted. The same question comes back after you change the
profile's host or port, since that may be a different server.

> 📷 [Editing an FTP profile](../screenshots/06-sync-and-sharing.md#ftp-sync-profile-edit) — Editing an FTP sync profile after a successful connection test.

### The default profile, and the profile menu

There is no "default" switch on the form. From a profile row's ⋮ menu:

- **Use as default** — every sync uses this profile. The default row is
  highlighted in the list.
- **Edit** — same as tapping the row itself.
- **Delete** — asks **Delete profile?** first, then removes the profile
  and its stored password. This cannot be undone.

Your **first** profile becomes the default automatically, and if you
delete the default another profile is promoted in its place. Since every
sync uses the default and there is no picker anywhere, make sure the
right profile is the marked one before you start.

### Moving an FTPS profile to SFTP

Earlier versions also offered **FTPS**. It is gone because the FTP
library the app uses cannot check an FTPS server's certificate, so
anyone on the network path could pose as your server and collect your
password.

A profile saved with FTPS stays in the list, with a warning icon, but it
no longer connects. A sync with it stops at once with **This profile
uses FTPS, which is no longer supported…**, before anything — your
password included — is sent; the red banner has **Open Settings**.
**Test connection** stops the same way with **FTPS is no longer
supported**.

To move the profile, open it. The editor shows the same notice under the
protocol. Then:

1. Choose **SFTP (over SSH)** as the protocol. FTPS cannot be picked
   again once you leave it.
2. Set the port to **22**, or leave it empty for the default. A port
   kept from FTPS, such as 21 or 990, will not work for SFTP.
3. Check the username and password: some servers use a different
   account for SFTP. Ask the server's administrator if unsure.
4. Press **Test connection**. It shows the server's host key and asks
   you to trust it, as on any first SFTP connection — compare it with the
   fingerprint from the administrator.
5. Save. If you save without testing, the next sync records the host key
   without asking and names it in its **Log** tab.

If the server offers no SFTP, ask its administrator to enable it. Plain
**FTP** remains possible, but it sends the password and the whole
database in clear.

## Running a sync

Start a run from any of these:

- the **cloud icon** in the home toolbar (it moves up into the top bar
  when the toolbar is hidden). Beware the plain circular-arrows **sync
  icon** next to it — that one opens
  [Manual sync](sync-and-change-log.md) instead;
- the sync card near the bottom of the app menu, opened with the ⋮
  button at the top right of most screens. Before a profile exists it
  reads **Configure FTP to enable sync** and takes you to the settings;
  once there is a default it reads **Sync now** with the profile name
  underneath and a play button that starts the run *without closing the
  menu*, so the bar and the current file name run in front of you;
- the play button in the top bar of the **FTP sync** screen itself.

What happens then:

1. The run starts **immediately** — there is no confirmation and no
   profile picker — and, unless you started it from the app menu, the
   **FTP sync** screen opens on top of it. If there is no default
   profile, or it has no stored password, the run fails at once. It
   stops to ask only before an archive would delete records on this
   device — see [Deletions are asked about](#deletions-are-asked-about).
2. The header on the **Progress** tab names the current phase:
   **Connecting…**, **Listing remote archives…**, **Downloading
   archive**, **Importing archive**, **Waiting for your answer**,
   **Generating local archive…**, **Uploading archive**,
   **Finalizing…**. Underneath it are the profile name and **Started
   at**.
3. **Overall progress** is a single bar for the whole run, with an
   **Archives: 2 / 5** count once the download queue is known. Under
   **Current file** you get the file's name, **Transferred** so far out
   of its total, **Speed** and **ETA** — all for that one file, not for
   the run. The speed is smoothed over the last few moments, so it
   settles down after a second or two instead of jumping about.
4. When it ends, the header reads **Sync complete**, **Only received,
   changes not sent**, **Sync failed**, **Sync cancelled** or **Sync
   paused**. There is no per-step summary
   here — what the run actually did is on the **Log** tab.

> 📷 [An upload running](../screenshots/06-sync-and-sharing.md#ftp-sync-upload-running) — Archive upload underway, with live Transferred, Speed and ETA readings.

### The three tabs

| Tab | What it shows |
|---|---|
| **Progress** | The phase header, the overall bar and the current file, as above. On a failure, a red banner with the error text. |
| **Log** | A timestamped account of everything the run did, newest first, with blue-grey information lines, orange warnings and red errors, and a badge counting the lines. Runs are separated by a `─── new sync. session ───` divider. The last 200 lines are kept. |
| **Change log** | The local change log — the same view as the **Change log** tab of Manual sync, so you can watch what your device is about to send. |

The **Log** tab is where a sync explains itself: how many new archives
were found, each file downloaded with its size, each checksum verified,
how many rows an import added, changed and skipped, every warning an
import raised — a record it could not take in, a deletion it could not
apply, a file it could not write, up to 20 per archive — and every archive
that was skipped and why. When a run did not do what you expected, look
there first.

> 📷 [The sync log tab](../screenshots/06-sync-and-sharing.md#ftp-sync-log-tab) — The Log tab listing each step of the last FTP sync, newest first.

### The buttons in the top bar

- **Start sync** (play) — shown when no run is under way or paused;
  starts a fresh run with the default profile.
- **Pause sync** / **Resume sync**.
- **Cancel sync** (stop) — ends the run at once, dropping the connection,
  even in the middle of a transfer stuck on a dead link. On a paused run
  it ends that run, and **Start sync** comes back. Anything not yet
  imported is simply picked up next time. On a plain FTP server, a
  download stopped by **Cancel sync** or **Pause sync** may go on
  arriving in the background, using data, until the server ends it: the
  FTP library gives the app no way to close that transfer itself. The
  app is free to use at once all the same.
- **FTP sync settings** (gear) — opens the profile list, for when you
  spot a misconfiguration mid-run.

## What actually travels

### Coming down

Only the **newest** archive from each other device is downloaded. Since
each one is a full snapshot, older archives from the same device are
redundant; the Log tab notes them as *superseded* and they are written
off only once that device's newest archive has been dealt with, so one
corrupt file cannot strand a good older snapshot. If a device's newest
archive is one this device already has — including one it took over with
a **Replace all data** import from that device — its older archives are
written off without being downloaded. Files in the folder that are not
SpeleoLoc archives are ignored entirely. Archives are handled oldest
first.

Each archive's name ends with the identifier of the device that made it,
which is how archives are told apart by device. Earlier versions of the
app wrote only its first 8 characters, which two devices set up within
the same minute can share; current versions write all 32. An old short
name is still matched to its device when exactly one device on the
server has a full identifier starting with it.

Every archive has a companion checksum file beside it. After
downloading, SpeleoLoc recomputes the fingerprint and compares: if they
differ the archive is thrown away instead of imported and the Log tab
says so. This catches both damage in transit and a file that has rotted
on the server.

An archive is **skipped with a warning** — the rest of the run carries on
as normal — when:

- its checksum file is missing or unreadable — nothing is imported
  unchecked; if the same device has an older archive that does have one,
  that one is used instead;
- it fails its checksum, or turns out not to be a readable archive at
  all, such as an upload that was cut off half-way by an older version of
  the app. Such a file is not downloaded again until its size changes.

### Going up

The upload is a **complete snapshot of this device**: every synced table,
the whole change log, and *all* of your documentation files and raster
map images. Nothing can be left out — the **Include documentation files**
and **Include raster map images** switches live on the Manual sync screen
and the data export screen, and apply only to archives you export by
hand there. A large photo or map library therefore makes every upload
large.

The checksum file goes up first. The archive then goes up under a
temporary name ending in `.part` and gets its real name only once the
whole file is on the server, so other devices never pick up a
half-uploaded archive, nor one whose checksum has not arrived yet. If
either upload fails the run ends as **Sync failed** and nothing is
published. A cut-off upload leaves a `.part` file, or a checksum file
with no archive, behind; this device removes its own leftovers on its
next upload.

### When nothing is uploaded

If you have made no changes of your own since your last upload, the
upload half is **skipped** and the run just ends with the downloads done.

Only changes made on *this* device count. Importing a team-mate's
archive does not by itself trigger an upload — that is what stops two
devices bouncing the same data back and forth forever. The decision is
taken before anything is imported, by comparing this device's own
change-log entries against the newest archive it already has on the
server (or, if there is none there, its own record of when it last
uploaded).

### When a phone's clock is wrong

Archive names, and every change you make, carry the date and time of
the phone that made them, and phones in the field often go without
network time. An archive dated more than an hour after this phone's
clock means one of the two clocks is or was wrong. The Log tab and the
orange banner say so — check the date and time in the phone's settings.
Such an archive is still imported, but it never counts as its device's
newest, so it cannot hide that device's later, correctly dated archives.

If this phone uploaded while its clock ran ahead, its next sync notices
its own archive dated after its clock, uploads a correctly dated one even
without new changes, and removes the old one, so the other devices keep
receiving its uploads. Changes made while the clock ran ahead are
uploaded once; the Log tab and the banner count them. A phone that
receives such a change takes it as dated at most a day after its own
clock, and its Log tab says so, so the change wins over edits made
elsewhere for a day at most. On the phone that made them, the changes win
until their date has passed; correct those records there by hand if
needed.

## How a run ends

A successful run's header reads **Sync complete**. When the run kept your
changes back because of
[protected caves](#protected-caves-are-asked-about), it reads **Only
received, changes not sent** instead, in orange.
The last line of the **Log** tab is more precise, and says one of:

- *already in sync, no transfer needed* — nothing new on the server and
  nothing new of yours to send;
- *downloaded N archive(s); no upload needed* — you took in other
  people's work but had none of your own to publish;
- *Sync complete* on its own — both halves ran: you imported what was
  new and published your own snapshot.

That last distinction matters when you want to be sure your work has
actually reached the server. When imports raised warnings, the line ends
with their number, for example *(3 import warning(s), listed above)*;
the warnings themselves are the orange lines above it. Some are routine —
a user matched by name to one you already have — so they do not turn the
banner orange.

A run that skipped unreadable archives still ends as **Sync complete**,
with an orange banner listing them.

A run that hit trouble ends as **Sync failed** with a red banner naming
the first problem — even if most of it succeeded. One archive that
failed to download or failed to import does not stop the rest, and does
not stop your own upload. So a red result does
not mean nothing worked: read the Log tab to see what did. Everything
that failed is deliberately left unmarked, so running the sync again
retries it — a failed download on the very next sync. An archive whose
**import** failed is different: the cause is usually in the data, and
downloading the whole archive again on every sync would not change it.
It is left alone for the next 4 syncs and tried again on the 5th, or as
soon as it changes on the server or the app is updated. Meanwhile each
sync names it in an orange line in the Log tab and in the orange banner.

An archive whose files could not be written on this device — the phone's
storage is full, for instance — also counts as failed. Its records are
imported, but the photos and maps they point to are missing, so it is
imported again on the next sync; files that did arrive are not written a
second time. Free some space and sync again. If its files fail again on
the next sync, the cause is one another sync does not change — a file
name too long for this phone, say — so from then on it waits like an
archive whose import failed: left alone for the next 4 syncs, and named
in an orange line in the Log tab meanwhile.

For a connection or sign-in failure, a changed SFTP host key or an FTPS
profile, the red banner also carries an **Open Settings** button that
jumps straight to the profile list.

> 📷 [A completed sync run](../screenshots/06-sync-and-sharing.md#ftp-sync-complete) — The Progress tab after a successful FTP sync run.

## Pausing, resuming, and what does not survive

**Resume sync** restarts the run **from the beginning**: it reconnects,
lists the server again and re-downloads whatever it had already fetched
before you paused. The app says as much on the paused screen — *"Resume
to restart the current step from the beginning."* Nothing is damaged by
that (importing the same archive twice is harmless), but you pay for the
transfer twice, so on a slow link it is usually better to let a run
finish than to pause it.

The progress display and the sync log live only as long as the app is
running. Close or kill the app and the screen comes back at **Idle** with
an empty Log tab, and a paused run cannot be resumed — start a new one.
Interrupting a sync will not corrupt your database: an archive that was
not fully downloaded and imported is left unmarked, so the next run
collects it.

## Conflicts are resolved silently

FTP sync always merges with **last writer wins** and never asks, whatever
you picked on the Manual sync screen. That automatic/manual choice applies
only to archives you import by hand there, and it resets to automatic
every time you open the screen.

If you need to see what an incoming change overwrote, look at the
[change log](sync-and-change-log.md#change-log), or exchange the archive
by hand and import it on the Manual sync screen with manual conflict
resolution turned on.

The one thing a run leaves to you is a record another phone created under
a name a different record of yours already has — cave area "Hall" added to
the same cave on both phones. It is neither overwritten nor dropped: it is
held, with whatever hangs on it, and everything else is merged. The run
carries on, and the Log tab adds an orange line, *N record(s) from other
devices wait for a decision*. Decide on **Manual sync → Archive sync → Needs
a decision**; see [When a record here already has the
name](sync-and-change-log.md#when-a-record-here-already-has-the-name).

## Deletions are asked about

An archive carries what other devices deleted as well as what they added
and edited, and importing it deletes those records here too. A deletion
made by mistake on one phone would otherwise vanish from every phone at
the next one-tap sync, with nothing to bring it back.

So before importing an archive that would delete records on this device,
the run stops with **Waiting for your answer**. The **Progress** tab shows
**Delete records on this device?**, the archive's name and what it would
do — how many records it deletes, adds and changes — and the sync card in
the app menu reads *N records would be deleted — tap to decide*.
Nothing from that archive has been imported yet.

- **Delete and import** imports the archive with its deletions, and the
  run goes on.
- **Keep my records** imports nothing from that archive and goes on with
  the others. The archive is named in the orange banner at the end, and
  the next sync downloads it and asks again. That device's later archives
  carry the same deletions, so nothing else from it arrives either until
  you let them through: settle the deletion with the team-mate.
- **Cancel sync** or **Pause sync** stop the run; the next one asks again.
- Leaving the sync screen without answering, or putting the app in the
  background, counts as **Keep my records**: nothing is deleted, the run
  finishes, and the next sync asks again. A run that reaches such an
  archive while the app is in the background does not ask at all and
  leaves it aside the same way. A question waiting for nobody would keep
  the run open, and with it hold off a restore and every later sync.

The question is the same on the Manual sync screen, so an archive is never
imported with its deletions on one route without asking while the other
asks. If you are unsure, check with the team-mate first: you can look at
what was deleted in the [change log](sync-and-change-log.md#change-log)
once you have let it through, but not get the records back from there.

## Protected caves are asked about

A sync sends everything on the phone, and anyone who can read the folder
can read it. When a club server has marked caves on this phone as
[protected](silexgis-sync.md#protected-caves), the app asks once per
server before it sends them: when you save the profile, or when a sync
first meets one.

- **Send anyway**: this sync and the next ones send as usual.
- **Only receive**: archives of the others still come in, but nothing is
  sent from this phone while it holds protected caves. Your other changes
  wait too, as an archive always holds the whole database. Archives this
  phone sent earlier stay on the server; the app does not remove them.

A sync that waits shows the question on the progress page. If you leave
the page or the app, nothing is sent, the run finishes, and the next one
asks again.

After an update it may
[not yet be known](silexgis-sync.md#when-it-is-not-yet-known-which-caves-are-protected)
which caves are protected. Each sync then asks before it sends, with **Send
anyway** and **Not now**, and the answer is for that sync only. A sync with
the club server ends this.

The answer belongs to that server and folder, and to this phone. It is
shown under the profile in **FTP / SFTP sync**, where **Change** lets
you choose again. Pointing the profile at another server or folder asks
anew.

## Housekeeping on the server

SpeleoLoc never deletes another device's files, nor any finished archive,
from the remote folder — only the leftovers of its own cut-off uploads,
and its own archives dated after a new upload of its own, which a wrong
clock produced (see [When a phone's clock is
wrong](#when-a-phones-clock-is-wrong)).
Every sync that uploads adds one archive plus one small checksum file, so
the folder grows steadily — one pair per device per upload.

Tidying up is yours to do, and it is safe: delete old archives (and their
matching checksum files) from the folder, keeping the newest one from
each device. The app also remembers the names of the archives it has
already handled — the most recent 500 — so it does not fetch them twice.

## Security

- Prefer **SFTP (over SSH)**. Plain **FTP** is there for old servers, but it sends your username, your password
  and your entire caving database across the network in clear.
- SFTP uses **password authentication only**; key files are not
  supported yet.
- SFTP checks the server's identity. The first connection of a profile
  records the server's host key — after asking you when it happens in
  **Test connection**, silently when it happens during a sync, with an
  orange line in the sync's **Log** tab naming the key. Every later
  connection must present the same key, otherwise it stops before your
  password is sent. The recorded key stays on this device only: it is
  not in the database, in sync archives or in exports.
- FTPS is no longer supported: the library the app uses cannot check
  the server's certificate. An FTPS profile from an earlier version
  sends nothing; see [Moving an FTPS profile to
  SFTP](#moving-an-ftps-profile-to-sftp).
- Passwords go into the device's secure keystore, not the database, and
  are never written into a sync archive.
- Data archives exported from the data export screen **never contain**
  FTP passwords in a normal build — there is no switch for it. (An
  "Include FTP account passwords" option exists only in special test
  builds.)

## Troubleshooting

- **Authentication failed** — check the username and password; for SFTP
  make sure the server allows password logins. Remember that on a saved
  profile the password box only shows a placeholder: the eye button
  reveals what is actually stored.
- **Server host key changed** — the SFTP server presented a different
  key from the one recorded for this profile. The message names both.
  Either someone is posing as the server, or the server really got a new
  key (reinstalled, moved to a new machine). Ask its administrator; only
  when they confirm the new key, open the profile and press **Forget host
  key**, then **Test connection** to record the new one.
- **The connection to the server was lost** — nothing came from the
  server for 60 seconds during a step (30 seconds to set up an SFTP
  connection), so the run gave up instead of waiting for ever. It is
  usually a weak or dropped mobile signal: sync again once the network is
  back. Archives imported before the loss stay imported and are not
  downloaded again. If it happens on every try, check the server address
  and port in the profile. **Test connection** gives up the same way, with
  **The server stopped answering**.
- **FTPS is no longer supported** — the profile was saved with FTPS by an
  earlier version. Nothing was sent to the server. Open it and switch it
  to SFTP, as in [Moving an FTPS profile to
  SFTP](#moving-an-ftps-profile-to-sftp).
- **Cannot list or write the remote folder** — wrong folder, or an
  account with no write permission there. SpeleoLoc must list, download
  *and* upload in that folder, so **Test connection** fails if its probe
  file cannot be written, even when listing works.
- **The failure banner shows a short code instead of a sentence** —
  `no_default_profile` means no profile is marked as default, and
  `no_password_stored` means the default profile has no password saved.
  Both are fixed in **Settings → FTP / SFTP sync**.
- **An archive was skipped over its app version** — the Log tab says
  which way round it is. From a *newer* version of SpeleoLoc: the
  message names the version you need, and once this device is updated
  the archive imports itself on the next sync. Until then it is
  downloaded only once: later syncs leave it on the server, and say so in
  the Log tab and the orange banner. From an *older* version:
  it is skipped for good on this device, and the only cure is to update
  the app that produced it and let that device sync again. Either way
  the rest of the run carries on.
- **Checksum mismatch** or **not a readable sync archive** — the archive
  is corrupt on the server, was damaged in transit, or is an upload that
  never finished. It is skipped with an orange warning and not downloaded
  again until it changes. Ask that device to sync again — its next
  archive replaces it — and delete the bad file from the folder.
- **No .sha256 checksum file** — the archive's companion file is missing,
  so it is skipped with an orange warning on every sync until it appears
  or the file is removed. Ask that device to sync again, and delete the
  archive from the folder.
- **Slow syncs** — there is nothing to switch off: a run always sends
  every documentation file and raster map. Sync over a good connection
  when you can, and clear old archives out of the remote folder from
  time to time.
- **`ftp_no_device_uuid`** — this device has no identifier of its own.
  Very rare, since the app gives itself one automatically. Downloads still
  work; only the upload is blocked.

## See also

- [Manual sync and the change log](sync-and-change-log.md)
- [Sharing data between teams](../workflows/sharing-data.md)
- [Database export, import and backup](database-export-import.md)
- [Users](users.md)
- [Settings](settings.md)
- [Home screen](home-screen.md)
