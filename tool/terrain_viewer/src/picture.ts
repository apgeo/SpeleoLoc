/** Small enough to read at once; whatever covers a hundredth of the picture still shows. */
const SIDE = 32;
/** Of 255, for what scaling and encoding do to a colour. */
const TOLERANCE = 3;

/** Whether a picture holds this colour, written #rrggbb, and nothing else. */
export async function showsOnly(picture: Blob, colour: string): Promise<boolean> {
  const image = await createImageBitmap(picture);
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = SIDE;
  const context = canvas.getContext('2d')!;
  context.drawImage(image, 0, 0, SIDE, SIDE);
  image.close();
  const { data } = context.getImageData(0, 0, SIDE, SIDE);
  const wanted = [1, 3, 5].map((at) => parseInt(colour.slice(at, at + 2), 16));
  return data.every((value, i) => i % 4 === 3 || Math.abs(value - wanted[i % 4]) <= TOLERANCE);
}
