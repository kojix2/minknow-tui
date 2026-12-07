# minknow-tui

A read-only terminal monitor for MinKNOW. It displays positions, runs,
acquisition statistics, pore states and events through the MinKNOW API.

MinKNOW Core 6.x is the primary target. Older versions work where their APIs
permit. Tests use a fake server and headless UI; real hardware has not yet been
verified.

## Screenshots

Demo mode at 100×30, with the Positions and Runs panels visible. [See all views and terminal sizes in the screenshot gallery.](https://github.com/kojix2/minknow-tui/blob/screenshots/README.md)

| Cumulative output | Read length histogram |
| :---: | :---: |
| ![Estimated, passed, and failed yield over time](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-yield.png) | ![Distribution of read lengths](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-quality.png) |

| Q score histogram | Q score over time |
| :---: | :---: |
| ![Distribution of read Q scores](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-qscore-histogram.png) | ![Median Q score by acquisition time](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-qscore-time.png) |

| Channel states | Pore activity |
| :---: | :---: |
| ![Physical channel map with states and channel counts](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-pores.png) | ![Channel time by pore state](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-activity.png) |

| Temperature history | Bias voltage history |
| :---: | :---: |
| ![Heatsink temperature over time](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-device.png) | ![Bias voltage over time](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/100x30-bias.png) |

## Install and run

Install Crystal, Shards and the native libraries:

```sh
# macOS
brew install crystal libnghttp2 unibilium openssl readline libedit

# Debian / Ubuntu (install Crystal and Shards separately)
sudo apt-get install libnghttp2-dev libunibilium-dev libssl-dev libreadline-dev libedit-dev
```

Build and run from the repository:

```sh
shards install --frozen
shards build
bin/minknow-tui --demo
```

Demo mode needs no MinKNOW installation or hardware. To connect to MinKNOW:

```sh
bin/minknow-tui --host localhost --port 9501
```

Run `bin/minknow-tui --help` for command-line options. The minimum terminal
size is 80×24. Quick view shares the available space between the sidebar,
graphs and event log. The sidebar shows additional columns as space permits.
When the sidebar and graph cannot fit side by side, use the selection dialogs.
Drag the pane dividers to change their proportions.

## Keys

| Key | Action |
| --- | --- |
| Tab / Shift-Tab | Change focus |
| j / k, arrows | Select or scroll |
| o / e | Open Sequencing Overview / Experiments |
| Enter / Esc | Open the highlighted position, experiment or run / go back |
| [ / ] | Previous / next available Quick view page |
| g | Choose a Quick view page by name |
| 1–9 | Jump to a Quick view page by its fixed number |
| p / r / a | Select position, protocol run or acquisition |
| i | Inspect the highlighted list row, or settings and API status in Quick view |
| / | Filter positions and runs |
| Esc | Clear filter or close dialog |
| End | Resume following events after scrolling up |
| ? | Show help |
| q / Ctrl-Q / Ctrl-C | Quit |

Start in Sequencing Overview and open a position with Enter. In Experiments,
select an experiment group, then a run from any of its positions. Both routes
open the same Quick view. Esc returns to the list you came from.
Use `/` to filter a list. Enter applies the filter and leaves the results
selected for browsing. Enter again opens the highlighted result. Returning
from Quick view restores the filter and the selected row.

On Sequencing Overview, highlight a position and press `i` to read its error
and the latest retained messages from that position. The messages update
while the details are open.

The Quick view pages, in shortcut order, are Run stats, Channel states, Pore
activity, Cumulative output, Read length histogram, Q score histogram, Q score
over time, Temperature history and Bias voltage history. The page chooser and
previous/next navigation include the pages available for the selection.

In Channel states, `v` switches between physical channel and well maps and `t`
opens the selected channel's current trace. In Pore activity, `d` switches
detailed/grouped states and `u` switches percent/absolute time. In Read length
histogram, `h` switches between the full range and trimming 1% at each end.

## Reading the display

The header identifies the position, run and sample for the displayed statistics.
Statistics belong to the selected acquisition; calibration and sequencing data
are not combined. Estimated bases, basecalled bases and basecall counts are
shown separately. Pore occupancy is not a live pore count. Q-score graphs
require basecalling, and remaining time may be unavailable for historical runs.
Read-length trimming does not change N50.

Press `r` to browse runs. Enter selects a run; Esc closes the browser without
changing the selection. `Tab` switches between the list and its details. Live
selection follows acquisition changes, while a manually selected historical
acquisition stays selected. Press `r`, then Home and Enter to choose
`Follow current run`. Channel states is available for the current acquisition
of the current run.

Pores uses acquisition metadata for state names and colors, falling back to
MinKNOW 25.09 sequencing defaults. Its legend lists configured states in display
order, followed by the remaining standard states. Counts have a fixed width;
unrecognized states are appended when first seen and retain their place for
the acquisition. Dots mark channels or wells for which no state was received.

Recognized MinION/GridION, Flongle and PromethION layouts use a physical map;
other layouts use channel order. In the well map, only the well reported with
a channel state receives its color. During acquisition, select a channel and
press `t` to view its calibrated current. The trace keeps the latest 1,000
samples and subscribes only while open; demo mode generates a waveform.

Activity shows channel state time by minute, grouped into five-minute buckets
after 48 minutes. Unsupported watch APIs fall back to polling. Last known data
remains visible during connection loss; press `i` to inspect API errors.

History is limited to what MinKNOW retains and may disappear on restart or
reset. Events and charts are held in memory only, up to 2,000 events and 1,440
points per series.
For past runs, Events shows retained position messages whose timestamps fall
between the protocol start and end. The pane reports when those times or
messages are unavailable. Live events include messages from the host.

## Connection

The default endpoint is `localhost:9501` with TLS enabled. If no port is
specified, a connection refusal on port 9501 retries port 9502. Certificate
and authentication errors do not trigger this fallback. Command-line values
override environment values.

| Environment variable | Purpose |
| --- | --- |
| `MINKNOW_HOST`, `MINKNOW_PORT` | Manager endpoint |
| `MINKNOW_TLS` | Set to `false` for a plaintext test server |
| `MINKNOW_TRUSTED_CA` | Path to a MinKNOW CA certificate |
| `MINKNOW_AUTO_DETECT_CA` | Set to `false`, `0` or `no` to disable local CA discovery |
| `MINKNOW_AUTH_TOKEN` | Explicit local-auth token |
| `MINKNOW_API_CLIENT_CERTIFICATE_CHAIN`, `MINKNOW_API_CLIENT_KEY` | Client certificate and key; supply both |
| `MINKNOW_API_USE_LOCAL_TOKEN` | Set to `false` to disable localhost token discovery |
| `PROTOCOL_TOKEN` | Protocol-auth metadata |

An explicit `MINKNOW_TRUSTED_CA` takes precedence and must name a valid file.
Otherwise, localhost connections look for certificates in MinKNOW's standard
local paths; other hosts use the system trust store. Local CA candidates can
be retried separately if loading or the TLS handshake fails. Certificate and
hostname verification remain enabled. Remote connections require explicit
authentication and a matching certificate. Discovered local tokens are
refreshed while monitoring.

## Development

```sh
shards install --frozen
crystal tool format --check src spec tools
ameba src spec tools
bash tools/test.sh
```

The test suite requires the `openssl` command to generate temporary TLS
certificates. It does not require MinKNOW or hardware. For a focused model
test, run `crystal spec spec/model_spec.cr`. Additional checks are available
in `spec/*_spec.sh`; `bash tools/test.sh --profile` reports test profiles.

To capture demo screens, pass an output directory and the sizes in columns and rows.

```sh
crystal run tools/capture.cr -- /tmp/minknow-shots 80x24 100x30 160x24 200x60
```

CI runs formatting, lint and tests on Linux and macOS. Tag pushes build and
publish release archives. Dependencies are pinned in `shard.lock`.
