# Survey-model fixtures

**Invented data.** `source/test_cave.th` describes no real cave: every station,
length, bearing and name in it was made up for tests. It has two nested
surveys joined by an equate, an entrance, station comments, LRUD and five
splays — the features the 3D viewer and the station mapping have to handle.

`source/test_surface.th` is a second invented survey, for what the first does
not have: a surface grid above the cave, a path above ground, a leg surveyed
twice, and coordinates as large as projected ones. The numbers name no place:
the file states no grid.

`test_cave.lox`, `test_cave.3d`, `test_surface.lox` and `test_surface.3d` are
Therion's own output for them, compiled with Therion 6.3.4:

    cd test_data/cave_models/source
    therion thconfig -l /dev/null
    therion thconfig_surface -l /dev/null

`dump3d test_cave.3d` (Survex) lists what a `.3d` holds; nothing lists a
`.lox`. After recompiling, copy the two listings into
`test/services/cave_geometry/survey_geometry_reader_test.dart`, and rewrite
`integration_test/support/cave_model_fixtures.dart`, which carries the two
`test_cave` files to a device.

Real surveys never go here: they stay machine-local and are checked with
`node tool/caveview/host_page_check.mjs --model <file>` or the integration
test's `CAVE_MODEL_PATH`, both of which print counts only.
