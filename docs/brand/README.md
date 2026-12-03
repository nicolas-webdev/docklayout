# RubberDock brand kit

RubberDock saves and switches macOS Dock layouts. The mark carries over the three tiles and open shelf from the menu bar glyph. The shelf bends under the middle tile to give the name a physical detail.

| Asset | Use |
| --- | --- |
| [Mark](mark.svg), [monochrome mark](mark-mono.svg) | Standalone symbol. Use the color version on white or Ice, and recolor the mono artwork as a unit for a one-color application. |
| [Light lockup](lockup-light.svg), [dark lockup](lockup-dark.svg), [fallback](lockup-fallback.svg) | Horizontal wordmark and symbol. Use the transparent lockups on light and dark surfaces respectively. The fallback carries its own Ice background. |
| [Share card PNG](share.png), [editable SVG](share.svg) | 1200 × 630 social or launch image. Suggested alt text is “RubberDock. Save and switch your macOS Dock layouts.” |
| [Avatar PNG](avatar.png), [editable SVG](avatar.svg) | 512 × 512 square. The artwork also fits inside a circular crop. |
| [16 px preview](favicon-16.png), [32 px preview](favicon-32.png) | Compact PNGs for tabs and small surfaces. Use each at its native size. |

## Color and placement

| Color | Hex | Use |
| --- | --- | --- |
| Pine | `#102E27` | Light-surface wordmark and shelf. Dark background. |
| Ice | `#F1FCF5` | Dark-surface wordmark and shelf. Fallback background. |
| Mint | `#8DF2B5` | Middle tile on dark surfaces. Share card panel. |
| Green | `#007347` | Middle tile on light surfaces. |

Leave at least one side tile's width of clear space around the visible artwork. Use the lockup at 160 px wide or larger and the standalone mark at 24 px wide or larger. Use the small PNGs at 16 and 32 px. On a plain light or dark surface, choose the matching lockup. On a photo or a variable background, use the fallback.

## Editing and exports

Open the SVGs in a vector editor to edit the shelf, tiles, and outlined lettering. Export the whole page for the avatar and share card to retain their margins. Keep the share card at 1200 × 630 and the avatar at 512 × 512. For a small icon, use the Ice and Mint mark from the avatar. Fit its 96 × 72 drawing area to the full width of a Pine square, center it vertically, and rasterize at the target size. The SVGs need no linked fonts, images, or scripts.

The shelf and tiles are original vector artwork derived from [the project’s menu bar glyph](../../Sources/DockLayoutApp/Support.swift). The wordmark and share copy use custom-spaced outlines from Bricolage Grotesque by the Bricolage Grotesque Project Authors. The [pinned font source](https://github.com/google/fonts/tree/f2b2c93db528b83e98aba39a5d17ca0decd5ca63/ofl/bricolagegrotesque) carries the [SIL Open Font License 1.1](https://github.com/google/fonts/blob/f2b2c93db528b83e98aba39a5d17ca0decd5ca63/ofl/bricolagegrotesque/OFL.txt). The finished artwork is distributed under the [repository’s MIT license](../../LICENSE). No font files are included.
