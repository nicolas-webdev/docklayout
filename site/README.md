# Download page

One page in English and Japanese, for GitHub Pages. No framework, no build step beyond copying the artwork, and no request to any other server.

```sh
scripts/build-site.sh                        # → dist/site
python3 -m http.server -d dist/site          # look at it
node --test Tests/site/site.test.js          # use it in headless Chrome
```

- `dock.js` draws the Dock that visitors can switch and rearrange. Its tiles are made up for the page. Don't add real app icons.
- Change both `index.html` and `ja/index.html`. Menu names must match the app's strings in `Sources/DockLayoutApp/Resources`.
- `lilita-one.woff2` is the Latin subset of Lilita One from Fontsource 6.0.0, under the [SIL Open Font License](lilita-one-OFL.txt).
- To publish, run the **Download page** workflow by hand on `main`. The Pages source must be set to GitHub Actions once in the repository settings.
