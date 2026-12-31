<p align="center"><img src="docs/icon.svg" width="88" height="88" alt="btadd icon"></p>

<p align="center"><img src="docs/banner.svg" alt="btadd" width="100%"></p>

<p align="center"><img src="docs/badge-blood.svg" alt="Blood 0.0.28"> <img src="docs/badge-version.svg" alt="version 0.1.0"> <img src="docs/badge-license.svg" alt="MIT"> <img src="docs/badge-deps.svg" alt="std only"> <img src="docs/badge-tests.svg" alt="tests green"></p>

# btadd

**Drive the [tadd](https://github.com/kostyk348/tadd) terminal daemon from the command line — written in [Blood](https://github.com/anomalyco/blood), zero dependencies.**

`btadd` is a single 0.5 MB native binary that speaks the tadd daemon's line-delimited JSON-RPC over its Unix socket. It can run a command in a pane, wait for the shell-integration block to finish, print the captured output and exit with the command's own exit code — plus sessions, snapshots, block journal, search and raw input.

## Demo

<p align="center"><img src="docs/demo.svg" alt="btadd terminal demo" width="100%"></p>

<p align="center"><img src="docs/flow.svg" alt="btadd pipeline" width="100%"></p>

## Why

- **Agent terminal without Python.** `btadd run 'cargo test'` is the whole loop: find the waiting prompt block, send the line, poll `block.get`, print `output`, exit with `exit_code`.
- **One binary, zero dependencies.** No Rust toolchain, no Python, no JSON library: `std.json.Cursor` + `std.os.unix_connect`/`recv`/`send_all` + `std.bytes.Bytes`.
- **Tested.** 17 unit tests (`blood test`) cover argument parsing, request/response framing, payload parsers and frame-text extraction (wide chars included); `scripts/smoke.sh` runs a real daemon and drives it end to end.

## Requirements

- A running `tadd` daemon: `tadd --socket PATH --shell /bin/bash --cols 120 --rows 32`.
- For `run` and the block journal: the pane shell must emit OSC 133 markers (`source shell/tadd.bash` from the tadd repo, or `shell/tadd.fish` / `shell/tadd.zsh`). Without integration `run` fails with a clear message instead of guessing.
- To build: Blood 0.0.28+.

## Build

```sh
blood check .
blood test
blood build btadd.main -o target/btadd
```

## Usage

```sh
btadd [--sock PATH] [--session S] [--pane N] <command> [args]
```

| Command | What it does |
| --- | --- |
| `btadd ping` | checks the daemon (`pong`) |
| `btadd list` | lists sessions (`name`, size, alive, pid, shell, title, panes) |
| `btadd snap [--scrollback]` | prints the pane's screen text (or scrollback + screen) |
| `btadd send TEXT` | types TEXT into the pane (no Enter) |
| `btadd send-line TEXT` | types TEXT and presses Enter |
| `btadd blocks [--limit N]` | lists command blocks, newest first |
| `btadd block ID` | one block with its output |
| `btadd search QUERY [--limit N]` | searches pane output (scrollback + screen) |
| `btadd run CMD [--timeout MS]` | runs CMD in the pane, waits for its block, prints output, exits with its code |
| `btadd help` / `btadd --version` | usage / version |

Flags: `--json` (raw tadd payload), `--sock PATH` (default `$TADD_SOCK`, then `$XDG_RUNTIME_DIR/tadd/tadd.sock`, then `/tmp/tadd-<uid>/tadd.sock`), `--session S` (default `main`), `--pane N` (default `0`), `--timeout MS` (default `120000`).

### Examples (real output)

```sh
$ btadd --sock ~/.local/share/tadd/tadd.sock list
agent	120x32	alive	pid=10710	/bin/bash	lain@host:~/repos/tadd	panes=1
main	120x32	alive	pid=10712	/bin/bash	lain@host:~	panes=1

$ btadd --sock ~/.local/share/tadd/tadd.sock --session agent run 'echo hello-from-btadd; uname -s'
hello-from-btadd
Linux
$ echo $?
0

$ btadd --sock ~/.local/share/tadd/tadd.sock --session agent run 'false'; echo "rc=$?"
rc=1

$ btadd --sock ~/.local/share/tadd/tadd.sock --session agent blocks --limit 4
p0-b4	0	-	-
p0-b3	0	0	0ms	printf "a\nb\nc\n"
p0-b2	0	7	0ms	sh -c "exit 7"
p0-b1	0	1	0ms	false

$ btadd --sock ~/.local/share/tadd/tadd.sock --session agent block p0-b1
id: p0-b1
pane: 0
cmd: false
exit: 1
duration_ms: 0ms
running: false
output_lines: 0
--- output ---
```

## How it works

```
btadd  ── Unix socket (line JSON-RPC) ──►  tadd daemon
  {"id":1,"method":"blocks.list","params":{"session":"agent","pane":0,"limit":5}}
  {"id":1,"ok":true,"data":{"blocks":[...],"total":N}}
```

- `transport.blood` — socket connect/close, request line builder, line framing (`take_lines`), response-id matching, `ok`/`error`/`data` unwrap (`std.json.Cursor`).
- `format.blood` — payload parsers (`parse_blocks`, `parse_block_detail`, `parse_sessions`, `parse_search`), `frame_text` (cells → rows, skips `WIDE_CONT` continuation cells, trims trailing blanks), table/detail renderers.
- `main.blood` — flags, commands, `cmd_run` (waiting prompt block → `input` → poll `block.get` every 20 ms → output + exit code, timeout → error).

`run` waits on the block that was already open at the prompt (`running == true`, empty `cmd`), so a stale finished block is never mistaken for the new command.

## Limits and boundaries

- Linux/macOS only (Unix domain sockets; `std.os.unix_connect`).
- `run` requires a shell with OSC 133 integration; plain shells have no block journal, so `run`/`blocks`/`block` fail with an explanatory message (use `send-line` + `snap` there).
- `run` polls every 20 ms; it is a CLI convenience, not a low-latency event stream (use the daemon's `wait` RPC via `taddctl` for that).
- No `attach`, `split`, `camera`, `bookmark`, `broadcast`, `undelete`, `wait`, `resize`, `signal`, `world`, `pane-*` — `taddctl` covers those; `btadd` is the agent-side subset.
- Block `cmd` text is whatever the shell's `DEBUG` trap reports (first simple command), same as `taddctl`.
- Blood is pre-alpha: built and tested against Blood 0.0.28.

## Provenance

Built for profile `forgessa` after dogfooding `tadd-run` (a shell wrapper around `taddctl` + `bjq`) while working in the tadd daemon: `btadd` replaces that wrapper with one Blood binary and adds the rest of the agent-side RPCs. Related find: [kostyk348/tadd](https://github.com/kostyk348/tadd) (terminal daemon, infinite canvas).

## License

MIT — see [LICENSE](LICENSE).
