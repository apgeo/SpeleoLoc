# 3D terrain

[← Back to index](../README.md)

The 3D terrain view shows the hillside with the cave inside it: the passages
where they lie under the ground, the entrance on the slope. It works without
a connection once the ground of the place is on the phone.

> Note: not every build has this view. Without it, the **3D terrain** button
> and **Settings → Terrain areas** are missing, and nothing else changes.
> They are also missing on phones older than Android 8 or iOS 15.

## Opening it

The **3D terrain** button, a small mountain, is in four places:

| Where | What opens |
|---|---|
| The toolbar over a cave's places | That cave |
| The toolbar of the [cave map](surface-map.md) | The cave of the place you tapped last, or the ground in the middle of the map when no place is selected |
| The card of a place on the cave map | The cave of that place |
| The top bar of the [3D model viewer](3d-models.md) | The cave, with the model you are looking at |

A cave without a 3D survey model can be opened too: you then see the ground
and its entrances. The model is a `.lox` or `.3d` file, attached as described
in [3D survey models](3d-models.md#attaching-a-model). If the cave has
several, a label says which one is drawn.

## Getting the ground

The ground is not part of the app. You download it once, in fixed squares of
about 39 × 28 km (in Romania), and it stays on the phone.

- **For one cave.** Open the view. If the ground is missing, it says **No
  ground here yet** and offers **Download the ground**. This fetches only the
  square the cave is in.
- **For several places.** Go to **Settings → Terrain areas → Choose on the
  map**, tap the squares you want and then **Download**. The red dots are your
  cave entrances. The grid button in the top bar of the view opens the same
  map.

Before anything is fetched, the app says how much it is, where it comes from
and what that site learns. Mountains take more than plains:

| For one square | To download | Kept on the phone |
|---|---|---|
| From Mapterhorn | 7–14 MB | 2–17 MB |
| From a SilexGIS server | 2–15 MB | 1–11 MB |

Keep the app open until the download is done; the screen stays on meanwhile.
If the phone may be using mobile data, the question says so. A download you
started on Wi-Fi stops when the phone leaves it. This warning is left out only
when you have SilexGIS servers and **Only over Wi-Fi** is off for all of them.

### Finer ground

For a small area you can add ground with more detail. On the map with the
squares tap **Finer ground…** and draw a rectangle with one finger. You can
then drag its corners. The app says how much it takes; a rectangle that is too
large has to be made smaller.

- Finer ground does not exist everywhere. If there is none, the app says so
  and remembers it.
- It comes from Mapterhorn only and needs the ordinary ground of the same
  square from there. If that is missing, it is downloaded too.
- Where the view draws ground from a SilexGIS server, finer ground does not
  fit.

### What is on the phone

**Settings → Terrain areas** lists the squares and the finer ground, with
their caves, size and date. Tap one to see where the ground comes from, to
**Download again** or to **Delete area**. Deleting a square also deletes the
finer ground on it.

The ground is not part of exports, sync archives or the phone's own backup.
On a new phone, download it again.

## Where the ground comes from

- **Mapterhorn** (mapterhorn.com) is an open service with heights of the whole
  world.
- **Your SilexGIS server** can offer ground of its own, if you are signed in
  and the club has prepared some.

While a server offers ground, **Settings → Terrain areas** shows **Where to
get ground from**: **SilexGIS server, where it has ground**, **Mapterhorn, the
open service**, or **Ask each time**, which is the default. If your server has
nothing for a place or does not answer, the app offers Mapterhorn instead.

### What each site learns

| Site | What it sees |
|---|---|
| Mapterhorn, ordinary ground | Which squares you ask for, and the phone's internet address. Not your name, and not where in a square a cave is |
| Mapterhorn, finer ground | The exact rectangle. A small one around a cave shows roughly where the cave is. If that matters, draw it larger, with the cave away from the middle |
| Your SilexGIS server | Which squares you ask for, and the phone's internet address. It can tell that it is you |
| Another site your server keeps its ground on | The same as Mapterhorn. The app names the site and asks it nothing before you agree. Your sign-in is never sent there |

If the rectangle holds the entrance of a [protected
cave](silexgis-sync.md#protected-caves), the app says so before you download.

The app also asks your SilexGIS servers which ground they have now. It does
this when you open **Terrain areas** or the map with the squares, before a
download, and when the 3D view draws ground from a server. That question does
not say which place you are looking at. Without a connection it is skipped and
the view opens all the same.

### One source at a time

The view never joins ground from two sources, because their heights do not
meet. If a square is on the phone from more than one source, the one
downloaded last is drawn. Squares nearby from another source stay empty, and a
note names the source that is drawn. The same goes for two versions of a
server's ground.

### Copies that are out of date

A server can replace or remove its ground. Your copy still works. The list
then says so, and the map shows the square in brown. **Download again** first
shows what there is now. A new version takes the place of the old one, unless
the old one has clearly more of the square; then the old one is kept.
The app can only notice this while the server answers.

## Where the cave is drawn

### At its surveyed position

A model that comes from SilexGIS can bring its position from the survey: the
place, the height and the direction of north. The cave is then drawn there. It
has no **Approximately placed** label and cannot be moved by hand. If you
moved it by hand before, that correction is kept but not used.

- **Height is estimated** means the survey says where the cave is but not how
  high. The cave is then set on the ground by its entrance, if the entrance is
  put at a station of the model; it needs no coordinates for this. Otherwise a
  station the survey marks as an entrance is used, or else the highest one.
  Tap the label to see which.
- If an entrance's own coordinates are more than 100 m from where the survey
  puts it, a note says how far. The cave stays where the survey says. The
  coordinates, the station or the survey's position may be wrong.
- If two of your SilexGIS servers give the same file different positions, a
  note says how far apart they are and whose position is drawn.
- If a cave has both a `.lox` and a `.3d` of the same survey, the one with a
  surveyed position is drawn, otherwise the `.lox`. SilexGIS gives no position
  to a `.3d` made together with a `.lox`. If you open that `.3d` yourself, it
  is placed by the entrance.
- After the club replaces a model, its new position is used once the new file
  is on your phone too.

A cave from SilexGIS that still says **Approximately placed** usually belongs
to a model SilexGIS read before it could do this. After updating the server,
an administrator runs **Administration → Maintenance → Survey dates** there
once; the positions then arrive with the next syncs.

### By its entrance

Any other cave hangs on an entrance, and the label says **Approximately
placed**. This needs two things:

1. one of the cave's places is marked as an entrance and has coordinates;
2. that entrance is put at its station of the model, see
   [Putting cave places on the model](3d-models.md#putting-cave-places-on-the-model).

If one is missing, a note says which, and its button takes you to the right
page. The entrance is set on the ground drawn there, and north is taken from
the survey file. So the cave can be some metres off, or turned a little.

### Moving it by hand

**Move, turn** is there only for a cave that hangs on an entrance. North is up
while you move it.

- Drag on the pad, or tap its arrows for one metre at a time.
- **Height** goes in steps of half a metre, **Turn** in steps of one degree or
  with the slider.
- **The cave hangs on** chooses another entrance, if there are several that
  can be used.
- **Undo all** takes back the correction. **Save** keeps it for this entrance.

The correction stays on this phone and is not synced. If the entrance, its
station or the model's file changes later, a note asks you to check the
placement and save it again.

## Looking around

One finger moves the ground, pinching zooms. Two fingers moved up or down tilt
the view, and turning them turns it. Tap the mark of an entrance to see its
name.

| Button | What it does |
|---|---|
| **Cut away** | Cuts the ground away over the cave. With it off, the ground is see-through |
| **Walls** | Shows or hides the passage walls, if the file has any |
| **Survey line** | Shows or hides the survey line |
| **North up** | Turns the view so that north is up |
| **Whole cave** | Brings the whole cave into view. Without a cave it is **Back to the place** |
| **Move, turn** | See [Moving it by hand](#moving-it-by-hand) |

**Cut away** does not work on every phone. If yours cannot do it, a note says
so and the ground stays see-through. It also works only from above: if you
look too flat or from below, a note asks you to look more from above.

## Maps on the ground

The **Layers** button chooses what lies on the ground. The choice is kept on
the phone, apart from that of the cave map.

- **Shaded relief** is the plain ground. It needs no connection.
- **Your own maps** are your [MBTiles files](../workflows/mbtiles-layers.md)
  made of pictures. They need no connection either.
- **Online maps** are those of the cave map. The view never keeps them, so
  they need a connection each time, and the maker of the map sees which places
  you look at. If the map cannot be reached, the shaded relief is shown.
- **Entrances of other caves** marks them where there is ground.

### Protected caves

If the club server has marked the cave as
[protected](silexgis-sync.md#protected-caves), an online map you chose earlier
is not laid over it by itself: its maker would see where the cave is. A note
offers **Show the map for this cave now**. That holds until you leave the view.
The same happens while the app does not know yet which caves are protected.

## Without a connection

| Works | Needs a connection |
|---|---|
| The ground on the phone, also the finer one | Downloading ground |
| The cave, its walls and its survey line | Online maps |
| Moving the cave by hand | Finding out whether a server has newer ground |
| Shaded relief and your own MBTiles maps | |

So download the ground, and the model if it is still on SilexGIS, before you
leave.

## Limits

- **Large surveys.** A `.3d` file over 32 MB, a `.lox` file over 128 MB or a
  survey with more than a million legs is not drawn. With more than a million
  wall triangles only the survey line is drawn.
- **Walls** come from `.lox` files. From a `.3d` file only the survey line is
  drawn.
- **Extended elevations** cannot be placed on the ground. The 3D model viewer
  may still open them.
- **An old browser part.** On Android the view needs **Android System
  WebView** or Chrome of version 90 or newer. If it is older, the view says so;
  update it in the app store.
- **Memory.** If the phone takes the graphics away, the view draws itself
  again. If that happens twice in a row, or the phone closes the view, close
  other apps and tap **Retry**.
- **Not possible:** seeing ground you have not downloaded, several cave models
  at once, your own position, a trip replayed on the ground, or sending a
  placement made by hand to SilexGIS. For places, photos and trips on the
  model, use the [3D model viewer](3d-models.md).

The **Where this ground comes from** button (©) in the top bar shows who
made the ground and the map you see. The licences of the software behind the
view are under **About → Licences**.

## See also

- [3D survey models](3d-models.md)
- [The cave map](surface-map.md)
- [Club server sync (SilexGIS)](silexgis-sync.md)
- [Using offline MBTiles layers](../workflows/mbtiles-layers.md)
- [Settings](settings.md#terrain-areas)
