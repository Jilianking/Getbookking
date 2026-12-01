# Resources page recordings

Tools for filming the clips on `/resources` (the hub and guides in `web/marketing/resources*`).
Each guide section has an **iPhone** clip (iOS Simulator) and a **Web** clip (the web app at `/app`),
recorded in a demo shop, cut and zoomed with Apple's video framework, then copied into
`web/marketing/assets/resources/`.

Everything temporary goes in `work/` (git ignores it): raw recordings, frames, renders, and the
signed-in browser profile. **Never commit `work/`**, since the profile holds the demo login.

Needs: Xcode (Simulator + `swiftc`), Node, and the project's Playwright (`npm install` at the repo root).
If Playwright lives somewhere else, set `PLAYWRIGHT_MODULE=/path/to/playwright/index.mjs`.

## 1. Build the tools (once)

```bash
./build-tools.sh
```

## 2. Record the iPhone app

1. Open the app in the Simulator and sign in to a demo shop (see `scripts/README-demo-accounts.md`).
   Northline Tattoo has the best Messages and Payments data.
2. Clean status bar:
   ```bash
   xcrun simctl status_bar booted override --time "9:41" --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --dataNetwork wifi
   ```
   Relaunch the app (`xcrun simctl terminate booted com.jilianking.getbooking && xcrun simctl launch booted com.jilianking.getbooking`) to clear a "◀ Safari" back label.
3. Record, do the flow in the Simulator, stop:
   ```bash
   ./sim-rec-start.sh ios-inbox     # runs until stopped
   ./sim-rec-stop.sh
   ```
4. Afterwards: `xcrun simctl status_bar booted clear`.

The Simulator only writes a frame when the screen changes. That's fine, because `vidtool` samples it at a steady 30 fps.

## 3. Record the web app

1. Start the local marketing site (`marketing-site` in `.claude/launch.json`, port 4001).
2. Open the recording window and sign in there once (it stays signed in, in `work/web-profile`):
   ```bash
   node web-launch.mjs "http://localhost:4001/login.html?next=app.html"   # leave running
   node web-fill-email.mjs demo-northline@getbookking.com                   # optional: fills the email
   ```
3. Put the page where the clip starts (`node web-shot.mjs http://localhost:4001/app/messages` navigates and saves `work/shot.png`).
4. Record a scripted flow. Steps live in `steps/<name>.mjs` and use a visible fake cursor:
   ```bash
   node web-rec.mjs web-text steps/web-text.mjs
   ```
   Helpers inside a steps file: `h.click(selector)`, `h.moveTo(selector)`, `h.type(text, delayMs)`, `h.wait(ms)`.
   `node web-run.mjs "<js>"` runs a line of JavaScript in the page (handy for resetting state between takes).

## 4. Cut, zoom and export

Find cut points with a contact sheet of the raw video:

```bash
./frames.sh work/raw/ios-inbox.mov    # then open work/frames/raw-ios-inbox-sheet.jpg
```

Each clip has a spec in `specs/<name>.json`:

```json
{
  "input": "../work/raw/ios-inbox.mov",          // a .mov, or a work/rawweb/<name> folder
  "output": "../work/out/ios-text.mp4",
  "poster": "../work/out/ios-text.jpg",
  "width": 786, "height": 1706, "bitrate": 1800000,
  "segments": [                                  // source seconds, joined in order
    {"start": 0.3, "end": 1.9},
    {"start": 1.9, "end": 6.9, "speed": 5},      // speed up idle bits
    {"input": "../work/raw/ios-reply.mov", "start": 0, "end": 2.6, "hold": 1.6}  // another file; hold last frame
  ],
  "zoom": [ {"t": 0, "x": 0, "y": 0, "w": 1}, {"t": 4.8, "x": 0.5, "y": 0.46, "w": 0.5} ],  // output seconds; crop = top-left + width (0..1)
  "posterAt": 1.4
}
```

- **Web clips:** bake zooms into the spec, since the desktop layout has margins so nothing gets cut.
- **iPhone clips:** keep `"zoom"` at full frame. Edge-to-edge screens get clipped if you zoom in the video.
  Instead, zoom the phone on the page with `data-zoom='[[start, end, scale, originX%, originY%]]'` on the `<video>`
  (see `build-pages/pages.py`). `zoom_page` in the iPhone specs keeps the original timing notes.

Render, preview and copy into the site:

```bash
./render.sh                 # every spec
./render.sh ios-text        # one clip; contact sheet in work/frames/ios-text-sheet.jpg
```

## 5. Rebuild the pages

The three pages are generated from `build-pages/pages.py` (content) and `build-pages/shell.py`
(pulls the site nav and footer from `web/marketing/messaging.html`):

```bash
python3 build-pages/pages.py
```

When you change `assets/resources.css` or `assets/resources.js`, bump the `?v=` numbers in `shell.py` so browsers pick up the change.

## What demo shops can't do

- Sending texts and creating deposit/pay links fail in demo shops, so clips stop just before **Send** or **Create link**.
- Northline has no Instagram threads, so the Instagram section uses the HTML mocks in `web/marketing/resources/demos/`
  (driven by `assets/resources-demo.js`).
- Tap to Pay uses Apple's official video in `web/marketing/assets/tap-to-pay/`. Show it on its own, not inside a phone frame.
- Claude can't type the demo password. Sign in yourself in the Simulator and the recording window.
