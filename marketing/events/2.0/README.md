# Passport Launch Week artwork

| [Event media](https://developer.apple.com/help/app-store-connect/reference/in-app-events/in-app-event-media-and-audio-specifications/) | Opaque sRGB PNG |
| --- | --- |
| [Card](card.png) | 2560 × 1440 |
| [Details page](detail.png) | 1440 × 2560 |

A gold globe on a pine passport sits beside a perforated stamp showing a sailboat below a snowy peak. Both compositions leave space for Apple's text. The globe and chart use the app's [Natural Earth data](../../../licenses/NATURAL-EARTH.md). All other artwork is drawn in [render.mjs](render.mjs).

Run `node marketing/events/2.0/check.mjs` from the repository root to check both files against the [manifest](manifest.json) and validate [copy](../../../metadata/events/2.0/en-US.json) lengths. See the [launch notes](../../../metadata/events/2.0/README.md) before use.

To redraw both PNGs locally with Node 24, run the following from this directory. Review any changed bytes before updating the manifest.

```sh
npm install --prefix . --no-save --no-package-lock --ignore-scripts sharp@0.35.6
node render.mjs
```
