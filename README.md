# ReelRenderer

ReelRenderer is the video renderer of [Sill](https://github.com/Saffsanity/sill), the free, open-source app by Noah
Saffer that streams individual Mac app windows to iPhone and iPad ([getsill.app](https://getsill.app)). It draws every
frame of a film in code (devices, type, the app icon, the sill line, the glow, a drawn pointer and touch dots) around
clips and stills of the real app: SwiftUI scenes rendered with `ImageRenderer` and composed with Core Graphics and
Core Image, written as 1080p60 H.264 with AVFoundation and Apple's software encoder, and, when asked, in HDR as well
(HDR, below). It synthesises the score and
checks what it delivers. The type is drawn as glyph outlines at the exact positions the motion gives it, and
`typecheck` measures every glyph of every frame against its path (The type, below).

Apple frameworks only: SwiftUI, Core Graphics, Core Text, Core Image, Metal, AVFoundation and AVAudioEngine. No ffmpeg, no
Homebrew, no downloaded music or artwork.

## What it made

- **Sill's launch video**, the sizzle reel (v3.1, 2026-09-27): 83.2 s, 35 shots on a 150 BPM grid. It is the
  renderer's default cut.
- **The update video for Sill 0.6** (`REEL=060`, November 2026), described in The 0.6.0 update video, below.

The films' footage, the delivered films and their shot lists (the films' design documents) are not in this repository
(Sill's scenes and footage, below). With the placeholders, every shot of the launch video renders without them.

## Requirements

- A Mac with macOS 14 or later, and Xcode with Swift 5.9 or later: all `Package.swift` asks for. ReelRenderer has
  only been built and rendered on macOS 27 with Xcode 27, on Apple silicon (an M2 Pro: the times below are its).
- Nothing else: no package dependencies, nothing to install. The type's fonts (the system font, and macOS's own
  fallback fonts for Chinese, Japanese and Korean) come with macOS.

## Build and run

```
swift build -c release                     # about 30 s; warns of CIColorKernel's deprecation and 8 needless trys (Reel060.swift)
swift Scripts/placeholders.swift work      # stand-in inputs, so any shot renders (below)
taskpolicy -c utility .build/release/ReelRenderer stills out/reel 1.0 75.2 80.5      # PNG frames at reel times
taskpolicy -c utility .build/release/ReelRenderer render --from 78.4 --to 82.0 --out out/reel/duo.mp4
swift Scripts/check.swift info out/reel/duo.mp4                 # duration, size, rate, frames
```

The commands (`main.swift` has them all):

| Command | What it does |
|---|---|
| `render [--out f.mp4] [--from s] [--to s] [--frames dir --every n] [--no-video]` | the silent film, or a part of it; prints each clip's reads |
| `render … --hdr [--peak 1000]` | the same film in HDR (HDR, below) |
| `hdrtest [--out f.mp4]` | the HDR output's own check: the light in a frame against the nits its scene asked for; with `--out`, in an encoded film too; exit 1 if one is off |
| `light <movie\|drawn> [--from s] [--to s] [--every n] [--at t,x,y,w,h]…` | how bright a film is, in nits: its brightest pixel and whole frame, and any part of it (HDR) |
| `hdr-encode <out.mp4> --size WxH [--peak n] [--megabits n] [--fps n] [--count n] [--no-video]` | an HDR film from the frames another program draws (HDR) |
| `hdr-label <movie> [<pixel>,<frame>]` | the brightest pixel and frame an HDR film says it has: shown, or written (HDR) |
| `stills <dir> <t>… [--hdr]` | full frames at reel times, as PNG, with the film's grain and dither; with `--hdr`, 16-bit PNG in PQ |
| `score <out.m4a> [--wav out.wav]` | the score, synthesised (two passes, normalised) |
| `mux <silent.mp4> <score.wav> <out.mp4>` | the film with its score |
| `finalize [--cover p.png [--poster-out p.jpg]] <movie>…` | no video edit list, cover art, `moov` first |
| `verify <movie> [<silent>]` | format, colour, frame timing, edit lists, audio levels and the silence, the true-black frame and the hero frame |
| `sheet <movie> <out.png>` | the contact sheet, one tile per shot |
| `icon-check <reference.png> <out.png>` | the drawn icon against a render of Sill's `design/AppIcon.svg` |
| `typecheck [--from s] [--to s] [--every n] [--threshold px] [--report f] [--dump f.tsv] [--verbose]` | every glyph of the frames measured against its path (The type); exit 1 if one strays more than 0.1 px |
| `render … --typecheck [n]` | the same check on every n-th frame of a render, which then fails (exit 1) if it fails |
| `typetest [--out f.mp4] [--seconds 3] [--typecheck] [--frames dir] [--no-video]` | two moving lines on the reel's stage, rendered and checked |
| `assets <dir> [prefix …]`, `assets --report`, `assets --motion`, `assets --splat <dir>` | the 0.6 drawn assets as PNG stills at their key times (with `index.png`), the cutaway's numbers, its motion check, the bug's splat (`splat.png`, `splat-strip.png`: 12 frames about the hit) |
| `retime [t …]` | (`REEL=060`) each scene's time map (Retime060.swift): its segments, rates and dwells, and the beat each statement and event lands on, the score's cue times and S06's movie cadence; with times, the film time of each v4 time |
| `blacks <movie> <from> <to>` | per frame (60 fps numbers): key frame or not, and the luma samples that are not 16 (the film's true-black tail) |
| `holds [--from s] [--to s] [--every n]` | (`REEL=060`) every line of words against the reading rule (0.22 s a word + 0.9 s after it is in, never under 2.0 s), measured on the builders' type frame by frame, and each scene read in order (all its words from its first line in to the cut; the close's legal small print exempt); exit 1 if a line is short |
| `clearance [--from s] [--to s] [--every n] [--min px]` | how close each line of type comes to what is drawn beside it (a device, a macro), per shot; exit 1 under `--min` (80 px, v2 S23's rule) |
| `derived <dir> <name>…` | 0.6.0's derived stills (`L0w`, `N1x`, `D1x`, `qtv`, …: Reel060.swift, Retouch060.swift) as PNG |

`Scripts/pipeline.sh` runs the delivery steps v3.1 ran (score, render, mux, the poster still at 75.2 s, finalize,
verify, sheet) into `work/v31/out/` (with `REEL=060`, the 0.6 video into `work/060/out/`, its poster at 138.0 s),
under `taskpolicy -c utility`, and since 0.6.0 its render type-checks every frame (The type). On a Mac where Sill.app
runs, it encodes only while no device is connected to it: with `SILL_DIR` naming a Sill checkout (or `NO_DEVICE`
naming the script), it runs Sill's `Scripts/encoder-check/no-device.sh` before each encoding step, waits for a device
to leave, and pauses a running step while one connects; without either, the steps run at once. A whole v3.1 render
takes about 4 minutes on an M2 Pro (20.9 fps for 4,992 frames), and the check about 7 minutes more (11.9 frames/s);
the 0.6.0 film with its check takes about 650 s (646 s at 7.4 fps for 4,800 frames in v4's last delivery run), and
v4.1's 144.0 s, 8,640 frames, about 20 minutes (1,163 s at 7.4 fps with its check) (its first cut's 139.2 s, 8,352
frames, about 19 minutes).

### Inputs

Everything the film shows that is not drawn is read from `reelDir`. The renderer loads the stills when it
starts, and each clip when a shot first reads it:

| Path under `reelDir` | What it is | Shots |
|---|---|---|
| `real-captures/01-connect-desktop.mov`, `02-drawer-launch.mov`, `04-pick-vscode.mov`, `05-pick-blender.mov`, `08-settings-panel.mov` | R01, R02, R04, R05, R08: the client streaming real Mac apps | S06–S12, S14, S21, S23 |
| `real-captures/11-window-to-desktop.mov`, `12-aa-resize-weather.mov`, `13-trackpad-pointer.mov` | N1, N2, N3 | S13, S16, S18 |
| `capture/final-aa.mov`, `capture/final-lights.mov` | HT-B, HT-D: the layout harness with mock data | S15, S19 |
| `capture/final-portrait.png` | HT-C, the portrait layout | S17 |
| `v3/shots/c0…c4.png`, `p-addmac.png`, `p-paired.png`, `s-remote.png` | harness screenshots of the connect screen, Add a Mac and the Settings panel | S24–S27 |
| `v3/mac-previews/pairing-waiting-dark.png`, `pairing-paired-dark.png` | the Mac's pairing window (`SillMenuBar -SillRenderPreviews`) | S26 |
| `v31/s18/arrow-56x80.png`, `plate-band.png`, `recorded-arrow-subpx.csv`; `v3tools/pointer-path.txt` | S18's drawn pointer: AppKit's arrow, clip 13's row without its arrow, and the finger's path | S18 |

Every recording is the iPad Pro 13" simulator's whole portrait screen, 2064×2752 px, as `xcrun simctl io
recordVideo` writes it. The landscape layout's interior is the rectangle at x 32, y 666, 2000×1420 px; the
portrait one's at x 322, y 376, 1420×2000. A clip may only be read inside the segments `ClipID.approved` lists.
`work/` is ignored by git: real footage and stills never go in the repository.

`Scripts/placeholders.swift <dir> [--clips all|none|r01,n3,…] [--fps 4]` writes a stand-in for every input:
test-pattern stills and clips of the same sizes, with the clip and clip time burned in, covering each clip's
approved segments. With them every shot renders, so a new cut's timing can be watched before any footage exists.
It also writes S18's finger path, `v3tools/pointer-path.txt`, which is no stand-in: the stroke the capture played
while clip 13 was recorded (its own script wrote it), byte for byte the file v3.1 read. S18 does not render
without it.

The Mac's previews (S26's pairing window) come from Sill's bare `SillMenuBar` binary, built in a Sill checkout, never
from a built `Sill.app` or the executable inside it: macOS registers such a copy in place of the installed app, and its
permissions and login item go with it. The bare binary records the deployment target as its SDK, so it draws the look
of macOS before 26; v3's previews came from a copy with the current SDK recorded:

```
swift build -c release                                        # in a Sill checkout
xcrun vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" \
    -output /tmp/SillMenuBar .build/release/SillMenuBar && codesign -s - -f /tmp/SillMenuBar
/tmp/SillMenuBar -SillRenderPreviews /tmp/previews            # no permission needed; defaults domain SillMenuBar
```

## How the v3.1 reel was made

The shot list came first: `design/reel/SHOTLIST.md` (v1), `v2/SHOTLIST-v2.md` (Noah's notes applied) and
`v3/SHOTLIST-v3.md` (the remote beats, then v3.1's smooth pointer in its §11). Each version of the renderer
implements its shot list; the code names the shot list's sections in its comments. The shot lists are kept with the
delivered films, outside this repository.

- `Timeline.swift` is the timeline table in code: one `Shot(id:start:end:source:clip:build:)` per row, the reel
  in four acts on bar lines (0, 9.6, 28.8, 65.6 s), every cut on a beat (0.4 s), and the clips' in-points set so
  each recorded event lands on its beat (`Events`).
- `ShotsI.swift` (Acts I and IV: the icon, the type, the lockup), `ShotsII.swift` (Acts II and III: the clips in
  drawn devices and macros), `V3.swift` (the remote beats, S24–S27), `Duo.swift` (the iPhone Duo card) and
  `V31.swift` (S18's pointer) hold one builder per shot: a function of the reel time that returns the frame's
  layers.
- `Look.swift` has the canvas (1920×1080, 60 fps, 4,992 frames), the palette, the easings, the type styles and
  every line of copy. `TypeViews.swift` snaps words in on their beat; `Device.swift` draws the devices, touch
  dots, the glow and the sill line; `Icon.swift` draws the app icon from Sill's `design/AppIcon.svg`'s shapes;
  `Stacks.swift` places devices in 3D; `Pending.swift` is v2's placeholder card for shots waiting on a capture.
- `Render.swift` composes each frame (SwiftUI into IOSurface buffers, then Core Image for the rack focus, the dim,
  the grain, the vignette and the dither, all seeded, so a frame renders the same every time) and writes the
  H.264. `Clip.swift` reads the clips (the latest sample at or before each frame, never retimed), crops them and
  applies the privacy treatments. `Score.swift` synthesises the score from the cue sheet (`Cues`), timed to the
  picture's events. `Deliver.swift` muxes, finalises, verifies and makes the contact sheet.

Then: `pipeline.sh`, `verify`, the contact sheet, a frame review of the MP4 (copy, privacy, motion, blacks), and
the shot list's as-built section with every number.

## The type

0.6.0 fixed what Noah called "the floating point issues with the text". v3.1 drew each line as SwiftUI `Text`, which
`ImageRenderer` replays into the frame's 8-bit Core Graphics context, and there every glyph landed on a whole pixel:
under the +1.2 % hold a glyph held still, then jumped a pixel, each glyph on its own frame, so the gaps between letters
flickered. Measured on the delivered `Sill-sizzle-v3.1-silent.mp4` (decoded, with the storyboard's centroid trackers):
"No subscription." (66.35–67.2 s), 42 whole-pixel jumps and 705 held steps of 750, up to 0.99 px off its path; the
legal line after its snap (76.8–78.3 s), 36 jumps, its baseline stepping a whole pixel twice (+1.98 px where the hold
moves it +1.26).

The context's subpixel flags alone (subpixel positioning on, quantisation off; `Render.swift` sets them, for anything
Core Text still draws itself, such as an emoji's bitmap) fixed the 128 px line but not the 24 px one (62 jumps
through its snap, 0.30 px off after it), and SwiftUI's layout still rounds each word's place. So `GlyphText.swift`
draws the type as glyph outlines: Core Text shapes each string once in its style (each run in its own font, so
fallback fonts carry Chinese, Japanese and Korean; a line names its `language` to get that language's fonts, as S13's
greetings should: "ja" sets こんにちは in Hiragino, where untagged kana fall to a Chinese font), and the outlines are filled with anti-aliasing at the exact
positions the motion gives them, in floating point up to the fill. `TypeViews.swift` lays a line out with v3.1's
recipes (the snap, the hold, the ease-out, the haptic jitter), composing by hand every transform v3.1's view tree
applied. A line at rest sits on whole pixels: its left edge or centre, each word's origin and its baseline are rounded
where it lands, and every motion is computed from there, so nothing jumps when it stops. It keeps v3.1's look: each word
takes its Text frame's width (rounded up to a whole pixel, as v3.1's HStack spaced them), and the outlines are grown by
the stem thickening Core Graphics' font smoothing gave v3.1's text (`ShapedText.smoothing`: 0.21 px at 24 px, 0.25 at
28, 0.32 from 34 px up, measured by fitting the outlines to v3.1's own drawing). Against v3.1's drawing at rest the
glyphs sit within ±0.04 px horizontally and 0.2–0.3 px lower (v3.1 rounded the frame's top, not the baseline), with
their ink within 0.4 %. The same passages after the fix, rendered to H.264 and decoded: "No subscription." 0 jumps,
worst 0.05 px; the legal line 0 jumps, its baseline moving +1.26 px exactly (worst 0.02 px).

The rules for a shot's type:
- Draw it only with `TypeLayer`, `TypeLine`, `StaticLine` or `GlyphCanvas` (a tree of `TypeNode`s of `PlacedRun`s for
  anything custom, as `RollingFPS` and S20's title are), never with SwiftUI `Text`.
- Move a type layer with its `transform:` (canvas to canvas: a card's hold, S05's lift) and fade it with `.opacity`;
  never `.offset`, `.scaleEffect`, `.rotationEffect` or a device's tilt around it, so the path recorded is the path drawn.
- Declare where the shot masks or covers its type (`covered:`, as S20's wipe does), and mark text that belongs to a
  picture (`checked: false`), such as words drawn on a device's screen, which move with the picture.
- Every number on screen is a fixed string in `Copy`, never a computed value printed.

### typecheck

`typecheck` renders each frame twice without the finish (the grain, vignette and dither move nothing): with its type,
recording every glyph's outline and transform as it is drawn (`TypeProbe`), and with the type canvases empty. In the
luma difference it measures each glyph: the recorded outline, rasterised where its path puts it, is fitted to it by
Gauss–Newton (Lucas–Kanade), with a gain for the glyph's opacity and the background behind it, a damped slope of that
gain across it, and a shift, all of a line's glyphs together so that touching neighbours share their pixels. A glyph
more than 0.1 px off its path fails the check (exit 1), and `render --typecheck` fails the render. Fitted for their
neighbours' sake but not judged, only counted: glyphs below 25 % of their own opacity or faded below 20 % in the frame
(a parent's opacity, a mask), `covered` or `checked: false`, or whose fit leaves over 8 % unexplained (something
covers them); left out with a fence around them: glyphs blurred more than 0.5 px (a snap's first frames, a rack) and
glyphs at the frame's edge. It also fails a number printed raw (more than two decimals, an exponent, nan, inf,
`Optional(`). Both renders are on compositors of the check's own, never the film's: one that has just drawn the
same frame may have SwiftUI reuse a subtree's drawing without running its canvases (0.6.0's masked fix column), and
the probe then records nothing there. The summary names any shot checked with no glyph measured.

Its own proof: on `typetest`'s two moving lines (a T1 line gliding 0.11 px a frame under the hold; a 44 px line with
Chinese, Japanese and Korean scrolling up 0.62 px a frame), 5,916 glyph measurements, median 0.0008 px, worst
0.0055 px; with every glyph drawn 0.25 px off its path (`REEL_TYPE_OFFSET=0.25,0`) it measured 0.2494 px and failed,
at 0.094 px off it measured 0.0941 and passed, 0.15 px down measured 0.1499 and failed; v3.1's own SwiftUI Text
(`REEL_TYPE_LEGACY=1`) failed, median 0.87 px off, worst 2.4 px. Over the whole v3.1 timeline (every frame, on the
placeholders' stand-in footage): 4,992 frames, 119,297 glyph measurements, median 0.0009 px, 99th percentile
0.0040 px, worst 0.0167 px (the 24 px legal line); not judged, 7,500 blurred, 5,341 faded by a parent or covered, 26
under 25 % of their own opacity and 7 under S20's wipe. The two test switches are never set for a
delivered render (`pipeline.sh` refuses them).

The 0.6.0 assets draw some type of their own (`Assets060Text.swift`'s `Outline060`: the lock screen's clock, the
keycaps), with the same outlines and smoothing but in their own canvases, which the probe does not record: `typecheck`
leaves that type alone (it is in both of its renders), and `assets --motion` checks its motion. The film's cutaway
draws its fix lines with `FixesType060` (`Shots060Mac.swift`) on `GlyphCanvas`, so `typecheck` measures them; the
previews' `FixesColumn060` still draws them itself.

## The 0.6 update video (`REEL=060`)

`REEL=060` selects the 0.6 update video in place of v3.1, which stays the default and renders as before (`ReelCut`,
`Look.swift`). `Stage`, `Timeline.shots`, the score (`Score060.swift`), the sheet's tiles and title, `verify`'s silence
window and true-black frame, and the movie's title follow it. v4 (80.0 s, 4,800 frames, 50 bars) is
`design/reel/v4/SHOTLIST-0.6.0.md`; v4.1, Noah's notes of 2026-11-02 (slower transitions, words held long enough to read,
S05's third line, the bug's splat, "0.6"), is 144.0 s, 8,640 frames, 90 bars since the review of v4.1 held four scenes
longer (139.2 s, 87 bars before), and its shot list is `design/reel/v4.1/SHOTLIST-0.6.md`: verify's silence window
127.00–128.00, its true-black frame 8628 (12 before the end). For this cut the
writer encodes through a VTCompressionSession (the same software H.264 encoder and settings) so it can force a key frame
on the first frame of the true-black tail (`Retime060.keyframes`, 8609, 31 before the end): through AVAssetWriter the encoder left the
fade's last near-black blocks skipped in the black (luma 15 and 17); v3.1 keeps AVAssetWriter's own compression.

v4.1 plays v4's builders through a time map per scene (`Retime060.swift`): film time T → the builder's v4 time t, every
segment at 0.8 v4 seconds per film second (all motion 1.25× slower) but the dwells, quiet moments held longer so the
words read and statements land on beats (each dwell eases its speed inside itself, so the 1.25× segments and the
anchors stay exact), and S16's hold ring, a 0.5 s timer the words name, in real time. Each map starts where the one before
ends. Continuous camera motion runs on film time (`Env.glide`), as do S05's push, S06's arcs and S08's spinner; S06's movie
plays on film frames at exactly half speed (each of v3.1's frames on two of the film's); the cutaway (S19–S20) is timed
natively in film time, its times offsets from S18's end, its bug's splat in `Splat060` (`Assets060Fixes.swift`). The
score's cues are their events' film times (`Retime060.film`) and its chord changes the bar lines nearest v4's. `retime`
prints the maps; `holds` measures the reading rule on the frames.

| File | What it holds |
|---|---|
| `Reel060.swift` | the inputs (`Footage060`: stills, pictures and the stills derived from them), the copy (`Copy060`), the timeline (`Timeline060`) and the sheet's times |
| `Shots060Open.swift` | S01–S03, the open, and S21–S23, the close |
| `Shots060Clip.swift` | S04–S08: the clipboard both ways, sound, a locked Mac and unlocking it |
| `Shots060Device.swift` | S09–S17: pinch, Larger Picture, a keyboard, scrolling, composition, tiles, Aa, the hold, the tour |
| `Shots060Mac.swift` | S18, Intel, and the cutaway, S19–S20, its type on `GlyphCanvas` |
| `Score060.swift` | the cue sheet and the voices, on v3's engine |
| `Assets060*.swift` | the drawn assets (the bug, the lock screen, the keyboards, the arcs, the iPhone, the iMac) and `assets` |
| `Retouch060.swift` | the stills' retouches (Weather's places, the iPhone's "This iPhone" and Aa "1×") and QuickTime Player's window, drawn |
| `Clearance060.swift` | `clearance`: the words' distance from the devices beside them |
| `Retime060.swift` | v4.1: the time maps (`SceneMap060`), the plan scene by scene, `ShotClock` and `Env.glide`, and `retime` |
| `Holds060.swift` | v4.1: `holds`, the reading rule measured on the builders' type (`TypeRecorder`) |

Its inputs under `reelDir` are `stills/`, `pictures/` and `thumbs/`, the footage stand-ins (harness screenshots and
drawn Mac pictures, each made as their own README says), and `v31film/Sill-sizzle-v3.1-silent.mp4`, the delivered
v3.1 film, of which S06's movie (1.6–6.4 s), the picture in QuickTime's thumbnails and S14's tile (5.2 s) and the
Weather frame behind S07–S08 (15.9 s, its saved places retouched: `Retouch060.weather`) are read
(`ClipID.v31film`). Eight scenes stand in for Noah's takes A–F: each builder is marked `SWAP-IN` with the take's path
and the times it must meet, and the shot list's §7 has the steps.

```
swift build -c release
REEL=060 REEL_DIR=<inputs> SILL_DIR=<a Sill checkout> Scripts/pipeline.sh   # encodes only while no device is connected to Sill.app
```

## HDR

`render --hdr` makes the film in HDR: the same picture, with whatever its scenes say shines brighter than white.

```
.build/release/ReelRenderer render --hdr --out film-hdr.mp4            # up to 1,000 nits
.build/release/ReelRenderer render --hdr --peak 2000 --out film-hdr.mp4
REEL_HDR=1 Scripts/pipeline.sh                                         # the ordinary film as always, and hdr.mp4 beside it, with the score
```

The ordinary film does not change: without `--hdr` none of this runs, and what shines is not looked at. Neither of the two films in this
repository says yet that anything shines, so in HDR they look as they do now.

### Saying what shines

A scene draws a lamp as always, and names where it shines and how much, in nits:

```swift
var frame = FrameLayers(base: AnyView(scene), overlay: AnyView(words))
frame.shines = [Shine(Circle().fill(.white).frame(width: 90, height: 90).position(x: 960, y: 540), nits: 1000)]
```

- The view of a `Shine` is the full canvas, drawn in white on nothing. Under it the picture is lifted: what is white there stands at the
  nits given, a colour keeps its colour and shines in proportion, and black stays black.
- Everything else stays where the ordinary film has it. Ordinary white is 203 nits, words included.
- Under grey, or something half see-through, the picture is lifted by half the stops, so a blurred edge falls off evenly to the eye.
- A shine belongs to the scene's base: it is blurred, moved and dimmed with it by a rack focus, handed over by a dissolve, and covered by
  what the overlay draws over it. `layer: .overlay` puts it on the overlay instead. Where two overlap, the brighter one counts.
- A shine under 203 nits or over the film's peak stops the render and says so.
- For lights that stand for amounts, `Light.between(40, 1000, x)` goes from one light to another in steps that look equal.

### What the file is

HDR10: ten-bit HEVC (Main 10), BT.2020 primaries and matrix, the PQ curve, by Apple's software encoder (always, whatever
`SILL_HW_ENCODER` says), 24 Mbit/s at 1080p and 66 at 4K. The layers are drawn in 16-bit floating point and composed in 32-bit, as the
ordinary film composes them. The picture is then read as an Apple screen reads ordinary video (a level to the power 1.961) and is light
from there on, linear and in floating point, until one last step on the GPU writes it.

The file says what it was made for, a screen of the peak's nits, and what it holds: its brightest pixel (MaxCLL) and its brightest whole
frame (MaxFALL). Those two are measured on every frame as it goes to the encoder, and put in the file when it is finished.

PQ and not HLG, because PQ says how many nits a pixel is. White is at 203 because [ITU-R BT.2408](https://www.itu.int/pub/R-REP-BT.2408)
puts it there, and Core Image takes it for its own white (in a program built for macOS 15 or later; in an older one it takes 100). [Apple](https://developer.apple.com/av-foundation/High-Dynamic-Range-Metadata-for-Apple-Devices.pdf)
and [YouTube](https://support.google.com/youtube/answer/7126552) both ask for the rest.

### How to judge it

- On a screen that shows HDR (a MacBook Pro's, a recent iPhone's), with its brightness at about half. HDR is what a screen has left over
  its white, and at full brightness there is little left, so everything bright looks the same.
- Never by a screenshot or a photo of the screen: they hold no light above white.
- In QuickTime Player or Photos. A web page or another player may show it as an ordinary film.
- `light` says what is in the file whatever the screen does. (A pixel here and there comes out of the encoder a little brighter than it went in, so its
  brightest pixel can be over the one the film says it has, which was measured on the frames as they were drawn.)

```
.build/release/ReelRenderer light film-hdr.mp4 --at 48.4,900,500,120,80      # a time, and a rectangle on the 1920 × 1080 canvas
.build/release/ReelRenderer light film.mp4 --at 48.4,900,500,120,80          # the ordinary film, as an Apple screen shows it
.build/release/ReelRenderer light drawn --peak 1000 --every 6                # this renderer's film, drawn and not encoded
```

People without an HDR screen see an ordinary version that their player, or YouTube, makes of it. It is not the ordinary film made here,
so look at that one too before it goes out.

### Frames from another program

`hdr-encode` makes the film out of frames drawn elsewhere, handed over through a pipe: linear light in half floats, red, green, blue and one
more that is not read, row by row from the top, BT.709's primaries, 1 the ordinary white. A colour past the peak goes toward white and keeps
its light.

```
my-program --linear-half-floats | .build/release/ReelRenderer hdr-encode film.mp4 --size 3840x2160 --peak 2000 --count 5721
```

Its last line is the brightest pixel and frame, `1998,45`. A film put together from pieces is as bright as the brightest of them:
`hdr-label film.mp4 1998,45` writes that over what each piece said of itself.

### Its check

`hdrtest` draws twelve patches whose light is known and reads them back in nits: by each colour, by this code and by Core Image, which knows
nothing of it. It holds the curve to the values its standards print, shows that the ordinary film is the same to the byte with shines and
without, that words and everything ordinary are as bright in both, and that a shine follows its layer. With `--out` it encodes the scene, reads
the patches out of the film, compares what the film says of itself, and writes an ordinary film too. `REEL_HDR_OFF=1.05` makes every light 5 % too strong, to see it fail.

## The shot list

A shot list (`design/reel/v3/SHOTLIST-v3.md` is the model) has:
- the request and how the cut answers it (§0), and the global spec: canvas, codec, audio, the grid, the sources
  (§1);
- the timeline (§2): one row per shot, `# | Reel (s) | Frames | Bar | On screen | Source | Copy`, the acts in
  bars, and how the shots map from the previous version;
- each new or changed shot in detail (§3): its timing, camera, device, type with baselines and snap times, sources
  and audio;
- the copy deck with what backs every claim (§4): each line traced to the README or the code, with its caveat;
- honesty and privacy (§5): where each picture comes from, and what is blurred or cleared;
- the audio (§6): the harmony and the cue sheet;
- the contact sheet (§7), what was built and checked (§8), the decisions and deviations, each with a one-line
  undo (§9), and the frame review (§10).

## The rules every cut keeps

- **Plain bezels.** No camera, lens, notch or sensor on any drawn device, the app icon's iPad included (Noah,
  2026-09-26). The devices are drawn, never Apple's artwork.
- **The type is glyph outlines on its path** (The type): drawn by `GlyphText.swift`, moved only by its layer's
  `transform:`, and checked by `typecheck` (`pipeline.sh` renders with `--typecheck`).
- **The pointer is drawn.** A cursor or pointer in motion is drawn by the renderer on an eased path at
  sub-pixel positions, never taken from a recording (v3.1, after a recorded one stuttered: a simulator
  recording writes a sample only when the screen changes, with holes and jitter). Its motion must be even at
  60 fps: no repeated or skipped positions.
- **The software encoder while Sill streams.** Sill.app shares the Mac's one hardware video encoder, and a
  render or a simulator recording on it costs Sill frames, or stalls it. The renderer uses Apple's software
  H.264 encoder unless `SILL_HW_ENCODER` is set, to any value, `0` and an empty one included (`pipeline.sh`
  refuses it), renders run at utility priority, and nothing encodes the simulator's screen while Sill.app is
  streaming: no `simctl io recordVideo`, no UI test run (Xcode records its screen) and no live view of the
  simulator left attached. A screenshot (`simctl io screenshot`) encodes no video.
- **No downloaded music.** The score is synthesised in code; no samples, no stock tracks.
- **Every claim is backed** by the README or the code, in the shot list's copy deck. Real footage shows the real
  app; mock data appears only in harness stills, which the shot list says.
- **Privacy.** Anything personal in a clip (names, files, places, faces, messages) is blurred or cleared with
  the person whose screen it is, and the shot list records each treatment.

## Adding a beat for a new feature

1. **Write it in the shot list.** Where it goes on the grid (a beat is 0.4 s, a bar 1.6 s; cuts on beats, acts
   on bar lines), what is on screen, its source, its copy and what backs the copy.
2. **Get its pictures.** A still (a harness screenshot of the client, or a Mac preview, made as in Inputs) or a
   clip (a recording of the client). Put it under `work/`, and name it:
   a case of `ClipID` with its file and approved segments (`Clip.swift`), or a still beside `V3Still` and
   `MacPreview` (`V3.swift`), loaded in `makeEnv` (`main.swift`). Add it to `Scripts/placeholders.swift`.
3. **Write its builder:** `@MainActor func sNN(_ t: Double, _ e: Env) throws -> FrameLayers`, from
   `deviceShot` (a whole device), `macroShot` (a crop of one), `TypeLayer` with `LineSpec`s (copy that snaps on
   a beat; moved by its `transform:`, The type), `Backdrop`, `rackState` or `dimState`. New copy goes in `Copy`
   (`Look.swift`), numbers as fixed strings.
4. **Put it in the timeline:** a `Shot` in `Timeline.shots`. Later shots move by whole bars, keeping their
   builders and handed the time they had (as v3 did for Act IV with `ActIV.shift`).
5. **Lengthen the film:** `Stage.frames` and `Stage.duration` (`Look.swift`); the score's `END`, its stops and
   its cues (`Score.swift`); the sheet's tiles and title and `verify`'s silence window and true-black frame
   (`Deliver.swift`).
   For the HDR film, say what in the scene shines (`shines`, HDR).
6. **Check it:** `stills` at its key times, `typecheck --from --to` over it, a short `render --from --to`, then
   `pipeline.sh` (which type-checks the render) and a frame review.

## What it needs from a person

- **Real clips.** Recordings of the client streaming real apps from a real Mac, with the apps chosen and their
  contents cleared for privacy by the person whose Mac it is. Only that person can make them: they need their Mac
  and its permissions, and a time when Sill.app is not streaming.
- **Approval** of the shot list's copy, the privacy treatments and the cut.

## Where it came from

The renderer was written in September 2026 for Sill's launch video (v1 on 2026-09-24, then v2, v3 and v3.1), in a
scratch folder that was later wiped. On 2026-10-29 it was rebuilt from the record of every edit that made it, replayed
in order: every file written and every edit, and every shell heredoc, `sed`, `perl`, copy and Python edit script. The
result is v3.1 byte for byte: its Swift sources have the checksum recorded for them right after the delivery render
(`md5 -q Sources/ReelRenderer/*.swift | md5` = `bf9fc2b0546adf8c84832cbfcfb3b9c2` before the three changes below), it
builds unchanged, and frames it renders match the delivered film's to within the encoder's noise (PSNR 51–53 dB). The
record of the recovery, file by file, is kept outside the repository with the rest of the reel's working files.

This copy differs from the recovered v3.1 in three places (since 2026-11-02 also in its type, drawn as glyph outlines
on its exact path, The type above, so frames with type no longer match v3.1's bit for bit; and since the split,
History below, in the wording of a few comments):
- `Clip.swift`: `reelDir`, the folder the inputs are read from, is `REEL_DIR` when set, else `work/` beside
  `Package.swift`. v3.1 named the scratch folder.
- `Timeline.swift`: one comment no longer lists the names of the files a privacy blur covered in a clip.
- `Package.swift`: its comment says where the package lives now.

## Proof of reproduction

On 2026-10-29 every clip and still the reel reads was reconstituted from the delivered v3.1 film itself (the
originals are gone) and the whole reel rendered again by `Scripts/pipeline.sh`, unchanged, with the software
encoder: 1,729 of its 4,992 frames decode identically to the delivered film's (every frame of S01–S05, S20 and
S29–S35, and S21's first; the drawn frames of S22 and S28, coded after footage, differ by at most 11 and 3 levels),
the poster and the score are the delivered ones byte for byte and sample for sample, and the footage, solved back out
of the delivered H.264, comes to 44.7 dB, for 50.8 dB mean PSNR over the 3,263 frames that are not identical (49.8 dB
pooled over all 4,992; 36.4 dB at the worst frame). A second check the same day, with tools of its own, recomputed
every frame's numbers and the score and rendered two shots again from these sources: S02 bit for bit, and S10, from its
input rebuilt bit for bit, within 1 dB of the reproduced film on every frame. The method, every shot's numbers, the
check, side-by-side sheets and the reproduced films are kept outside the repository, like the delivered reel, which
shows Noah's own windows.

## Sill's scenes and footage

The engine is general: the compositor (`Render.swift`, `Stacks.swift`), the type and its check (`GlyphText.swift`,
`TypeViews.swift`, `TypeCheck.swift`), the clip reader (`Clip.swift`), the score's synthesiser (`Score.swift`) and the
delivery tools (`Deliver.swift`, `Scripts/`). The scenes are Sill's: the shots, their copy, the drawn devices and
Sill's icon were made for Sill's videos, and the footage, screenshots and stills they frame are Sill's, kept out of
this repository (`work/` is ignored by git). Sill itself is at
[github.com/Saffsanity/sill](https://github.com/Saffsanity/sill) and [getsill.app](https://getsill.app).

## History

ReelRenderer grew inside Sill's repository as `Tools/ReelRenderer` and was split out of it on 2026-11-02 with its
history: the commits that touched that folder, their paths made relative to it. Their messages name Sill's issues and
pull requests by number: the first commit's #60 is Sill's issue asking for this renderer to be open source.

## License

The Apache License 2.0, as Sill's: see [LICENSE](LICENSE).
