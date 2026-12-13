# dms-plugins

Personal plugin repository for [Dank Material Shell](https://github.com/AvengeMedia/DankMaterialShell),
structured as a monorepo: each plugin lives in its own subdirectory and is exposed
to the DMS plugin store through the registry entries in `plugins/` (root level, same layout as the official dms-plugin-registry).

## Plugins

| Plugin | Path | Description |
|---|---|---|
| openHAB Hub | `openhab/` | Control an openHAB instance from the DankBar. Auto-populated from the openHAB semantic model. |
| Strata Monitor | `strata/` | Monitor a Strata AI server: model, request activity, decode speed, GPU and RAM usage. |

## openHAB Hub

A composite plugin (daemon + bar widget):

- **Daemon** polls `GET /rest/items?metadata=semantics` while the popout is
  open, builds the Locations → Equipment → Points tree and publishes it to
  shared global vars. While closed it only checks the connection every 30s.
- **Bar widget** shows a home icon that opens a popout with one card per
  equipment, grouped by location:
  - a power toggle for the equipment's first switch, and toggles for any others;
  - handle-less brightness sliders (percent);
  - color temperature sliders shown in Kelvin over a warm-to-cool gradient,
    with a marker in the light's current color. Items in mireds are converted
    to and from Kelvin; the slider range comes from the item's min/max;
  - read-only values in a footer line.

  Sliders are dimmed (but still usable) while the equipment's power is off, and
  show the value in a bubble on hover or drag. Commands are sent on release;
  controls update optimistically and fall back to the polled state after 6s.
- **Connection awareness**: the daemon maintains the marker file
  `~/.cache/openhab-hub-online`; the pill hides automatically when openHAB is
  unreachable (checked every 30s), e.g. on a laptop away from home.
- **Credentials are never stored in DMS settings.** The token is read at
  runtime from the system keyring (`secret-tool`) or a token file, and held in
  memory only. A failed lookup (e.g. keyring still locked at login) is retried
  with backoff.

### Item model requirements

Only items in the openHAB semantic model are shown: Equipment inside a
Location, with Points as members of the Equipment. Equipment without a
location is listed under *Unassigned*.

- Number items get a slider only if their state description has a minimum and
  maximum (Dimmers always get one, 0-100).
- Color temperature is detected from the Point's semantic property
  (`ColorTemperature`), not from its label. Without it, the item is shown as a
  plain number slider in its own units.
- Items are treated as Kelvin if their state or pattern has a `K` unit or their
  maximum is above 1000; otherwise as mireds.

### Local development install

```bash
ln -sfn ~/src/dms-plugins/openhab ~/.config/DankMaterialShell/plugins/openhabHub
```

Then in DMS: Settings → Plugins → *Scan for Plugins* → enable **openHAB Hub** →
add it to the DankBar layout (Settings → Appearance → DankBar Layout).

If the plugin was installed from the plugin store instead, `openhabHub` is a
symlink into a git clone under `plugins/.repos/`, which only changes when DMS
updates the plugin from GitHub. Replace it with the symlink above to run your
working copy.

Disabling and re-enabling the plugin does not always load changed QML; restart
DMS to be sure.

### Token storage

Keyring (recommended):

```sh
secret-tool store --label='openHAB API' service openhab account oh
# prompts for the secret; paste your openHAB API token
```

Or a file with strict permissions:

```sh
mkdir -p ~/.config/openhab && umask 077
printf 'YOUR_API_TOKEN' > ~/.config/openhab/token
```

The default keyring lookup attributes are `service openhab` (configurable in
the plugin settings).

### Settings

| Key | Default | Meaning |
|---|---|---|
| `baseUrl` | `http://localhost:8080` | openHAB base URL |
| `pollSeconds` | `2` | Refresh interval for item states while the popout is open |
| `tokenSource` | `keyring` | `keyring` or `file` |
| `keyringAttrs` | `service openhab` | `secret-tool lookup` attributes |
| `tokenFile` | `~/.config/openhab/token` | Fallback token file |
| `showUnmodeled` | `false` | Show semantic Points that belong to no Equipment under *Standalone* |

## Strata Monitor

A composite plugin (daemon + bar widget) that watches a [Strata](https://github.com/Niko1221/Strata)
AI server, typically on another machine on the LAN.

- **Daemon** polls `GET /v1/status` (the server's rich status: model, context
  window, activity counters, last request's engine timings, VRAM, GPU/RAM
  telemetry). If the server has an API key and the plugin has none (or the key
  is wrong, HTTP 401), it falls back to the unauthenticated `GET /health` and
  flags the status as *needs key*. Poll interval is shorter while the popout is
  open.
- **Bar pill** shows a memory icon plus a compact label: the in-flight request
  count while the server is busy, otherwise the last request's decode speed in
  tokens/s. The pill hides when the server is unreachable (marker file
  `~/.cache/strata-monitor-online`, same mechanism as openHAB Hub).
- **Popout** shows four cards: *Server* (model, loaded state, engine, uptime,
  context window), *Activity* (requests served, in flight, last request time,
  decode/prompt speed of the last request), *GPU* (name, VRAM bar, utilization,
  temperature, power) and *Memory* (RAM usage bar). A banner appears when the
  server needs an API key.
- **Credentials are never stored in DMS settings.** The API key is read at
  runtime from the system keyring (`secret-tool`) or a key file, held in memory
  only, and retried with backoff when the lookup fails. The source can be set
  to *None* for servers without an API key.

### Local development install

```bash
ln -sfn ~/src/dux-plugins/strata ~/.config/DankMaterialShell/plugins/strataMonitor
```

Then in DMS: Settings → Plugins → *Scan for Plugins* → enable **Strata Monitor**
→ add it to the bar layout.

### API key storage

Keyring (recommended), with the server's `api_key` value:

```sh
secret-tool store --label='Strata API' service strata account api
```

Or a file with strict permissions:

```sh
mkdir -p ~/.config/strata && umask 077
printf 'YOUR_KEY' > ~/.config/strata/api-key
```

### Settings

| Key | Default | Meaning |
|---|---|---|
| `baseUrl` | `http://127.0.0.1:8080` | Strata server base URL |
| `pollSeconds` | `5` | Refresh interval while the popout is open |
| `closedPollSeconds` | `15` | Refresh interval while the popout is closed |
| `apiKeySource` | `none` | `none`, `keyring` or `file` |
| `keyringAttrs` | `service strata` | `secret-tool lookup` attributes |
| `tokenFile` | `~/.config/strata/api-key` | Fallback key file |

Note: DMS 2.0 renamed the shell to *Dux Shell*; the plugin API itself
(`PluginComponent`, `dankbar-widget` capability) is unchanged.

## Registry

Each plugin needs one entry in `plugins/<user>-<plugin>.json`
(see `plugins/avesst-oh-hub.json`), with `repo` pointing at this repository and
`path` at the plugin's subdirectory. Then either:

- point DMS Settings → Plugins → Browse at this repository as a custom
  registry (registry entries are read from `plugins/*.json` in a git repo), or
- copy the entry into a PR against the official
  [dms-plugin-registry](https://github.com/AvengeMedia/dms-plugin-registry).

## Debugging

Run DMS from a terminal (`qs -p <config>/quickshell/dms/shell.qml`) and watch
the log for `OH daemon:` messages. Plugin load errors are also shown in
Settings → Plugins.