# Map data

`vancouver.glb`, `vancouver.json` and `roads.json` are generated from OpenStreetMap by the scripts in
`tools/`. Don't edit them by hand: change the scripts and regenerate.

Map data © OpenStreetMap contributors. These files are derived from OpenStreetMap and are
available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/).

## Regenerate

```
pip install -r tools/requirements.txt
curl -LO https://download.bbbike.org/osm/bbbike/Vancouver/Vancouver.osm.pbf
python3 tools/osm_extract.py Vancouver.osm.pbf build/osm_raw.pkl
python3 tools/build_city.py build/osm_raw.pkl map
python3 tools/make_races.py build/osm_raw.pkl map/vancouver.json races/blitz.json
python3 tools/make_props.py
```

Then open the project in Godot so it re-imports `vancouver.glb`.

## What's in them

- **vancouver.glb**: the city in 400 m chunks. Each chunk has up to four layers:
  `ground` (land, streets, sidewalks, parks, beaches, seawall), `bld` (buildings),
  `bridge` (decks, railings, piers) and `marks` (lane lines). Node names ending in `-col`
  get collision from Godot's importer.
- **vancouver.json**: trees, landmark positions and footprints, street names (for the HUD
  and for resetting the car onto a road), neighbourhoods, the spawn point and the map
  bounds.
- **roads.json**: the street graph for traffic: junctions (with traffic lights and stop
  signs from OSM) and street segments with lane counts, one-way flags and widths.
- **props.json**: newspaper boxes, mailboxes, bins, hydrants, parking meters and signs
  (kind, x, z, direction, colour), from `tools/make_props.py`.

Coordinates are metres with x = east, y = up and z = south, with (0, 0) fixed at
latitude 49.289, longitude -123.1265. The area covered is latitude 49.262 to 49.317 and longitude -123.1655 to -123.095:
downtown, the West End, Stanley Park, Gastown, Chinatown, Yaletown, False Creek, Granville
Island and the south shore of False Creek.
