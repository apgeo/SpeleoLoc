import './older_webviews.ts';
import './no_ion_logo.ts';
import './page.css';
import { fail, PROTOCOL, tell, type Command } from './protocol.ts';
import { TerrainScene } from './scene.ts';

declare global {
  interface Window {
    speleolocTerrain?: { receive(text: string): void; scene: TerrainScene };
    speleolocTerrainTooOld?: boolean;
  }
}

const scene = new TerrainScene(document.getElementById('scene')!);

function carryOut(command: Command): void | Promise<void> {
  switch (command.type) {
    case 'open': return scene.open(command);
    case 'setCave': return scene.setCave(command.cave);
    case 'setEntrances': return scene.setEntrances(command.entrances);
    case 'setPictureLayer': return scene.setPictureLayer(command.layer);
    case 'setMap': return scene.setMap(command.map);
    case 'setSurface': return scene.setSurface(command.mode);
    case 'setCaveParts': return scene.setCaveParts(command.walls, command.line);
    case 'setCorrection': return scene.setCorrection(command);
    case 'flyTo': return scene.flyTo(command);
    case 'setQuality': return scene.setQuality(command.quality);
    case 'suspend': return scene.suspend();
    case 'resume': return scene.resume();
  }
}

async function receive(text: string): Promise<void> {
  try {
    const command = JSON.parse(text) as Command & { v: number };
    if (command.v !== PROTOCOL) throw new Error(`protocol ${command.v}, not ${PROTOCOL}`);
    await carryOut(command);
  } catch (error) {
    fail('page', error);
  }
}

if (!window.speleolocTerrainTooOld) {
  window.speleolocTerrain = { receive: (text) => void receive(text), scene };
  tell('ready');
}
