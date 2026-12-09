# video-tools

Three Ruby command-line utilities for transcoding video to HEVC/MP4. They are thin wrappers around a shared library in `lib/video_tools/`.

- **`tomp4`** — Convert a single video file (or a folder of common video formats) to HEVC-in-MP4. Uses `HandBrakeCLI` for transcoding; `ffmpeg` handles passthrough and HEVC remux when no re-encode is needed.
- **`video-converter`** — Walk a directory, detect non-HEVC video files, run them through `tomp4`, validate the result (HEVC codec, sane filesize, valid duration), and replace originals in-place. Skips files that wouldn't shrink.
- **`video-batch`** — Unattended, for `cron`: take each single-video folder from a NAS download folder, encode it to x265 10-bit MP4 with all text subtitles as soft tracks, check the result, move it to an output folder, delete the source folder, and write an HTML report with before/after screenshots. See [video-batch](#video-batch).

## Prerequisites

- **Ruby >= 2.7** with `bundler` (ships with modern Ruby).
- **ffmpeg** and **ffprobe** on `PATH` (required — ffprobe reads metadata for all three tools; ffmpeg does passthrough, HEVC remux, subtitle conversion and screenshots).
- **HandBrakeCLI** on `PATH` (required for transcoding; without it only `--passthrough` and HEVC remux work).

The installer detects these and prints install hints for whatever is missing.

## Install

One-liner:

```sh
curl -fsSL https://raw.githubusercontent.com/wukerplank/video-tools/main/install.sh | bash
```

Or clone and run:

```sh
git clone https://github.com/wukerplank/video-tools.git
cd video-tools
./install.sh
```

This places thin wrappers at `~/.local/bin/video-converter`, `~/.local/bin/tomp4` and `~/.local/bin/video-batch`, writes a commented `~/.config/video-tools/config.yml` (optional video-batch settings) if there is none, and unpacks the Ruby payload + vendored gems under `~/.local/share/video-tools/`. Gems are installed into `vendor/bundle/` inside the share dir — nothing pollutes your system gem path.

Override the prefix with:

```sh
PREFIX=/opt/video-tools ./install.sh
```

If `~/.local/bin` isn't on your `PATH`, the installer prints the line to add to your shell rc file.

## Usage

```sh
tomp4                       # prints usage
video-converter --help
```

Common examples:

```sh
# Simulate (print the command without converting)
tomp4 -s movie.mkv

# Convert a single file, scale to 1080p, quality 22
tomp4 -w 1920 -q 22 movie.mkv

# Walk a folder, convert everything non-HEVC, replace in place
video-converter -r /Volumes/Media/Shows
```

## video-batch

Each run:

1. Takes a lock (`~/.local/state/video-tools/batch.lock`); if another run holds it, exits quietly.
2. Checks that the input and output folders exist and, for `/Volumes/<share>/...`, that the share is mounted.
3. Looks at each subfolder of the input folder:
   - waits while any file ends in `.part`, `.!qB`, `.tmp`, `.crdownload` or `.aria2`, or was modified in the last `min_age_minutes`;
   - ignores sample clips, and skips folders with more than one video (season packs);
   - skips the folder if `<output>/<video name>.mp4` already exists (and reports both files side by side);
   - skips Dolby Vision sources (a known gap, flagged in the report).
4. Encodes in a local temp folder: x265 10-bit, RF 24 up to 1080p, RF 26 above. If the result is bigger than 110% of the original, it retries once at RF +1 with the `nlmeans` denoiser; if that is still too big, the folder fails and stays untouched.
5. Keeps every text subtitle (embedded and `.srt`/`.ass`/`.ssa`/`.vtt` files, converted to UTF-8) as soft tracks named after their language; image-based subtitles are dropped. Nothing is ever burned in.
6. Checks the result (HEVC, MP4, duration within 2 s, size, audio and subtitle track counts), copies it to the output folder, and deletes the source folder (rely on the NAS recycle bin to undo).
7. Writes a report to `~/.local/share/video-tools/reports/YYYYMMDD-hhmm/index.html` and opens it in Safari, but only when it did something.

Skipped and failed folders are remembered in `~/.local/state/video-tools/state.json` and not reported again until their files change (or you pass `--force`).

Runs can take days. The report and its `run.json` are saved after every step; if a run crashes or is killed, the next one continues the same report, finishes anything that already reached the output folder, and re-does the rest.

### Setup

Pass the NAS folder to watch with `-i` and the output folder with `-o`, and check what it would do:

```sh
video-batch -i /Volumes/downloads -o /Volumes/media/Movies --dry-run -v
```

Everything else has defaults; to change them, edit `~/.config/video-tools/config.yml` or pass the matching flag.

Add it to your crontab (`crontab -e`), e.g. every 10 minutes:

```
*/10 * * * * $HOME/.local/bin/video-batch -i /Volumes/downloads -o /Volumes/media/Movies >> $HOME/.local/state/video-tools/batch.log 2>&1
```

On macOS, cron needs **Full Disk Access** to read network volumes under `/Volumes`: System Settings → Privacy & Security → Full Disk Access → add `/usr/sbin/cron` (press ⌘⇧G in the file picker to type the path).

`video-batch --help` lists all options.

## Tests

A deliberately small suite for the fiddliest logic (subtitle names and encodings, RF tiers):

```sh
bundle exec ruby test/all.rb
```

## Uninstall

```sh
./uninstall.sh
```

Removes the wrappers and the share dir, but keeps `share/video-tools/reports`. Your config (`~/.config/video-tools`) and state (`~/.local/state/video-tools`) are left in place. Honors `PREFIX` the same way.

## Layout

```
video-tools/
├── install.sh
├── uninstall.sh
├── Gemfile
├── Gemfile.lock
├── config.example.yml     ← template for ~/.config/video-tools/config.yml
├── lib/
│   ├── video_tools.rb
│   └── video_tools/       ← shared library (probe, HandBrake, subtitles, report, …)
├── libexec/
│   ├── video-converter
│   ├── tomp4
│   ├── video-batch
│   └── UserPresets.json   ← HandBrake preset
├── test/
└── README.md
```
