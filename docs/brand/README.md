# RubberDock brand kit

RubberDock saves and switches macOS Dock layouts. A yellow rubber duck rides a cobalt ripple in the public artwork.

| Asset | Use |
| --- | --- |
| [Wide hero](hero-wide.svg), [compact hero](hero-compact.svg) | README artwork. Use the 838 × 282 wide composition by default and the 600 × 309 stacked composition at viewport widths up to 600 px. |
| [Duck mark](mark.svg), [small duck](mark-small.svg) | Transparent standalone artwork. The small variant retains the raised tail, head, and bill in a simpler silhouette. |
| [Light lockup](lockup-light.svg), [dark lockup](lockup-dark.svg) | Transparent 296 × 54 horizontal lockups for light and dark surfaces. |
| [Avatar PNG](avatar.png), [editable SVG](avatar.svg) | 512 × 512 avatar. The duck fits within a circular crop. |
| [Share card PNG](share.png), [editable SVG](share.svg) | 1200 × 630 share card. Suggested alt text is “RubberDock. Save and switch your macOS Dock layouts.” |
| [16 px favicon](favicon-16.png), [32 px favicon](favicon-32.png) | Transparent small-duck exports. Use each at its native size. |

## Placement and exports

Use the full mark at 48 px and larger. Use the small duck at tab sizes and the compact lockup at 160 px wide and larger. Give the standalone duck at least the width of its bill as clear space.

Use the complete SVG viewBox when exporting. Export the avatar at 512 × 512 and the share card at 1200 × 630 with their cobalt backgrounds. For favicons, fit the small duck proportionally inside a transparent 16 × 16 or 32 × 32 canvas and center it. Rasterize directly at each size so the bill and tail retain their shape.

The Mac app icon is drawn from the same marks by [`scripts/make-icon.swift`](../../scripts/make-icon.swift) during the build: the full duck on cobalt, and the small duck at 16 and 32 px.

## Artwork and type

The duck, ripple, and accompanying graphics are original vector artwork. The wordmark uses custom-spaced outlines of Lilita One by Juan Montoreano from the [pinned Google Fonts source](https://github.com/google/fonts/tree/659809eda7ec80537c26fcc286990c183a71dab0/ofl/lilitaone). The upstream [SIL Open Font License 1.1](https://github.com/google/fonts/blob/659809eda7ec80537c26fcc286990c183a71dab0/ofl/lilitaone/OFL.txt) covers the font. The finished artwork is distributed under the [repository’s MIT license](../../LICENSE). Each SVG is self-contained and uses paths for all lettering.
