# Documents

[← Back to index](../README.md)

Documents (the app calls them **documentation files**) are the photos,
recordings, notes and files you attach to a cave or to a cave place.
Every documents list in the app is the same screen, so what you learn on
one cave place works everywhere else.

## What a document can be attached to

- a **cave place** — the most common case: a photo of a junction, a
  voice note at a squeeze, a sketch of a passage detail;
- a **cave** — material about the whole cave, such as a survey PDF or
  an access description.

The stored data also allows documents on a **cave area**, but no screen
in the app offers that. Documents attached to a cave area — for example
ones arriving in a teammate's archive — can only be seen in the global
**Documentation files** browser described below.

## Opening a documents list

The action is normally a **folder icon** in the title bar, with the
tooltip **Documents**.

| Where you are | What the folder icon shows |
|---|---|
| A cave place | Documents of that place. The icon appears only once the place has been saved. |
| A cave's places list | Documents of the **cave itself**, not of any individual place. |
| The cave edit form | Documents of that cave. The icon appears only when you are editing an existing cave, not while creating a new one. |
| The raster-map place-point editor | Documents of the place currently selected on the map (a document icon in the editor's action bar). |

The title bar of the documents screen shows the place or cave name, with
the cave name underneath as a reminder of where you are.

## The documents list

> 📷 [The documents browser, list view](../screenshots/05-documents.md#documents-list) — The document library in list view, with view-mode selector, sort and search.

A pinned header at the top of the list carries three controls that stay
in place while you scroll.

- **View modes** — five icon buttons with the tooltips **List**,
  **List by category**, **Grid**, **Grid by category** and
  **Horizontal grid**. In **Horizontal grid** an extra **Rows** control
  appears below them, letting you set 1, 2 or 3 rows per category strip.
- **Sort by** (the sort icon to the right of the view buttons) —
  **Title**, **Type**, **File size** or **Date**. Picking the field you
  are already sorted by reverses the order; the arrow beside a field
  shows the current direction.
- **Search documents...** — matches the document title, its file name
  and its description. To look inside the files too, use the app's
  [Search](search.md).

In list mode each row shows a thumbnail, the title, and the category and
file size underneath. In the grid modes you get a large thumbnail with
the title below it.

Thumbnails are informative rather than generic: text documents show the
first few lines of their content, photos show the picture, and PDFs,
audio, video and office files show a coloured type icon with a small
badge giving the file extension. A photo whose file has gone missing
shows a broken-image icon.

### Categories

The category comes from the file type. In the two "by category" layouts
and in **Horizontal grid**, each category present becomes a heading
carrying the number of documents in it; tap a heading to collapse or
expand that section.

> 📷 [List grouped by category](../screenshots/05-documents.md#documents-list-by-category) — The all-documents browser in list-by-category view, showing audio recordings and photos.

| Heading | What lands there |
|---|---|
| **Photos** | JPG, PNG, GIF, BMP, WEBP, HEIC |
| **Videos** | MP4, MOV, AVI, MKV, WEBM |
| **Audio** | MP3, WAV, OGG, M4A, FLAC |
| **Text documents** | Plain text and Markdown, **rich-text documents**, PDF, and Word / OpenDocument files |
| **Web links** | Nothing you can create in the app — see below |
| **Other** | Any file type the app does not recognise |

Two groupings surprise people: a rich-text note and a survey PDF both
count as **Text documents**, and a spreadsheet or an archive lands in
**Other**. **Web links** can appear as a heading, but nothing in the app
creates a web-link document — such rows only arrive from imported or
synchronised data.

## Adding documents

By default a row of five icon buttons sits directly under the title bar.
Left to right:

| Button | What it does |
|---|---|
| **New text document** | A plain-text editor with a title field. |
| **New rich text** | A formatted editor with a styling toolbar (bold, italic, lists, headings). |
| **Take photo** | Opens the device camera. |
| **Record audio** | The audio recorder, with a live waveform. |
| **Add from file** | Pick one or several files from the device at once. |

The toolbar can be turned off with **⋮ menu → Hide action toolbar**.
With it hidden, a **+** button and a paperclip button appear in the
title bar instead and offer exactly the same five actions. The choice is
remembered and applies to every documents list in the app.

New documents are attached to the cave or place whose list you opened.

### Taking a photo

**Take photo** opens the camera straight away. Once you have a shot,
three buttons appear under the preview:

1. **Retake** — opens the camera again.
2. **Edit in editor** — sends the picture to the image editor (crop and
   rotate, drawing tools, filters, text overlays) and saves the result.
3. **Save** — stores the photo as it is.

Backing out of the camera closes the whole screen without adding
anything. The page underneath the camera also offers **Pick from
gallery**, which attaches a picture you took earlier with another app.
If the camera cannot be opened — no camera, or the camera permission
refused — the screen stays open on that page so you can still pick from
the gallery; when the permission has been refused for good, it also
offers **Open Settings**, where you can allow the camera again.

On Android, a phone short of memory may close SpeleoLoc while the camera
app is in front. The photo is not lost: the next time you open **Take
photo**, the screen shows it first, with a note above it, instead of the
camera. Saving attaches it where you were taking it for, even if you now
opened the camera from somewhere else; if that can no longer be told, it
is saved in the documents list without a cave or place.

A photo saved directly gets an automatic title such as
`Photo 2026-09-01T14:32:05`; one saved through the image editor is named
`image_` plus a timestamp. There is no chance to type your own title
while saving, but you can rename the photo afterwards — see
[Renaming a document](#renaming-a-document).

### Recording audio

The recorder writes uncompressed **WAV**, which is considerably larger
than an MP3 or M4A of the same length — a long recording underground
will take real space in your archive.

Press the microphone button to start, the pause button to pause and
resume, and the stop button to finish. Fill in **Title** before saving;
if you leave it empty the recording is named `rec_` plus the date and
time. Save with the save icon in the title bar.

The first time you record, the phone asks for microphone permission. If
you have previously refused it for good, SpeleoLoc shows a
**Permission required** dialog with an **Open Settings** button that
jumps straight to the app's permission page.

### Adding several files at once

**Add from file** takes a multiple selection, not just one file. Pick as
many as you like; a progress box counts them off as they are copied in,
and it cannot be cancelled or dismissed while it runs.

Each file keeps its own name, minus the extension, as the document
title — there is no opportunity to name them individually as they come
in. Rename the ones that matter afterwards (see
[Renaming a document](#renaming-a-document)).

Files whose contents exactly match a document already attached to this
cave or place are silently skipped, so re-adding the same folder does
not create duplicates. If everything you picked was already there, the
confirmation reads "Imported: 0".

## Opening a document

What a tap does depends on the type.

| Type | What opens |
|---|---|
| **Photo** | The full-screen gallery. |
| **Text, rich text, audio** | Their **editor**, when you are in a cave or place documents list. Imported MP3, OGG, M4A and FLAC files open in the player instead. |
| **PDF** | The built-in PDF reader — scroll through the pages, pinch to zoom. |
| **Video, spreadsheets, archives, anything unrecognised** | A placeholder page showing the file extension and a **Save** button. There is no player or preview. |

The **Save** button on that placeholder asks where to put a copy of the
file and writes it there. It is the only way to get a single document
back out of the app; for anything more, use the archive export. On a
phone a file larger than 100 MB, such as a long cave video, cannot be
saved this way: a message says so instead, and the archive export can
still take it off the phone.

**Long-press** a document for its menu: **Open** (the read-only
viewer) and, for text, rich-text, photo and audio documents, **Edit**
(the matching editor), followed by **Rename** for every document. Videos
and unrecognised file types offer only **Rename**.

That distinction matters most for audio: tapping an audio note in a cave
or place list opens the **recorder**, not a player. To just listen,
long-press it and choose **Open** — playback starts by itself once the
waveform is ready, a play/pause button sits underneath, you can tap or
drag the waveform to seek. The player stays open when the recording
ends, so you can play it again, and pauses while another page, such as
the recorder opened with its pencil (**Edit**) button, covers it.

### The photo gallery

Tapping any photo opens it full-screen on a black background. Swipe left
and right to move through all the other photos in the list without going
back, pinch to zoom and drag to pan. The header shows the photo's title
and its position, such as "3 / 17".

The gallery follows whatever filter and sort order the list is currently
using, so searching first is a quick way to page through only the photos
you care about. The pictures themselves are view-only — to change one, go
back, long-press it and choose **Edit**. The **Rename** button in the
header changes the title of the photo on screen. The gallery opened from
a trip point's pictures has no **Rename**; rename those pictures from
their cave place.

> 📷 [Grid view](../screenshots/05-documents.md#documents-grid) — The same documents browser in flat grid view, showing photo thumbnails.

## Editing

| Type | What you can change |
|---|---|
| **Text** | Title and content, in the text editor. |
| **Rich text** | Title and formatted content, in the rich-text editor. |
| **Audio** | Title, and the recording itself (see below). |
| **Photo** | The picture, in the image editor, which keeps the title as it was. Change the title with **Rename**. |
| **PDF, video, office documents, anything else** | Only the title, with **Rename** — the files themselves cannot be changed in the app. |

A document's **description** cannot be edited anywhere in the app; it
only ever arrives with imported or synchronised data, where it still
counts for the search box.

Saving an edit **replaces the stored file**: the new content is written
as a new file, the document is pointed at it and the old file is
removed. The previous version of a photo, a note or a recording is not
kept anywhere. Because the new file has a name the other phones do not
have yet, the next sync carries the edit to phones that already hold
the old version, and there too the old file is removed once no other
document names it.

A picture saved from the image editor keeps its full resolution and its
format: a JPEG photo stays a JPEG and keeps its location, the time it
was taken and the other camera details; a PNG stays a PNG. The editor
cannot write HEIC, WebP or GIF, so an edited HEIC photo is saved as a
JPEG, without its camera details (the location included), and a WebP or
GIF picture as a PNG; the file name's extension changes to match.

If you press back with unsaved changes in the text or rich-text editor,
a dialog offers **Save**, **Discard** and **Cancel**, so a mis-tap will
not lose a note you typed underground. Both editors refuse to save
without a title, and the plain-text editor also refuses to save an empty
document. If a new text document's contents exactly match one already
stored in the app, a short warning says so — it is only a notice, the
document is still saved.

If a text or rich-text document's file is missing on this phone (its
record can arrive by sync before the file does) or cannot be read, the
editor says **This document could not be opened** and has no Save
button, so the stored document is never replaced by an empty one.

A plain-text or CSV document larger than 256 KB, or one that is not
stored as UTF-8 text (an export from an older program that uses another
code page), opens read-only instead of in the editor: a line at the top
says why, there is no Save button, and the text shows as it does in the
viewer. Editing would freeze the screen on a large file, and saving a
file in another code page would change some of its letters.

### Renaming a document

Long-press any document and choose **Rename**, or press **Rename** in the
photo gallery's header. A small dialog shows the current title, ready to
change; **Save** keeps the new one and **Cancel** leaves the document as it
was. Spaces at either end are dropped, the title cannot be empty, and it
holds at most 50 characters. A title that arrived longer than that, such as
the name of an imported file, has to be shortened before it can be saved.

Renaming changes the title only. The stored file keeps its name and its
content, so nothing is copied again. The rename is recorded in the change
history, and the next sync carries it to the other phones and to the club
server like any other edit of the document.

### Re-recording audio

Opening an audio document in the recorder does not start from scratch.
Play the existing recording, drag the waveform to the point you want,
then press record: everything from that point on is replaced by the new
take, and everything before it is kept. There is no trim function, and
saving replaces the original recording. If you only change the title,
saving renames the recording and leaves the sound as it is; leaving
with a changed title asks first, as with a new take.

Only WAV recordings can be re-recorded, which is what the recorder
itself produces. An imported MP3, OGG, M4A or FLAC file has no **Edit**
action and opens in the player instead. If a WAV file was recorded
elsewhere with a different sample rate or channel count, the new take
cannot be joined to it: the recorder says so and keeps the new take on
its own.

## What you cannot do

There is no delete, unlink, share or open-in-another-app action for
documents anywhere in SpeleoLoc. Once a file is attached it stays
attached; only its title can be changed, with **Rename**.

## Documents and trips

If a trip is running and not paused, documents you **create in the app**
— text notes, rich text, photos, sketches and recordings — are also
linked to the running trip and appear in its log alongside the places
you visit.

Files brought in with **Add from file** or with the bulk cave-document
import are attached to the cave or place only. They are never added to
the trip, even when one is running. See [Trips](trips.md).

The exception is a trip's **Points from pictures** screen: pictures it
stores are attached to their cave place and bound to the trip point they
created, and the trip screen shows them behind that point's picture
icon. On the cave place they are ordinary documents, under the same
limits as any other. See
[Trips → Points from pictures](trips.md#points-from-pictures).

## The all-documents browser

Open it from the home screen **⋮ menu → Documents**, from the
**Documents** icon on the home toolbar (which itself is switched on in
**Settings → General → Show home toolbar**), or from the **Documents**
entry in the ⋮ menu on other screens. The page is titled
**Documentation files** and lists every document stored in the app,
whichever cave or place it belongs to.

It is a browse-only view. You can search, sort, switch layouts, open
and rename documents, and edit the content of text, rich-text, photo and
audio documents — but you cannot add new documents there, and you cannot
change which cave or place a document belongs to.

Because there is no cave or place in context, tapping a text, rich-text
or audio document here opens the **viewer** first, with a small pencil
button in the corner for switching to the editor. A rich-text document
shows its formatted text read-only, and a Markdown file shows as plain
text.

A plain-text or CSV file larger than 256 KB shows only its first 256 KB in
the viewer, with a line above saying how much of the file that is. Bytes
that are not valid UTF-8, as in an export from an older program that uses
another code page, show as a replacement mark instead of the file failing
to open.

## Bulk import: a folder of documents per cave

If you already keep your cave photos and surveys in folders — one folder
per cave — you can attach the lot in one pass.

1. On the home screen choose **⋮ menu → Import cave documents**, or the
   folder-upload icon on the home toolbar.
2. Pick the parent folder — the one that *contains* the per-cave
   subfolders.
3. SpeleoLoc lists each subfolder with how many files it holds and tries
   to work out which cave it belongs to: first by an exact match of the
   folder name against a cave title, then by a leading
   `<area code>-<cave code>` token such as `2046-18 P. Fisurii`. A
   coloured chip on each row shows the result — **by title**, **by
   code**, **manual** or **not matched**.
4. Correct anything it got wrong: each row has a dropdown listing the
   caves in scope, plus **— skip —** to leave that folder out. Rows
   showing 0 files cannot be selected.
5. Press **Import**. A summary reports how many files were imported, how
   many caves were updated, how many were skipped as duplicates and how
   many failed.

Only files sitting *directly* in each subfolder are imported — deeper
subfolders are ignored — and hidden files are skipped. Running the same
import twice is safe: files whose contents already match a document on
that cave are skipped rather than duplicated.

The caves offered are the ones currently in scope on the home screen: if
you are in selection mode, the checked caves; otherwise every cave the
filter has left visible. Narrow the home list first if you want to
import into just a few caves.

### If every folder reports "0 files"

Sometimes the importer lists your subfolders correctly but shows "0
files" in all of them. An orange banner then says so — "No files are
visible inside the subdirectories. Make sure you picked the right
folder, then rescan." — and offers a single **Rescan** button. There is
no permission to grant: the folder you chose in the system picker
already carries its own read access.

It almost always means you picked one level too deep or too shallow.
The folder you choose must be the parent that *contains* the per-cave
subfolders, and only files sitting directly inside those subfolders are
counted. **Rescan** re-reads the same folder; to choose a different one,
leave the screen and start the import again.

## Photo size and image compression

**Settings → Image compression** decides whether photos are shrunk as
they come into the app. It is **off by default**, so photos are stored
at full size until you turn it on.

With **Enable image compression** switched on you choose a
**Compression profile**:

| Profile | Longest side | Quality |
|---|---|---|
| Low reduction | 3840 px | 92% |
| Medium reduction | 1920 px | 80% |
| High reduction | 1280 px | 65% |
| Very high reduction | 800 px | 45% |
| Manual | your own value | your own value |

Compression applies to photos taken with the camera, photos added with
**Add from file**, and photos brought in by the bulk cave-document
import. Only images larger than the limit are actually shrunk, and the
stored copy is re-saved as JPEG. It does not touch videos, PDFs, audio
or sketches saved from the image editor, and it never alters the
original file on your device — only the copy the app keeps.

## Where the files live

Adding a document always makes a **copy**. Your original files stay
exactly where they were; nothing is moved, deleted or modified.

The copies go into a private folder inside the app's own storage, and
each one is renamed with a timestamp in front of the original file
name, so two files that share a name can never collide.

That folder belongs to the app, so **uninstalling SpeleoLoc deletes
every document with it**. Export an archive before uninstalling, or
before wiping app data. When you export an archive, documentation files
are optionally included; see
[Database export, import and backup](database-export-import.md).

## See also

- [Cave places](cave-places.md)
- [Caves and areas](caves-and-areas.md)
- [Trips](trips.md)
- [Home screen](home-screen.md)
- [Settings](settings.md)
- [Database export, import and backup](database-export-import.md)
