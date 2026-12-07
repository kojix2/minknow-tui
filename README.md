# minknow-tui

A read-only terminal monitor for MinKNOW. It displays positions, runs,
acquisition statistics, pore states and events through the MinKNOW API.

MinKNOW Core 6.x is the primary target. Older versions work where their APIs
permit. Tests use a fake server and headless UI; real hardware has not yet been
verified.

## Screenshots

Demo mode at 120×36. The [gallery](https://github.com/kojix2/minknow-tui/blob/screenshots/README.md)
includes smaller layouts and additional views.

| Overview | Yield |
| --- | --- |
| ![Overview](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-overview.png) | ![Yield](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-yield.png) |
| Quality | Device |
| ![Quality](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-quality.png) | ![Device](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-device.png) |
| Pores | Activity |
| ![Pores](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-pores.png) | ![Activity](https://raw.githubusercontent.com/kojix2/minknow-tui/screenshots/120x36-activity.png) |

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
size is 80×24; below 100×30, use the selection dialogs instead of the sidebar.
Pane dividers can be resized.

## Keys

| Key | Action |
| --- | --- |
| Tab / Shift-Tab | Change focus |
| j / k, arrows | Select or scroll |
| 1–6 | Open Overview, Yield, Quality, Device, Pores or Activity |
| p / r / a | Select position, protocol run or acquisition |
| i | Inspect IDs, settings and API status |
| / | Filter positions and runs |
| Esc | Clear filter or close dialog |
| End | Resume following events after scrolling up |
| ? | Show help |
| q / Ctrl-Q / Ctrl-C | Quit |

In Quality and Device, `v` switches graphs. In Pores, `v` switches between
physical channel and well maps when a layout is available; `t` opens the
selected channel's live current trace, and Esc returns to the map. In Activity,
`d` switches detailed/grouped states and `u` switches percent/absolute time.
Use `h` to show the full read-length range or trim 1% at each end of the chart.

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
acquisition stays selected. Press `r`, then Enter on the current run to follow
it again. Pores always shows the current device, even while viewing history.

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

CI runs formatting, lint and tests on Linux and macOS. Tag pushes build and
publish release archives. Dependencies are pinned in `shard.lock`.
