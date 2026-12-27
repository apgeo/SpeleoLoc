// The scene: everything the app asked for, kept apart from the engine's own
// objects, so that it can be built again after the graphics were lost.
//
// Uses the engine's public members only.
// @ts-expect-error The library exports its shaders but leaves them out of its type declarations.
import { _shadersVectorCommon as cuttingShader } from 'cesium';
import { cameraFloorFor, caveFootprint } from '../engine/src/scene3d/caveFootprint3d.ts';
import { groundCutWorks } from '../engine/src/scene3d/cutProbe.ts';
import { acquireScene3D, type Scene3DSession } from '../engine/src/scene3d/scene3dContext.ts';
import type {
  Scene3DCameraState, Scene3DCore, Scene3DGraphics, Scene3DMarker, Scene3DPolyline,
  Scene3DVectorSource,
} from '../engine/src/scene3d/scene3dEngine.ts';
import { LoadedCave, NO_CORRECTION } from './cave.ts';
import { lookingAt, northUp, wholeCave } from './framing.ts';
import { showsOnly } from './picture.ts';
import { pin } from './pin.ts';
import {
  fail, tell, type Bounds, type Cave, type CaveLines, type Correction, type Entrance, type Flight, type MapLayer,
  type Open, type PictureLayer, type Quality,
} from './protocol.ts';

const PICTURES = 'pictures';
const MAP = 'map';
const WALLS = 'walls';

/**
 * Degrees, about 0.1 m. Areas end exactly where a column of tiles begins, and
 * bounds that touch that column make the scene ask for it.
 */
const EDGE = 1e-6;

/** The engine draws none, and black above a ridge reads as night. */
const SKY = '#a9bccb';

/** Degrees. A camera tilted down this far has ground in the middle of the picture. */
const STEEP = -20;

/** How often an empty picture is looked at again, a second apart, before it is taken for what it is. */
const EMPTY_LOOKS = 3;

/** What the ground costs; the scene's own setting is 2 pixels and 100 tiles. */
const DETAIL: Record<Quality, { maximumScreenSpaceError: number; tileCacheSize: number } | undefined> = {
  standard: undefined,
  reduced: { maximumScreenSpaceError: 4, tileCacheSize: 20 },
};

/** Below this, moving a cave to the ground's new height is not worth a jump. */
const LEAST_STEP_M = 0.1;

const wait = (ms: number) => new Promise<void>((done) => setTimeout(done, ms));

