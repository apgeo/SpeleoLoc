# Users

[← Back to index](../README.md)

SpeleoLoc stamps every change to your data with the caver who made it.
This page covers the list of caver identities in **Settings → Users**
and how the **current user** — the identity those stamps point at — is
chosen and handed over.

> A "user" here is a caver identity, not a login account. There is no
> password and nothing is locked: switching the current user is a
> single button press that anyone holding the phone can make.

## What the current user is used for

While a user is selected, everything you create, edit or delete carries
that identity, and each of those changes also produces an entry in the
[change log](sync-and-change-log.md#change-log) (**Settings → Man.
sync → Change log**). Every entry is labelled *by* the user's username,
so after a trip you can answer "who added this place?" or "who moved
that point?" without anyone taking notes.

That is all the current user does. It does not filter what you see, it
does not restrict what you may change, and no screen behaves
differently depending on who is selected.

## The users list

**Settings → Users** lists every caver known to this database. On a
device where nothing has been written yet the list is empty and shows
*No users yet*.

Each row shows:

- a person icon — filled and in the accent colour for the current
  user, outlined for everyone else;
- the **username** as the row title;
- the first and last name underneath, or the **Details** text when no
  name was entered;
- at the right, a **Current** chip for the current user, or a
  **Select** button for everyone else.

There are exactly two things a row does:

- **Select** — press it to make that person the current user. From
  that moment on, changes are recorded under their name.
- **Tap the row** — opens the **Edit user** dialog for that person. It
  does *not* select them.

## Adding a caver

1. Open **Settings → Users**.
2. Press the person-add button at the bottom right (**Add user**).
3. Fill in the fields below and press **Save**.
4. Back in the list, press **Select** on the new row — adding a user
   does not select them.

| Field | Required | What it is for |
| --- | --- | --- |
| **Username** | yes | The short handle this person is known by. It is the row title, the label in the change log, and the key used when devices sync. Must be unique; surrounding spaces are trimmed. |
| **First name** | no | Shown under the username in the list, and in brackets in the change log. |
| **Last name** | no | Same; the two names are shown together. |
| **Details** | no | A free-text note, three lines — club, phone number, role, whatever is useful. Shown under the username when no first or last name was entered. |

Two things to expect from the dialog:

- With **Username** empty, **Save** does nothing at all and gives no
  message. Type a username, or press **Cancel**.
- If the username is already taken, the dialog stays open and a
  technical error message appears at the bottom of the screen. Choose a
  different username and press **Save** again.

## Editing a caver

Tap any row to reopen the dialog as **Edit user** and change the
username, the names or the details.

Renaming is **retroactive**. The change log looks each entry's author
up when the list is drawn, so an entry made months ago is relabelled
with whatever the username is now. That cuts both ways: filling in a
first and last name later also improves old entries, which then read
`anna (Anna Popescu)` instead of the bare `anna`.

With a [club server](silexgis-sync.md) whose installation offers
**People**, the **Edit user** dialog also ends with a **Caver on …**
box, where you say which of the club's cavers this phone user is. See
[People](silexgis-sync.md#people).

## Users cannot be deleted

There is no delete anywhere on this screen — no long-press, no menu.
Once created, an identity stays in the list, because rows and change-log
entries keep pointing at it. If someone was added by mistake, edit the
row and reuse it for a real caver instead.

## Who is using the app? — the start-up question

When the app starts and nobody has been chosen on this device yet, it
opens a full-screen page, **Who is using the app?**, before you can
work. The page cannot be closed with Back; it goes away once a user is
chosen. It offers:

- **Choose an existing user** — every user in this database except
  deleted ones and the automatic *system* user. Tap yourself.
- **Create a new user** — the same fields as [Adding a
  caver](#adding-a-caver), then **Create and continue**. The new user
  is selected straight away, and its own creation is recorded under its
  name. A username already held by any user, deleted ones included, is
  refused with *This username is already in use*.

The same page comes back on a later start in two cases, with a line at
the top saying why:

- **The data was replaced and your user is not in it** — after a
  [restore or a full import](database-export-import.md) that replaced
  the whole database. *The user "…" was not found in the data that was
  just loaded.* When neither that username nor its identity exist in
  the new data, the page also offers **Keep your previous user** —
  **Continue as "…" (add to this data)**, which adds you to the new data
  under the same identity, so your changes there and on other devices
  stay attributed to one person.
- **Your user was deleted** — usually on another device, then synced
  here. *The user "…" has been deleted, possibly on another device and
  then synced here.* Choose or create another user.

A sample-data offer on an empty database, when the build has one, comes
first; the question follows it.

### When the data is replaced

Replacing the whole database — restoring a file, a full archive import,
loading sample data — no longer takes on the user whoever exported that
data had selected. The user selected on this phone before the replace
is carried over: if the new data holds the same user (by identity, or
else by the same username), it stays selected without asking;
otherwise the start-up question above is asked.

### The automatic "system" user

The device's own identifier is never used as a person. If a change is
written while no user is chosen at all — for example when the start-up
question could not be shown — SpeleoLoc creates a user named
**system** (first name *System*, details *Auto-generated default
user.*) and selects it, so the who-changed-what stamps are never empty.
*system* stands for nobody in particular: it is never offered on the
start-up page, and a phone left on *system* is asked again on its next
start. Anything already done under *system* stays attributed to it and
cannot be re-attributed afterwards. The name is reserved: no one can
create a user called *system*, nor rename a user to it, in any mix of
upper and lower case.

## Handing the phone to someone else

The current user can be changed at any time; nothing needs restarting,
and changes already recorded keep their original author.

1. Open **Settings → Users**.
2. Press **Select** on the new person's row.
3. Hand the phone over.

Make that part of the hand-over ritual, because **no other screen shows
who is currently selected**. If the switch is forgotten, nothing looks
wrong — the mistake only surfaces later, when someone opens the change
log and finds a morning's work under the wrong name.

## Usernames across devices

Users travel between devices in [sync archives](sync-and-change-log.md)
like any other record, and the **username is what identifies a person**.

When data from another device is merged in, an incoming user whose
username already exists here is folded into the local one, and every
row and change-log entry that pointed at them follows. That is also
what merges the automatic *system* user each device makes for itself.

The match is exact, capitalisation included. So agree on one spelling
per caver and use it on every device: `anna` and `Anna` are two
separate people, and once both exist there is no way to merge them from
inside the app.

## See also

- [Sync dashboard & change log](sync-and-change-log.md)
- [FTP sync](ftp-sync.md)
- [Club server (SilexGIS)](silexgis-sync.md)
- [Settings](settings.md)
- [Trips](trips.md)
- [Running a trip](../workflows/running-a-trip.md)
- [Getting started](../getting-started.md)
