# Local city maps

RAYN draws the home map from a shared vector archive. The web version embeds the bytes in `Web/src/atlas-data.js` so the web directory and the single-file build both work independently. The tvOS asset is `RAYN/Resources/Assets.xcassets/WeatherAtlas.dataset/WeatherAtlas.bin`.

The city card uses the selected location's reported temperature. Surrounding labels are geographic references. The basemap contains no weather observations and there are no administrative boundaries.

## Source and processing

The map is derived from [Natural Earth](https://www.naturalearthdata.com/), [public domain](https://www.naturalearthdata.com/about/terms-of-use/). These are the precise 1:10 million vector layers used for this archive. The generator checks the SHA-256 of every input before opening it.

| Layer | Version | Use |
| --- | --- | --- |
| [Land](https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_land.zip) | 5.1.1 | Mainland, islands and coastlines |
| [Lakes](https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_lakes.zip) | 5.0.0 | Inland water |
| [Rivers and lake centerlines](https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_rivers_lake_centerlines.zip) | 5.0.0 | River features only |
| [Urban areas](https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_urban_areas.zip) | 4.1.0 | Built-up areas of at least 65 km² |
| [Roads](https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_roads.zip) | 5.0.0 | Major routes, excluding ferries |
| [Populated places](https://naturalearth.s3.amazonaws.com/10m_cultural/ne_10m_populated_places.zip) | 5.1.2 | 7,342 named settlements and label priorities |

The build simplifies paths before clipping, quantizes the result and stores localized settlement names. OpenCC converts mixed-script labels to simplified Chinese at build time. The generator documents its correction to the Changping label. The original archives and build tools are unnecessary at runtime.

## Verify or reproduce

Run the offline consistency check from the repository root with Python 3. It compares the entire web module to the tvOS asset and prints the binary's SHA-256.

```sh
python3 Scripts/Atlas/generate.py --check
```

To regenerate both copies, use Python 3.12 with the pinned build dependencies. The reference build used GEOS 3.14.1 from the Shapely wheel. The cache can also be populated by placing the six linked ZIP files in it before running the generator.

```sh
python3.12 -m venv /tmp/rayn-atlas-env
/tmp/rayn-atlas-env/bin/python -m pip install -r Scripts/Atlas/requirements.txt
/tmp/rayn-atlas-env/bin/python Scripts/Atlas/generate.py --cache /tmp/rayn-atlas-sources
python3 Scripts/Atlas/generate.py --check
node --test Web/test/atlas.test.js
```

If a public download changes, review its version and terms and compare the old and new geometry before updating the expected digest. To inspect a candidate without replacing the bundled copies, pass `--binary /tmp/WeatherAtlas.bin --web /tmp/atlas-data.js`.

## Archive layout

The eight ASCII bytes `RAYNATL1` precede 4,051 little-endian UInt32 offsets. The 90×45 grid starts at −180° longitude, −90° latitude. Cells span 4° each, from west to east and then south to north. Bytes from offset `i` up to offset `i+1` hold the records for cell `i`. The final offset equals the file length.

Each record begins with a one-byte type. The coordinates inside each cell run from 0 to 4,096 inclusive, increasing east and north. Divide by 1,024 and add the cell origin to recover degrees.

| Type | Contents |
| --- | --- |
| 1, 2, 3 | Closed land, built-up area or lake ring |
| 4, 7 | River or major river polyline |
| 5, 6 | Road or major highway polyline |
| 8 | Settlement |

Paths use an unsigned LEB128 point count followed by ZigZag-encoded LEB128 x and y deltas. Each path starts at cell-local (0, 0). Fill rings by layer using the even–odd rule, omit tile-edge segments from the coast stroke and close the final edge when drawing.

Settlements store two little-endian UInt16 coordinates, a one-byte priority (lower comes first), a one-byte string length and that many UTF-8 bytes. NUL separators delimit English, simplified Chinese, traditional Chinese, Japanese and Korean names. Missing traditional names fall back to simplified Chinese. Other empty translations use English.
