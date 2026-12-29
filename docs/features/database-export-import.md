# Database export, import and backup

[← Back to index](../README.md)

Everything the app knows — caves, places, maps, trips, document records —
lives in one database file, with the document and map images beside it.
This page covers the screens that copy that whole set off the device and
put it back: **Settings → Data Export / Import** and
**Settings → Database**.

Labels below are the English ones. The app starts in Romanian; English is
chosen in **Settings → General → App language**.

## Which route to use

The app has two quite different ways of moving data, and they are not
interchangeable.

| | **Data Export / Import** | **Manual sync** |
|---|---|---|
| Archive contains | a copy of the whole database, plus media | one line per record, plus the change history |
| Rebuilding a device from scratch | yes — **Replace all data** | no |
| Routine team exchange | clumsy — prompts on every clash | yes — newest edit wins, no prompts |
| Deletions made elsewhere | never applied | replayed on your device |
| Covers beacons, users, templates | only on **Replace all data** | yes |

Use **Data Export / Import** for backups, for moving to a new phone, and
for handing a complete dataset to someone starting from nothing. Use
[Manual sync and the change log](sync-and-change-log.md) for the
back-and-forth between trips, and [FTP sync](ftp-sync.md) when a server
does that exchange for you.

## What travels and what does not

Almost everything can be packaged and exchanged, but there are three
exceptions worth knowing before you rely on an archive as a backup.

- **Photos attached to BLE tags** (taken in tag management, see
  [BLE beacons](ble-beacons.md)) are kept as ordinary image files beside
  the database and are put into *no* archive at all. They stay on the
  device that took them.
- **Ruuvi sensor history** downloaded from a tag sits inside the database
  file, so it survives a **Replace all data** import or a raw database
  restore, but **Merge with existing data** and manual sync both ignore
  it. To hand it to someone, use **Export CSV** on the history screen —
  see [Ruuvi sensors](ruuvi-sensors.md).
- **Tag registrations** — which tag is fixed at which place — travel with
  the database file, so they arrive with either import mode and with
  manual sync.

## Exporting

### An archive (database plus media)

**Settings → Data Export / Import → Export Archive**. The app builds a
single zip named for the moment you made it, for example
`speleo_loc_2026-09-01_14-32-07.zip`. On Android it then opens your
device's save dialog with that name already filled in, and you say where
the file goes — if you cancel there, nothing is saved. On iOS and desktop
you choose the destination folder first instead. Inside the zip are the
database, the media you asked for, and a small manifest describing the
export. Files larger than 32 MB go in uncompressed: they are videos,
photos and scans whose formats are compressed already, and leaving them
as they are keeps the app responsive and its memory low however large the
export grows.

Under **Export Settings**, three switches control what goes in; a fourth
appears only in special builds. The first two are on when you open the
screen.

| Switch | Effect |
|---|---|
| **Include documentation files** | Adds the photos, sketches and PDFs attached to caves and places. |
| **Include raster map images** | Adds the scanned map images behind your raster maps. |
| **Diff export (only new files)** | Trims the media to what is new since your last full export — see below. |
| **Include FTP account passwords** | Special builds only — see the warning below. |

