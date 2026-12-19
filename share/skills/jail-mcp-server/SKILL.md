---
name: jail-mcp-server
description: Confine an MCP server (or any binary) in a nixpak bubblewrap jail — the scaffold, the defaults that must be turned off, stdio transport through the launcher, the silent-missing-bind trap, and how to probe a jailed server end to end. Use when adding a server to `programs.mcp`, when a jailed server cannot start or cannot see its state directory, or when deciding what a server is allowed to touch.
---

# jail-mcp-server

pi-sandbox covers bash and the built-in read/write/edit tools. It does **not**
cover MCP servers: those are plain child processes of pi. So every server gets
its own bubblewrap jail, and that jail is the only thing between a server and
the filesystem.

Not pi-sandbox (its hooks branch on bash/read/write/edit and never see an MCP
tool call); not nix-flatpak (it only narrows an app that is already a flatpak).

## Where the code lives

`packages.nix` at the flake root — not a `let` inside the config module, so
every jail is reachable through `overlays.default` as `pkgs.<name>`, with the
plain package exported as `pkgs.<name>-unwrapped`. A consumer's
`programs.mcp.servers.<name>` then only names the sandboxed one:
`command = lib.getExe pkgs.<name>;`.

`modules/services-playwright.nix` is the worked example shipped as
`programs.pi.services.playwright.enable = true;`, and shows all four moving
parts together: the jail package, the `programs.mcp` entry, the shared
`~/.cache/mcp-artifacts` directory, and the pi-sandbox `allowRead` grant that
lets the agent's own `read` tool see what the jailed server wrote.

```nix
mkNixPak = inputs.nixpak.lib.nixpak {
  inherit (pkgs) lib;
  inherit pkgs;
};

<name> =
  (mkNixPak {
    config = { sloth, ... }: {
      app.package = <server package>;
      app.binPath = "bin/<binary>";
      dbus.enable = false;              # nixpak enables dbus by default
      etc.sslCertificates.enable = true; # only if it speaks TLS
      bubblewrap = {
        network = true;                 # default true; set false if it does not
        tmpfs = [ "/tmp" sloth.homeDir ];
        bind.rw = [ (sloth.concat' sloth.homeDir "/.local/share/<state>") ];
      };
    };
  }).config.script;
```

`inputs.nixpak` is a direct flake input; the jail builders live in
`packages.nix` so every consumer sees the same sandboxed `pkgs.<name>`.

## The model is inverted

The sandbox starts **empty** — no `$HOME`, no `/etc`, no sockets — and you add
what the server needs. Defaults that matter:

| default | consequence |
|---|---|
| `bindEntireStore = true` | `/nix/store` is readable, ro |
| `network = true` | turn it **off** for a server that needs no net |
| `dbus` enabled | turn it **off** unless something talks to the session bus |
| `etc.sslCertificates` off | a TLS server fails without it |
| `fonts` off | unreadable text in screenshots |
| no `$HOME` bind | use `tmpfs = [ sloth.homeDir ]` for an empty home |

`dbus` and the sockets (wayland/x11/pipewire/pulse) being off is the point, not
a detail — a jail that leaves them on can reach the session.

## Checklist for a new server

1. **What does it write?** On-disk state (SQLite db, cache, profile) needs a
   `bind.rw`. Bind the **directory**, never the file: WAL mode writes `-wal`
   and `-shm` beside the db, and a file bind cannot receive them.
2. **What does it read from the host?** Usually nothing. If the answer is a
   secret, stop and ask — a jail is the wrong place to widen.
3. **Network or not.** No net is the better stance; a server that only reads
   local state should not have an interface to the internet.
4. **TLS, fonts, TMPDIR** — only where the server actually needs them.
5. Probe it (below) before it goes into `mcp.nix`.

## stdio survives by design

nixpak's Go launcher sets `cmd.Stdin/Stdout/Stderr = os.Std*` before exec'ing
bwrap, so the JSON-RPC stdio transport works straight through the wrapper. A
jailed server is not a network service that happens to speak stdio; it is the
same pipes.

## Traps

- **`--bind-try`** — nixpak's `bind.ro`/`bind.rw` use `--bind-try`/`--ro-bind-try`,
  so a **missing source path silently no-ops** instead of failing. Create the
  directory first; a jail that "works" with an empty state dir is the symptom.
- **`$XDG_RUNTIME_DIR` must be writable** — the launcher does `os.MkdirAll` on
  `$XDG_RUNTIME_DIR/.flatpak/nixpak-app-<id>` and panics with `read-only file
  system` if it cannot. pi's normal spawn supplies a writable
  `/run/user/<uid>`, so this bites when you run the wrapper by hand.
- **A bind under a tmpfs is invisible** — nixpak emits binds *before* the tmpfs
  mounts, so a `bind.rw` under the tmpfs `$HOME` never appears. Host-visible
  output dirs must live outside `$HOME` (that is why the browser jail binds
  `~/.cache/mcp-artifacts` at `/artifacts`).
- **`TMPDIR`** — pi exports one for its own spill files, but the jail's `/tmp`
  is a fresh tmpfs. Set `bubblewrap.env.TMPDIR = "/tmp"`, or a server that
  calls `mkdtemp` on the inherited value fails on a missing path.
- **No `MEMORY_FILE_PATH`** — a server started by hand without its env falls
  back to a path that does not exist inside the jail (`unable to open database
  file`). Set the same env the `mcp.nix` entry sets.

## Probe it

A stdio server is proven by a handshake, not by a `--help`. Spawn a child that
keeps the pipes open, send `initialize` + `notifications/initialized`, then one
`tools/call` with a deadline — piping `printf` into the process instead fails
with anyio `ClosedResourceError` because stdin closes before the reply arrives.
Point `HOME` at a scratch dir so `sloth.homeDir` resolves there, and keep that
dir **out of `/tmp`** (the jail's tmpfs `/tmp` would shadow it).

Isolation check with coreutils jailed the same way: `/etc/hostname`, a dotfile
in `$HOME` and a sops secret are all `No such file or directory` inside, while
`/nix/store` stays readable.

A jailed browser is the worked example of doing this against a hostile binary.
The four playwright-specific traps are commented at their fixes in
`packages.nix` and `modules/services-playwright.nix`:

1. **Browser build** — trim Firefox/WebKit but keep both chromium builds; repoint
   `playwright-test`'s browser path so the 1.1G linkFarm does not leak into the
   closure.
2. **User-data dir** — `PLAYWRIGHT_MCP_USER_DATA_DIR=/tmp/playwright-profile`;
   without it the wrapper isolates into `PLAYWRIGHT_BROWSERS_PATH`, which is the
   read-only store.
3. **Temp dir** — the jail's `/tmp` is a fresh tmpfs, so set
   `bubblewrap.env.TMPDIR = "/tmp"`.
4. **Chromium's own sandbox** — keep it on with `PLAYWRIGHT_MCP_SANDBOX=true`
   (the `--sandbox` flag maps to a no-op default); bwrap only takes the outer
   user namespace, the renderer's starts inside it.

The artifact-path contract: the jail's only host bind is
`~/.cache/mcp-artifacts` at `/artifacts`, `--output-dir /artifacts` sends
screenshots there, and a screenshot `filename` is resolved against the session
cwd unless it is an absolute `/artifacts/<name>` path.