/** Credits come from the ground's source, and the engine takes them for markup. */
const asText = (text: string) => text.replace(/[&<>"]/g, (c) => `&#${c.charCodeAt(0)};`);

const imagery = ({ url, maximumLevel, bounds: [west, south, east, north] }: PictureLayer) => ({
  urlTemplate: url, maximumLevel, bounds: [west + EDGE, south + EDGE, east - EDGE, north - EDGE] as Bounds,
});

interface Wanted {
  terrain: Open['terrain'];
  layer: PictureLayer | null;
  map: MapLayer | null;
  area: Bounds;
  quality: Quality;
  cave: Cave | null;
  /** Of that cave, which may not be there yet. */
  correction: Correction;
  entrances: Entrance[];
  surface: 'overlay' | 'cutaway';
  walls: boolean;
  line: boolean;
}

export class TerrainScene {
  private session: Scene3DSession | undefined;
  private wanted: Wanted | undefined;
  /** What is given before `open`, or while no scene stands, waits in `wanted`. */
  private groundAttached = false;
  /** Whoever attaches ground looks at the end whether other ground was asked for meanwhile. */
  private attaching = false;
  /** Told apart by number: whoever waited for an earlier scene must not go on in this one. */
  private build = 0;
  private suspended = false;
  /** The building of a scene that became due while suspended: without an area it could frame nothing. */
  private onResume: (() => Promise<void>) | undefined;
  private graphics: Scene3DGraphics | undefined;

  private lines: Scene3DVectorSource<Scene3DPolyline> | undefined;
  private marks: Scene3DVectorSource<Scene3DMarker> | undefined;

  private loaded: LoadedCave | undefined;
  /** Of the loaded cave, as it is drawn. */
  private correction: Correction = NO_CORRECTION;
  private correctionDue = false;
  /** The height the cave's altitudes count from, and how near the camera was when it was read. */
  private groundM = 0;
  /** Until then the cave is not drawn: at sea level it would look like a cave somewhere else. */
  private groundKnown = false;
  private readFromM = Infinity;
  private caveNumber = 0;
  private caveOnItsWay = false;
  /** The cave is to be brought into view once it is there. */
  private frameCave = false;
  private wallsUrl: string | undefined;

  constructor(private readonly container: HTMLElement) {}

  /** For the page's checks. */
  get engine(): Scene3DCore {
    if (!this.session) throw new Error('no scene is open');
    return this.session.engine;
  }

  /** How many scenes were built to the end; for the page's checks. */
  built = 0;

  // ---- what the app asks for ----

  async open(open: Open): Promise<void> {
    const { terrain, layer, area, quality } = open;
    const again = this.wanted;
    this.wanted = {
      cave: null, correction: NO_CORRECTION, entrances: [], map: null, surface: 'overlay', walls: true, line: true,
      ...again, terrain, layer, area, quality,
    };
    if (!this.session) {
      if (again) return;
      if (this.suspended) this.onResume = () => this.start();
      else await this.start();
      return;
    }
    this.engine.setGroundDetail(DETAIL[quality]);
    if (this.attaching) return;
    if (await this.attachGround()) {
      this.readFromM = Infinity;
      void this.reportGround();
      void this.standOnGround();
    }
  }

  async setCave(cave: Cave | null): Promise<void> {
    Object.assign(this.want(), { cave, correction: NO_CORRECTION });
    if (this.groundAttached) await this.showCave();
  }

  setEntrances(entrances: Entrance[]): void {
    this.want().entrances = entrances;
    this.marks?.replace(entrances.map(({ id, longitude, latitude, isMain, isOther }) => ({
      position: { longitude, latitude, height: 0 }, clampToGround: true, image: pin(isOther ? 'other' : isMain ? 'main' : 'own'), id,
    })));
  }

  setPictureLayer(layer: PictureLayer | null): void {
    this.want().layer = layer;
    if (this.session) this.showPictures();
  }

  setMap(map: MapLayer | null): void {
    this.want().map = map;
    if (this.session) this.showMap();
  }

  setSurface(mode: 'overlay' | 'cutaway'): void {
    this.want().surface = mode;
    this.session?.engine.setSurfaceMode(mode);
  }

  setCaveParts(walls: boolean, line: boolean): void {
    Object.assign(this.want(), { walls, line });
    this.showParts();
  }

  /** At most once a frame: a finger reports far more often than a big cave can be moved. */
  setCorrection(correction: Correction): void {
    const wanted = this.want();
    wanted.correction = correction;
    // Meant for a cave still on its way, it waits for that one.
    if (!this.loaded || this.loaded.cave.id !== wanted.cave?.id) return;
    // At once, for a flight to the cave that is asked for next.
    this.correction = correction;
    if (this.correctionDue) return;
    this.correctionDue = true;
    requestAnimationFrame(() => {
      this.correctionDue = false;
      if (!this.session || !this.loaded) return;
      if (!this.groundKnown) {
        void this.standOnGround();
        return;
      }
      this.groundM = this.groundUnderCave() ?? this.groundM;
      this.placeCave();
    });
  }

  flyTo(flight: Flight): void {
    const engine = this.session?.engine;
    if (flight.to === 'cave') {
      if (!engine || !this.loaded || this.caveOnItsWay) this.frameCave = true;
      else engine.setCamera(this.caveView(), { animate: true });
    } else if (!engine) {
      return;
    } else if (flight.to === 'north') {
      engine.setCamera(northUp(engine), { animate: true });
    } else {
      const { longitude, latitude, distanceM } = flight;
      const height = engine.groundHeight(longitude, latitude);
      engine.setCamera(
        lookingAt(engine, { longitude, latitude, height }, distanceM, engine.getCamera().heading), { animate: true });
    }
  }

  setQuality(quality: Quality): void {
    this.want().quality = quality;
    this.session?.engine.setGroundDetail(DETAIL[quality]);
  }

  /** A scene without an area draws nothing, whatever arrives or moves in it. */
  suspend(): void {
    this.suspended = true;
    this.container.style.display = 'none';
  }

  async resume(): Promise<void> {
    this.suspended = false;
    this.container.style.display = '';
    const due = this.onResume;
    this.onResume = undefined;
    if (due) await due();
    else this.session?.engine.requestRender();
  }

  private want(): Wanted {
    if (!this.wanted) throw new Error('open comes first');
    return this.wanted;
  }

  // ---- the scene ----

  private async start(camera?: Scene3DCameraState): Promise<void> {
    const wanted = this.want();
    const build = ++this.build;
    this.groundAttached = false;
    // The engine tries the cut while it makes the scene, on a drawing surface
    // of its own. In some WebViews a second one leaves the first empty until
    // it changes size. Tried before there is a scene, it is not tried again.
    groundCutWorks(cuttingShader);
    try {
      this.session = acquireScene3D(this.container);
    } catch (error) {
      fail('graphicsUnsupported', error);
      return;
    }
    const { engine } = this.session;
    engine.subscribeRenderError((message) => {
      // Drawing also fails on graphics that have just been taken away, and
      // the word of that comes after the error. That ends this build.
      setTimeout(() => {
        if (build === this.build) fail('drawing', message);
      }, 1000);
    });
    engine.subscribeContextLoss((state) => this.onGraphicsLost(state === 'recovering'));
    engine.onClick((pick) => {
      if (typeof pick?.id === 'string') tell('entranceTapped', { id: pick.id });
    });
    engine.onSurfaceStateChanged((state) => tell('surfaceState', state));
    engine.onViewChanged(() => void this.standOnGround());
    engine.setBackgroundColor(SKY);
    // The sun of the moment would leave the walls dark in the evening.
    engine.setLight('camera');
    engine.setGroundDetail(DETAIL[wanted.quality]);
    // Asked while the scene draws: after a loss it could no longer say.
    this.graphics = engine.getGraphics();
    this.lines = engine.createPolylineSource('line');
    this.marks = engine.createMarkerSource('entrances');
    if (camera) engine.setCamera(camera);
    else engine.fitBounds(wanted.area);

    if (!(await this.attachGround())) return;
    // Not as it was wanted when this began: the ground took a while.
    const { entrances, cave } = this.want();
    engine.setSurfaceMode(this.want().surface);
    tell('surfaceState', engine.getSurfaceState());
    this.setEntrances(entrances);
    void this.reportGround();
    if (cave) await this.showCave();
    if (build === this.build) this.built++;
  }

  /** False when there is no ground, or a later scene has taken over. */
  private async attachGround(): Promise<boolean> {
    const build = this.build;
    const replaced = () => this.want().terrain.url !== url;
    let url: string;
    this.attaching = true;
    do {
      const { terrain } = this.want();
      url = terrain.url;
      let failure: unknown;
      try {
        await this.engine.setTerrainSource({
          url, attribution: terrain.credits.map(asText).join(' · ') || undefined,
        });
      } catch (error) {
        failure = error;
      }
      if (build !== this.build) return false;
      // The app stops serving ground it has replaced, which is no failure.
      if (failure !== undefined && !replaced()) {
        this.attaching = false;
        fail('ground', failure);
        return false;
      }
    } while (replaced());
    this.attaching = false;
    this.groundAttached = true;
    this.showPictures();
    return true;
  }

  private showPictures(): void {
    const { engine } = this;
    const { layer } = this.want();
    engine.removeImageryLayer(PICTURES);
    if (layer) engine.addImageryLayer(PICTURES, imagery(layer));
    // Layers lie in the order they were added, and the map belongs on top.
    this.showMap();
  }

  private showMap(): void {
    const { engine } = this;
    const { map } = this.want();
    engine.removeImageryLayer(MAP);
    if (map) engine.addImageryLayer(MAP, { ...imagery(map), attribution: asText(map.credit) || undefined });
  }

  private async reportGround(): Promise<void> {
    const build = this.build;
    // Between two pictures the camera may have moved, so one that is empty is
    // not yet a failure.
    for (let looks = 0; ; looks++) {
      if (!(await this.settled())) return;
      const nothing = await this.showsNothing();
      if (build !== this.build) return;
      if (!nothing) break;
      if (looks === EMPTY_LOOKS) {
        fail('drawing', 'the ground is there, and the picture is empty');
        return;
      }
      await wait(1000);
    }
    tell('groundDrawn', this.graphics);
  }

  /**
   * The bare sky on the whole screen, though the camera looks down at the
   * ground. From inside a hillside, where a cave may put it, that is right.
   */
  private async showsNothing(): Promise<boolean> {
    const aimedAtGround = () => {
      const { longitude, latitude, height, pitch } = this.engine.getCamera();
      return pitch < STEEP && height > (this.engine.groundHeightIfDrawn(longitude, latitude) ?? Infinity);
    };
    if (this.suspended || !aimedAtGround()) return false;
    try {
      const empty = await showsOnly(await this.engine.captureImage(), SKY);
      return empty && !this.suspended && aimedAtGround();
    } catch {
      // A picture that cannot be read says nothing about what is on the screen.
      return false;
    }
  }

  /** Waits until the view is complete. False when this scene ended before that. */
  private async settled(): Promise<boolean> {
    const build = this.build;
    // Not at the first yes: a camera or source that has just changed is only
    // seen by the frames after it.
    for (let quiet = 0; quiet < 3;) {
      if (!this.suspended) this.session?.engine.requestRender();
      await wait(150);
      if (build !== this.build) return false;
      if (!this.suspended) quiet = this.engine.isSettled() ? quiet + 1 : 0;
    }
    return true;
  }

  // ---- lost graphics ----

  private onGraphicsLost(again: boolean): void {
    const camera = this.engine.getCamera();
    // Ends every wait on this scene. A scene that lost its graphics for good
    // looks settled too, and must not be reported as recovered.
    this.build++;
    this.groundAttached = false;
    if (!again) {
      fail('graphicsLost', 'lost again after the scene was rebuilt');
      // Not from inside the event of the canvas this removes.
      setTimeout(() => this.release(), 0);
      return;
    }
    tell('graphicsLost');
    if (this.suspended) this.onResume = () => this.rebuild(camera);
    else setTimeout(() => void this.rebuild(camera), 0);
  }

  private async rebuild(camera: Scene3DCameraState): Promise<void> {
    this.release();
    await this.start(camera);
    if (!this.groundAttached || !(await this.settled())) return;
    this.engine.reportContextRecovered();
    tell('graphicsRecovered');
  }

  private release(): void {
    this.lines = this.marks = undefined;
    this.wallsUrl = undefined;
    this.session?.release();
    this.session = undefined;
    this.container.replaceChildren();
  }

  // ---- the cave ----

  private async showCave(): Promise<void> {
    const { engine } = this;
    const { cave } = this.want();
    const build = this.build, number = ++this.caveNumber;
    const superseded = () => build !== this.build || number !== this.caveNumber;
    if (!cave) {
      this.clearCave();
      return;
    }
    this.caveOnItsWay = true;
    // Drawn again after a loss, a cave is not read again.
    if (this.loaded?.cave.id !== cave.id) {
      let lines: CaveLines;
      try {
        const answer = await fetch(cave.lines);
        if (!answer.ok) throw new Error(`HTTP ${answer.status}`);
        lines = (await answer.json()) as CaveLines;
      } catch (error) {
        if (superseded()) return;
        this.clearCave();
        fail('cave', error, { cave: cave.id });
        return;
      }
      if (superseded()) return;
      this.loaded = new LoadedCave(cave, lines);
      this.correction = this.want().correction;
      const ground = this.groundUnderCave();
      this.groundM = ground ?? 0;
      this.groundKnown = ground !== undefined;
      this.readFromM = Infinity;
    }

    // The ground under a cave is fine enough to stand on only once the camera
    // is near it, and where the camera has to go depends on that ground.
    for (let round = 0; ; round++) {
      const framed = this.frameCave;
      this.frameCave = false;
      if (framed) {
        engine.setCamera(this.caveView());
        if (!(await this.settled()) || superseded()) return;
      }
      const aimedAt = this.groundM;
      this.readGround();
      const drawn = this.groundKnown;
      if (drawn) {
        this.placeCave();
        this.loadWalls(cave);
      }
      if (framed && (!drawn || Math.abs(this.groundM - aimedAt) > 1)) this.frameCave = true;
      if (!(await this.settled()) || superseded()) return;
      this.readGround();
      if (drawn) this.placeCave();
      // Known only now, it is all still to be drawn.
      if (drawn === this.groundKnown && (!this.frameCave || round >= 3)) break;
    }
    this.caveOnItsWay = false;
    if (this.groundKnown) {
      this.reportCave();
      return;
    }
    this.frameCave = false;
    this.hideCave();
    tell('caveWaits', { cave: cave.id });
  }

  private clearCave(): void {
    this.loaded = undefined;
    this.caveOnItsWay = this.frameCave = false;
    this.hideCave();
  }

  private hideCave(): void {
    this.lines?.clear();
    this.engine.removeModel(WALLS);
    this.wallsUrl = undefined;
    this.engine.setCutawayFootprint(undefined);
  }

  private reportCave(): void {
    const { cave } = this.loaded!;
    tell('caveDrawn', {
      cave: cave.id,
      walls: !cave.walls ? 'none' : this.engine.modelStatus(WALLS) === 'loaded' ? 'drawn' : 'failed',
      ...(cave.standsOnGround ? { groundHeightM: this.groundM } : {}),
    });
  }

  /** Whoever waits for the scene to settle waits for them too. */
  private loadWalls(cave: Cave): void {
    this.wallsUrl = cave.walls ?? undefined;
    if (!cave.walls) this.engine.removeModel(WALLS);
    // The report says that they are missing.
    else this.engine.loadModel(WALLS, this.wallsOptions(cave.walls)).catch(() => {});
  }

  private wallsOptions(url: string) {
    return {
      url, anchor: this.loaded!.wallsAnchor(this.correction, this.groundM),
      placement: { absolute: true, offsetM: 0 }, visible: this.wallsShown(),
    };
  }

  /** Turned by hand, the line has left the walls behind. */
  private wallsShown(): boolean {
    return this.want().walls && this.correction.turnDegrees === 0;
  }

  private showParts(): void {
    this.lines?.setVisible(this.want().line);
    this.session?.engine.setModelVisible(WALLS, this.wallsShown());
  }

  /** Puts the loaded cave where the correction and the ground want it. */
  private placeCave(): void {
    const { engine, loaded } = this;
    if (!loaded) return;
    const { legs, surfaceLegs } = loaded.legs(this.correction, this.groundM);
    this.lines?.replace([...legs, ...surfaceLegs]);
    // The same address again only moves what is there. Walls of another turn
    // are left alone here: they are about to be replaced.
    if (this.wallsUrl && this.wallsUrl === loaded.cave.walls && engine.modelStatus(WALLS) !== 'failed') {
      this.loadWalls(loaded.cave);
    }
    this.showParts();
    // Legs above ground would widen the opening to where there is no cave.
    const footprint = caveFootprint(legs);
    engine.setCutawayFootprint(footprint);
    engine.setCameraFloorHeight(cameraFloorFor(footprint));
  }

  /** Undefined while no ground is drawn there that could be believed. */
  private groundUnderCave(): number | undefined {
    if (!this.loaded?.cave.standsOnGround) return 0;
    const { longitude, latitude } = this.loaded.pivot(this.correction);
    return this.engine.groundHeightIfDrawn(longitude, latitude);
  }

  /**
   * Reads the ground's height again, unless it was read from nearer before:
   * the ground is drawn coarser from far off, and a cave that followed it
   * there would move with every zoom.
   */
  private readGround(): void {
    const from = this.cameraDistance();
    if (from > this.readFromM) return;
    const ground = this.groundUnderCave();
    if (ground === undefined) return;
    this.groundKnown = true;
    this.groundM = ground;
    this.readFromM = from;
  }

  private cameraDistance(): number {
    if (!this.loaded) return Infinity;
    const camera = this.engine.getCamera(), { longitude, latitude } = this.loaded.pivot(this.correction);
    return Math.hypot(
      (camera.latitude - latitude) * 111_320,
      (camera.longitude - longitude) * 111_320 * Math.cos((latitude * Math.PI) / 180), camera.height - this.groundM);
  }

  /** Sets the cave on finer ground once the camera has come clearly nearer, or on the first there is. */
  private async standOnGround(): Promise<void> {
    const loaded = this.loaded;
    if (!loaded?.cave.standsOnGround || this.caveOnItsWay || this.cameraDistance() > this.readFromM * 0.8) return;
    const before = this.groundM;
    if (!(await this.settled()) || this.loaded !== loaded || this.caveOnItsWay) return;
    const waited = !this.groundKnown;
    this.readGround();
    if (!this.groundKnown) return;
    if (waited) {
      await this.showCave();
      return;
    }
    if (Math.abs(this.groundM - before) < LEAST_STEP_M) {
      this.groundM = before;
      return;
    }
    this.placeCave();
    this.reportCave();
  }

  private caveView(): Scene3DCameraState {
    const { engine, loaded, container } = this;
    const sphere = loaded!.sphere(this.correction, this.groundM);
    const screen = { width: container.clientWidth, height: container.clientHeight };
    return wholeCave(engine, sphere, screen, engine.getCamera().heading);
  }
}
