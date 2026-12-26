// What CesiumJS calls and the oldest WebViews this page is built for do not
// have. The build only rewrites syntax. Without these, Chrome before 110 and
// Safari 15 fail while the scene is being made. page_check.mjs takes away
// everything newer than those browsers, so a CesiumJS that wants more shows.
Object.hasOwn ??= (object: object, key: PropertyKey) => Object.prototype.hasOwnProperty.call(object, key);

if (!Array.prototype.toSorted) {
  Object.defineProperty(Array.prototype, 'toSorted', {
    configurable: true, writable: true,
    value<T>(this: T[], compare?: (a: T, b: T) => number) {
      return [...this].sort(compare);
    },
  });
}

export {};
