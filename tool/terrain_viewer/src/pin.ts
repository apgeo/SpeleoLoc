// The mark on an entrance: a picture, since that is all the engine asks for.
const pins = new Map<boolean, string>();

export function pin(isMain: boolean): string {
  let url = pins.get(isMain);
  if (!url) {
    const radius = isMain ? 12 : 9, side = 2 * radius + 6;
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = side;
    const c = canvas.getContext('2d')!;
    c.arc(side / 2, side / 2, radius, 0, 2 * Math.PI);
    c.fillStyle = isMain ? '#e8b13a' : '#f4f4f4';
    c.fill();
    c.lineWidth = 4;
    c.strokeStyle = '#1c1c1c';
    c.stroke();
    url = canvas.toDataURL();
    pins.set(isMain, url);
  }
  return url;
}
