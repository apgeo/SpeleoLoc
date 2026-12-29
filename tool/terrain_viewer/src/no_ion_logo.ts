// CesiumJS puts the logo of the Cesium ion service on every scene that has no
// logo of its own. The page asks nothing of that service, and the logo would
// tell a caver otherwise. The credits of ground and maps are not touched, and
// CesiumJS stays named among the app's licences.
import { CreditDisplay, type Credit } from 'cesium';

// Empty is what its setter takes for "none", which its type leaves out.
CreditDisplay.cesiumCredit = undefined as unknown as Credit;
