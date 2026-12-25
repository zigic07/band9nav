# Google Material Icons Round

Source: https://github.com/google/material-design-icons/tree/0cbb08816df07faaae3dca060d4ebb10b66c214f/src/maps

The six SVGs are unmodified upstream `materialiconsround/24px.svg` files. The Apache-2.0 license ships in `src/common/material-icons-LICENSE.txt` and inside the RPK.

BlueBandMap modifications: tint white, crop to the glyph, scale its longer side to 38 px, centre inside a transparent 44x56 RGBA PNG. Geometry is not redrawn. Mapping: straight, turn_left, turn_right, u_turn_left, roundabout_right (generic roundabout instruction, not an exit number), place (arrival).

The roundabout_right artwork is retained only as historical source. Navigation uses the neutral numbered symbol documented in ../mapbox-directions/README.md, because a generic roundabout instruction does not specify a right turn.

Normal builds use the checked-in PNGs; no new runtime or build dependency. For offline artwork regeneration, run `node scripts/generate-maneuvers.cjs` with `@napi-rs/canvas@0.1.100` available to Node. The script also exports `drawManeuvers`, which draws the same pictures on any canvas, such as the one of a browser: the checked-in PNGs come from headless Chrome.

`marker-disc.png`, the rider's place, is drawn by the same script and has no outside source.
