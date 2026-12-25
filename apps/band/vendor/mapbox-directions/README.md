# Roundabout icon

Unmodified `src/svg/roundabout.svg` from https://github.com/mapbox/directions-icons/tree/9016ba92176cf1a8207cc1c4005b951fe49d59cb (CC0-1.0). License ships in `src/common/mapbox-directions-LICENSE.txt`.

Offline generation uses the existing maneuver script: a neutral circulation symbol, white without an exit number. With an exit number 1–12 from the provider the symbol is thin and blue (#63b3ff) and the number white. All are 38 px in the same 44×56 transparent PNG. There is no right-exit arrow and no assumption that exit 2 means straight. Unknown exits use the unnumbered symbol. Other maneuver icons remain Google Material Icons Round.

Directional `roundabout_straight.svg`, `roundabout_left.svg`, and `roundabout_right.svg` are unmodified files from the same pinned CC0 source. They are rasterized white into the same 44x56 footprint and selected only for a geometry-derived relative direction; no exit number is overlaid. Full return uses the existing Material U-turn icon. Neutral numbered artwork remains the fallback when geometry is insufficient.

Without a number the symbols get a rounded outline of 0.8 units in their own colour. This
preserves the upstream path while matching the Material arrows' roughly four-pixel stem.
