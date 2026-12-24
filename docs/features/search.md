# Search

[← Back to index](../README.md)

One search box for everything stored on the phone: places, caves, cave
areas, trips and documents, including the **text inside** PDF and text
documents. It works without a connection, and nothing you type or store
leaves the phone.

## Opening it

- On the [home screen](home-screen.md), tap **Search** (the magnifier) in
  the action toolbar, or in the top bar when the toolbar is hidden.
- On most other screens, open the **⋮** menu and tap **Search**.

## What is searched

| Kind | What is looked at |
| --- | --- |
| **Places** | Title, description, and the place code and QR code identifiers |
| **Caves** | Title, description, cave index, and the name of the surface area |
| **Cave areas** | Title and description |
| **Trips** | Title, description, log, and the notes on the trip's points |
| **Documents** | Title, description, and the text inside the file |

Text is read from **PDF** files, from the app's own **rich-text
documents**, and from plain-text, Markdown and CSV files. Word,
OpenDocument and RTF files are found by title and description only.

## Typing a search

- Capital letters and diacritics do not matter: `pestera` finds
  *Peștera*.
- The beginning of a word is enough: `sif` finds *sifon*. The middle of a
  word is not.
- In words of five letters or more the last vowel is ignored, so `galerie`
  also finds *galeria* and *galerii*.
- With several words, all of them must be found, in any order. You can add
  a cave's name to keep only what belongs to that cave: `sifon` and then
  the name of the cave.

## Reading the results

Results are grouped by kind, with a row of buttons above them to keep a
single kind. Each result shows its name, the cave or place it belongs to,
and the piece of text that matched, with the matching words in bold. When
a heading carries a **+** after its number there are more results than are
listed; add a word to narrow them down.

For a PDF, the result also names the page with the best match and says how
many other pages match.

Tapping a result opens it: a place, a cave or a trip opens its own page, a
cave area opens its cave, and a document opens in its viewer. A PDF opens
**on the page that matched**.

## Reading documents for the first time

The text of a document has to be read once before it can be searched. The
app does this while the search page is open, and a line under the search
box shows how far it is: "Reading documents: 12 of 80". You can search
meanwhile; the results grow as documents are read. If you leave the page,
reading stops and goes on the next time you open it. A document is read
again only when its file changes.

When reading is done, the page says how many documents hold no text that
can be searched. These are:

- **scans** — pages that are pictures of text. The app does not recognise
  letters in pictures;
- files that are damaged, or locked with a password.

They can still be found by title and description.

What was read is kept in the app's cache on the phone. It is not part of
an export or a sync. If the system or you clear the cache, the app reads
the documents again the next time you search.

## See also

- [Documents](documents.md)
- [Cave places](cave-places.md)
- [Trips](trips.md)
- [Place codes and QR identifiers](place-code-identifiers.md)
- [Filtering, sorting and selecting in lists](lists-filter-sort-select.md)
