# RAYN artwork

[Icon.svg](Icon.svg) and [TopShelf.svg](TopShelf.svg) are original vector sources. The app bundles their PNG exports in [AppIcon.brandassets](../../RAYN/Resources/Assets.xcassets/AppIcon.brandassets). Xcode needs only the checked-in exports.

The icon has three layers. The background is opaque, the sun has a separate parallax plane, and the foreground combines a cloud with three diagonal rain strokes. Keep the letterforms in the static Top Shelf image as paths. The standard image uses a center crop of the wide composition.

| Asset | 1× | 2× |
| --- | --- | --- |
| Small icon | 400 × 240 | 800 × 480 |
| Large icon | 1280 × 768 | — |
| Top Shelf | 1920 × 720 | 3840 × 1440 |
| Wide Top Shelf | 2320 × 720 | 4640 × 1440 |

The website uses a square crop of the same artwork for the [touch icon](../../Web/assets/icon-180.png) and the [web app manifest](../../Web/manifest.webmanifest). The 180, 192 and 512 pixel PNGs have opaque backgrounds for the system mask. The [tab icon](../../Web/assets/icon.svg) uses a closer crop with rounded corners. The single-file HTML builds include the tab icon and omit the installation links.

To change the artwork, edit the SVGs and run the following commands from the project root. Exporting requires Inkscape 1.4 and Ruby. Set `INKSCAPE` to an absolute executable path when it is outside `PATH`.

```sh
ruby Scripts/Artwork/export.rb
ruby Scripts/check-project.rb
```

The project check reads the tvOS asset metadata and verifies dimensions, scale, PNG type, block checksums, decoded lengths and nonempty foreground alpha. Run `npm --prefix Web test` to check the linked web icons and the manifest. After exporting, check parallax, overlap and cropping in the tvOS launcher. See Apple’s [app icons](https://developer.apple.com/design/human-interface-guidelines/app-icons), [Top Shelf](https://developer.apple.com/design/human-interface-guidelines/top-shelf) and [asset catalog formats](https://developer.apple.com/library/archive/documentation/Xcode/Reference/xcode_ref-Asset_Catalog_Format/BrandAssetsType.html).