Above the switches you choose between **All caves**, which is the whole
database and what this section describes, and **Selected caves** — see
[Exporting selected caves](#exporting-selected-caves). On Android the app never asks for a storage permission — it builds the
archive privately and then opens the system save dialog, where you choose
the destination and the dialog grants the write itself.

#### What a diff export really is

**Diff export (only new files)** does *not* make a smaller database. The
database always goes out in full. The switch only affects the attached
media, and it bundles just the documentation files and raster-map images
**added** since your last *full* export.

Two consequences bite people:

- Replacing an image in place does not make it a "new file". A re-scanned
  map that reuses the old file name is not in the diff.
- A diff export does not move the baseline. Your next diff is still
  measured from the same full export, not from the diff you just made.

A full export becomes the baseline only once it is saved where you chose:
cancel the save dialog, or let the save fail, and the baseline stays where
it was. The baseline is the moment the export *started*, so a file added
while a long export was running goes into the next diff.

So a diff is a convenience for topping up a team-mate who already has last
month's full archive. It is not a backup.

#### The FTP password switch

**Include FTP account passwords** is not present on a normal install — it
appears only in special test builds, and ordinary builds refuse to write
passwords into an archive even so. Where it does appear and is switched
on, the archive carries your server logins in readable form, and importing
it on another special test build installs them into that device's saved
[FTP profiles](ftp-sync.md) without asking, on **both** Replace and Merge
imports. Never pass such an archive to anyone. An ordinary build ignores
the logins in such an archive and imports the rest.

The same rule applies in reverse: only import archives from people you
would trust with your own server login.

### Exporting selected caves

To hand one cave, or a few, to another club, choose **Selected caves** at
the top of **Export Settings**, tap **No cave chosen yet**, tick the caves
in the list (the search box looks in cave and surface area names) and press
**Done**. The page then names the caves about to leave your phone. Until
you choose one, **Export Archive** stays switched off. The two media
switches work as usual; the diff export and the FTP password switch do not
apply and disappear.

The file is named like any other archive with `_selected` at the end, for
example `speleo_loc_2026-12-28_14-32-07_selected.zip`.

What goes in, for each cave you chose:

- the cave, the surface area it lies in, its areas, places with their codes,
  and BLE tag registrations,
- its raster maps with the points on them,
- its trips with their points,
- the documents attached to any of these, 3D models included, with the
  stations linked to places and the choice of default model,
- the users named as authors of those records, and no other user,
- the club server's mark on what is
  [protected](#when-protected-caves-are-in-it) among them, so the phone that
  opens the archive warns too.

What stays on your phone:

- everything of every other cave,
- a **trip that also recorded a place of a cave you did not choose** — the
  whole trip, because its log names that place,
- a **document that is also attached to a cave you did not choose**, or to
  a place, area or trip of one,
- documents attached to nothing, trip report templates, settings, FTP and
  club-server profiles and passwords, Ruuvi sensor history,
- the change history, deletions included,
- pictures the club server gave you without their location or in a reduced
  size.

When trips or documents stayed out because they concern another cave too,
the app says how many once the archive is saved. Add the other cave to the
selection if you want them in.

The app cannot read text for you: a description, a trip log, a note, a photo
or a PDF of a chosen cave goes in as it is, even when it mentions another
cave. Read them first if that matters.

An export of selected caves is not a backup, and does not move the baseline
of the diff export.

### A raw database copy

**Settings → Database → Export database**. Writes a copy of the database
named with the date and time, such as
`speleo_loc_export_2026-11-28_09-05-07.sqlite` — on Android and desktop
your device's save dialog opens with that name filled in and you choose
where it goes; on iOS you pick the folder. Each export gets a name of its
own, so an earlier copy in the same folder is kept.

It is small and fast, but it contains **no** documentation files and **no**
raster map images. Restoring it on a device that does not already hold
those files leaves every photo and map showing as missing. Use it for
quick snapshots you intend to restore on the **same device**.

### Smaller, focused exports

Several screens export one thing rather than everything:

- **Generate QR codes for caves** produces a PDF, or a zip of images —
  see [QR codes](qr-codes.md).
- A trip's **Export report** produces a single report file — see
  [Trip reports](trip-reports.md).
- Ruuvi history has its own **Export CSV** — see
  [Ruuvi sensors](ruuvi-sensors.md).

### When protected caves are in it

A club server (SilexGIS) can mark a cave as protected: its exact location
is not for everyone. When one of the exports below holds such a cave, the
app says how many there are before you choose where to save, and **Show the
names** lists them. **Export anyway** goes on; **Cancel** saves nothing.
Nothing is taken out or blurred: what you do with the file is up to you.

These exports ask when a protected cave is in them:

- the archive, the raw database copy and the sync archive. They always hold
  the whole database, so they ask about every protected cave on the phone.
  An archive of [selected caves](#exporting-selected-caves) asks only about
  those;
- GPX and KML files;
- trip reports and trip maps;
- QR sheets and images;
- a copy of a document linked to the cave, to an area or place in it, or to
  a trip there. A document that shows the cave but is not linked to it does
  not ask.

The app goes by the marks it got from the club server. It cannot ask about
a cave the server
[never told it about](silexgis-sync.md#what-the-app-does-not-warn-about).

After an update an export may also say that it is not yet known which caves
are protected. See
[When it is not yet known](silexgis-sync.md#when-it-is-not-yet-known-which-caves-are-protected).

Other exports do not ask. The Ruuvi sensor CSV names no cave. The copy
offered [when the app cannot start](#when-the-app-cannot-start) cannot
look inside the database. See
[Protected caves](silexgis-sync.md#protected-caves) for where the mark
comes from.

## Importing an archive

**Settings → Data Export / Import → Import Archive**, then pick the zip.
There is one button for both modes; the app asks which you want *after*
you have chosen the file.

The **Import Mode** dialog offers:

- **Replace all data** — "Replaces the current database and all files.
  Application will restart."
- **Merge with existing data** — "Merges imported data with existing data.
  You can resolve conflicts."

That question is only asked when your device already holds at least one
cave. On a device with no caves, the archive is imported in **Replace all
data** mode without offering the choice.

### An archive of selected caves

When the archive holds [selected caves](#exporting-selected-caves) only, the
app says so, and how many, instead of asking for a mode. It can only be
**merged** — on a phone with no caves too — because replacing your data with
it would delete all your other caves. The merge follows the rules
[below](#merge-with-existing-data), and since the archive carries no
deletions, nothing on your phone is deleted.

The other phone needs an app version that knows such archives. An older one
answers **Import failed** and changes nothing.

### Replace all data

One confirmation, then the archive's database takes the place of yours and
its media files overwrite anything of the same name. The app restarts. The
confirmation has an **Export a copy first** button, which exports a full
archive of what is on the device now (ignoring the "changes only" switch
and the choice of caves)
and then returns to the question.

**This is destructive and there is no undo.** Everything currently on the
device is gone. Export an archive first if you are not certain.

The archive's database is checked before anything is replaced. One that
is not a SpeleoLoc database, is damaged, or was saved by a newer version
of the app (update the app first) is refused, and nothing on the device
changes. If the import fails after that, your previous database is put
back; media files the archive had already copied over yours stay as
copied. A replace is not possible while an FTP or SilexGIS sync is in
progress.

Your device keeps its own identity through a replace — it does not start
pretending to be the device that made the archive, which is what stops
sync from getting confused afterwards. Its [beacon detection](ble-beacons.md)
settings stay as they were too, so an archive never switches detection on.

It also keeps its own [FTP server profiles](ftp-sync.md) and its choice of
default profile; the archive's are not taken over. Saved passwords stay in
each device's secure keystore, so a profile list from another device could
otherwise send your password to a server it names.

The exception is a device with **no** FTP profiles yet, such as a new
phone: it takes the archive's profiles and default profile, so you need not
type the servers in again. Passwords never come with them — open each
profile and enter its password before the first sync. Any password or SFTP
server key the device still had saved under one of those profiles is
forgotten first, so an SFTP profile asks you to confirm its server's key
again on the first connection. The sample dataset never brings FTP
profiles.

[SilexGIS servers](silexgis-sync.md) come from the archive, but a sign-in
stays only for a server the archive names at the same address. If a server
this device was signed in to is missing from the archive, or points somewhere
else there, you sign in to it again.

### Merge with existing data

A merge works exactly like importing a [manual sync](sync-and-change-log.md)
archive: the same rules decide what is added, what is updated and what is
deleted. Records are matched by the hidden identity each one is given when
it is created, not by name — so a cave that came to you from a team-mate
earlier is recognised as the same cave, while two caves created separately
on two phones stay two caves, even with the same title.

- A record you do not have is **added**.
- A record you both have, with the same contents, is left alone.
- A record you both have whose contents differ stops the import with a
  **Conflict in …** dialog: the fields that differ, when each side last
  changed the record, and a side-by-side **Local** / **Incoming** table.

| Button | What it does |
|---|---|
| **Keep local** | Keep the record you already have. |
| **Use incoming** | Replace it with the incoming one. |
| **Keep all local** | Keep yours for every remaining conflict in this import. |
| **Use all incoming** | Take the incoming one for every remaining conflict. |
| **Cancel import** | Stop and undo the whole import — see below. |

**Keep all local** and **Use all incoming** apply to every remaining
conflict in the whole import, across all record types. Closing the dialog
without choosing keeps your record.

A new record whose name a *different* record of yours already has — the
same place title in the same cave, created separately on two phones — is
neither added nor lost: it is held, with whatever hangs on it, until you
decide on **Manual sync → Archive sync → Needs a decision** (see [When a
record here already has the
name](sync-and-change-log.md#when-a-record-here-already-has-the-name)).
The rest of the archive is merged.

#### A merge also deletes

The archive carries what the other device deleted, and a merge replays
those deletions: a cave your team-mate removed is removed from your
device too, unless you changed it, or added something to it, after they
deleted it. Nothing prompts for this. If you are unsure about an archive,
export your own data first.

#### What a merge brings across

Everything [manual sync](sync-and-change-log.md) carries: caves, areas and
places, BLE tag registrations, raster maps and map points, documentation
files and their links, trips and trip points, users, trip report
templates, the shared settings and the change history.

Left behind:

- **Ruuvi sensor history**,
- device-local settings such as which cave you had open, your FTP and
  club-server profiles, and which FTP archives this device has already
  downloaded. An archive cannot change these settings, even one edited
  by hand to try.

An archive made by a *newer* version of the app is refused; update the app
first. One made by an older version is upgraded on the way in.

#### Media files are never overwritten by a merge

A merge copies a photo, sketch or map image out of the archive only when
no file of that name already exists on your device. An incoming file that
shares a name with one you have is skipped — so if someone re-shot a photo
or re-exported a map image under the same name, you keep the old picture
and the **Files copied** count comes out lower than you expected. The one
exception is a file on your device that is shorter than the archive's
copy when the photo's or map's record, once merged, gives exactly the
size of the archive's copy: that is what an import interrupted in an
earlier version of the app left half-copied, and the merge replaces it
with the whole one. Otherwise only **Replace all data** overwrites media. A document edited in the app's
text, rich-text, audio or image editor is saved under a new file name,
so its new content does arrive.

#### The Import Complete summary

When a merge finishes, an **Import Complete** dialog reports four numbers:
**Records imported** (added), **Records skipped** (unchanged, kept local,
or not brought in because what they belong to is gone), **Records
overwritten** (updated) and **Files copied** — and a fifth, **Waiting for a
decision (Manual sync)**, when records are held for you. If
anything went wrong along the way — a file that failed to copy, a user
matched to one of yours by user name — up to ten **Warnings** are listed
underneath in orange, with a "… and N more" line if there were others.

#### Cancelling a merge

**Cancel import** undoes every record change the import had made; you get
a short "Import cancelled" message and no summary. Media files and FTP
profiles are not touched, because those steps run after the records.

## Restoring a raw database file

**Settings → Database → Restore database from file**. It asks for
confirmation first (with an **Export a copy first** button), then opens a file picker that accepts `.sqlite` and
`.db` files only — an archive zip cannot be selected here. To restore
everything from an archive, use **Data Export / Import → Import Archive →
Replace all data** instead.

The database taken out of an archive of selected caves is refused here: it
would drop your other caves.

The chosen file then replaces the current database and the app restarts.
Your device keeps its own identity and its FTP server profiles — or, if it
had none, takes the restored database's, without passwords, as on a
replace — and its SilexGIS sign-ins follow the same rule as on a replace. Any
documentation files or map images the restored database refers to must
already be on the device, or they will show as missing.

The file is checked first, as on a replace: one that is not a SpeleoLoc
database, is damaged, or was saved by a newer version of the app is
refused with nothing changed, and a restore that fails part-way puts your
previous database back. Should even putting it back fail, the app says so
and works on no database until you close it and open it again; that next
start puts your previous database back.

**Once the restore succeeds, it is irreversible.** The database you had is
deleted, not archived.

## When the app cannot start

If something stops SpeleoLoc while it starts — a database it cannot open,
storage too full to write to — it shows a **SpeleoLoc could not start**
screen instead of staying on the splash screen. It says what went wrong in
plain words, with the technical details folded away under **Details**, and
offers:

- **Export database file** — saves a copy of the raw database file through
  the same save dialog as **Export database**, so nothing is lost whatever
  you do next. When a restore or replace was cut short, the copy is of the
  database you had before it, the one the app is trying to put back.
- **Retry** — tries to start again, for example after freeing some space.
- **Reset app data** — offered only when the database file is damaged or
  is not a database at all. It deletes the database so the app starts
  empty. It
  asks first, says what will be deleted, and offers **Export first**.
  Photos and documents already saved on the device are not deleted, and
  neither is a previous database a cut-short restore left waiting: it stays
  on the device under another name. Such a set-aside copy is deleted at a
  later start once it is more than 30 days old and a newer one exists; the
  most recent one is always kept.

A database saved by a newer version of the app gets its own message: update
the app and it opens as it is. A database that is not damaged but could
not be opened or brought up to date for this version gets one too: nothing
in it has been changed, and a later version of the app may open it.
**Reset app data** is not offered in either case, nor when storage is full
or something other than the database stopped the start: deleting the
database would lose your data and not help the app start.

## Reinitializing the database

The last button of **Settings → Database**, outlined in red —
**Reinitialize database**, wipes everything and leaves an empty database.
Developer builds add a second one below it, **Reinitialize database with
test data**, which wipes everything and loads the bundled sample dataset.

Each asks twice: a first confirmation, then a bluntly worded second one
warning that all data will be erased. Both have an **Export a copy first**
button that saves a database snapshot and returns to the question. After
that the app restarts. Nothing is backed up unless you use that button. The app language, the app theme and your FTP
server profiles are kept. In a developer build that was not given the sample dataset, the
test-data button says so and leaves your data alone; a reinitialize that
fails part-way puts your previous database back.

## Loading the ready-made test dataset

In a developer build, the bottom of **Settings → Data Export / Import**
has a **Test Data** section with a **Download and load test data** button.
It fetches a sample dataset from wherever this build was pointed at —
usually a download over the internet — and installs it as a **full
replacement**: caves, maps and documents currently on the device are
permanently deleted first. You are warned once — but only if there is
something to lose — and the app restarts afterwards.

The released app has no **Test Data** section on this page at all. The
section exists only in developer builds, where it shows an orange note
saying the test data archive URL is not configured if that build was given
no test-data source.

## The SQL command runner

In a developer build, and only when debug mode is switched on, an extra
**Open SQL command runner** button appears at the bottom of
**Settings → Database**. The released app does not contain it, so turning
debug mode on will not reveal it. It sends raw commands straight to the
database with no confirmation and no safety net. It exists for diagnosing
a problem with a developer's help. There is nothing here a caver needs in
normal use, and one mistyped command can destroy data that no backup
covers.

## Backup habits that work

1. **Before anything risky** — reinitializing, a large
   [CSV import](csv-import.md), trying a new version — export a full
   archive with both media switches on, and keep it dated. The file name
   already carries the date and time.
2. **Keep the archive off the device.** A backup that lives only on the
   phone you dropped in the sump is not a backup.
3. **Before going underground**, make sure every device on the team has
   the data it needs. For that exchange use
   [manual sync](sync-and-change-log.md), not a merge import.
4. **Take a full export now and then**, not only diffs — a diff is
   meaningless without the full export it was measured against.
5. **Never share an archive made by a build that offers the FTP password
   switch.**

## See also

- [Sharing data between teams](../workflows/sharing-data.md)
- [Manual sync and the change log](sync-and-change-log.md)
- [FTP sync](ftp-sync.md)
- [Settings](settings.md)
- [Documents](documents.md)
- [Ruuvi sensors](ruuvi-sensors.md)
