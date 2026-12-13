# Project provenance

**QHWORK** created and maintains **RAYN Weather**. The canonical repository is [qh-work/RAYN](https://github.com/qh-work/RAYN) and the public GitHub identity is [@qh-work](https://github.com/qh-work). This record uses the creator's established project identity. It does not publish or assert a legal name.

| Record | Value |
| --- | --- |
| First public commit | [`7120e4b0cfcfcc3977d2ae4d1d1bf41963babf4a`](https://github.com/qh-work/RAYN/commit/7120e4b0cfcfcc3977d2ae4d1d1bf41963babf4a) |
| First public commit time | `2026-08-16T15:20:08+08:00` |
| Signed provenance tag | [`provenance-2026-08-17`](https://github.com/qh-work/RAYN/tree/provenance-2026-08-17) |
| Commit referenced by the tag | `8ecf2a774281fcc74d54831f07465b59daeb0468` |
| SSH signing key fingerprint | `SHA256:uEVPl4fz1ZCImZqbTbkfTAyqnhcq6QdcQiGzSleVnfs` |

The [MIT License](LICENSE) grants broad permission to use the project while retaining the copyright and permission notice. Contributions by other authors remain attributable through [Git history](https://github.com/qh-work/RAYN/commits/) and pull requests. See [Authors](AUTHORS.md) and [Notices and attribution](NOTICE.md).

## Verify the original record

With the annotated tag available locally, run both commands from the repository root. They check the tag and the specific provenance commit against the SSH public key in [`.github/allowed_signers`](.github/allowed_signers).

```sh
git -c gpg.format=ssh \
  -c gpg.ssh.allowedSignersFile=.github/allowed_signers \
  verify-tag provenance-2026-08-17

git -c gpg.format=ssh \
  -c gpg.ssh.allowedSignersFile=.github/allowed_signers \
  verify-commit 8ecf2a774281fcc74d54831f07465b59daeb0468
```

GitHub can associate the signing key with the `qh-work` account and display a **Verified** badge. The signature covers the object being checked. Verify later commits and release tags individually.

## Third-party files in this repository

**Home maps.** The [atlas generator](Scripts/Atlas/generate.py) derives a local vector archive from six [Natural Earth public-domain layers](https://www.naturalearthdata.com/about/terms-of-use/) at 1:10 million scale. It simplifies and clips geometry, encodes localized place names and writes the same bytes to the [tvOS asset](RAYN/Resources/Assets.xcassets/WeatherAtlas.dataset/WeatherAtlas.bin) and the [base64 web module](Web/src/atlas-data.js). The [build notes](Scripts/Atlas/README.md) list the inputs and versions. Run `python3 Scripts/Atlas/generate.py --check` to verify the two copies offline.

**Lunar surface.** NASA Goddard Space Flight Center rendered [*Full Moon*](https://images.nasa.gov/details/GSFC_20171208_Archive_e000868) using Lunar Reconnaissance Orbiter data from LOLA and LROC. The [medium JPEG](https://images-assets.nasa.gov/image/GSFC_20171208_Archive_e000868/GSFC_20171208_Archive_e000868~medium.jpg) is stored unchanged in the [Apple TV asset catalogue](RAYN/Resources/Assets.xcassets/MoonSurface.imageset/MoonSurface.jpg) and [web assets](Web/assets/moon.jpg). Each client fits this visualization to the lunar disk and renders the illumination locally.

**Lunar event reference.** The [US Naval Observatory's 2026 phase response](https://aa.usno.navy.mil/api/moon/phases/year?year=2026) contains 50 principal lunar phases with times in UTC. The [JSON fixture](Scripts/Fixtures/usno-phases-2026.json) is read by the [Swift](Scripts/Checks/LunarChecks.swift) and [web](Web/test/ephemeris.test.js) test suites. The apps calculate phases at runtime using the method described in [Data sources](docs/DATA_SOURCES.md#astronomy).

**Web typography.** [Inter](https://github.com/rsms/inter) comes from [`@fontsource-variable/inter` 5.3.2](https://www.npmjs.com/package/@fontsource-variable/inter/v/5.3.2). The package files `files/inter-latin-wght-normal.woff2` and `LICENSE` are copied unchanged as [`Web/assets/inter.woff2`](Web/assets/inter.woff2) and [`Web/assets/Inter-OFL.txt`](Web/assets/Inter-OFL.txt).

### SHA-256 checksums

| Repository file | SHA-256 |
| --- | --- |
| `WeatherAtlas.bin` | `fa53d1eeda0d854b27a9ce087907b8946e51825c38ee9001e3315fd2a230261b` |
| `Web/src/atlas-data.js` | `08abb32a8c9bd16df5f228942f9e1b46a8b499df2fbf1a777d9cf77d9ddd751b` |
| Both lunar JPEGs | `d377d9f55ad9877ae2f7e67489ed19aa97251147897e4fface5664eceb00cdb5` |
| `Scripts/Fixtures/usno-phases-2026.json` | `4732182fad44c91fc82564481b0a5f33efbd89b422236d3fc3bd874cc82fc4fc` |
| `Web/assets/inter.woff2` | `7607354f1c7c3affaa83d5efbc70b35528d5f4a9d2976f5537c21a5ffc9caa90` |
| `Web/assets/Inter-OFL.txt` | `3b0a5fca3d17942cde889069889dedbbbd075e9b599968c82a95f4d944e9b345` |

## Captures and offline preview

The [tvOS media archive](docs/media/README.md) records the public-city captures from earlier builds. Current conditions change each time a live client refreshes.

The separate web preview uses timestamped Open-Meteo data for six public cities and a New York radar replay combining NOAA/NWS imagery and a Natural Earth coastline. The [standalone builder](Web/tools/standalone.js) takes that snapshot as an external input. The snapshot and generated HTML files are excluded from the published source tree. Keep the [provider credits](NOTICE.md) with any redistributed preview.
