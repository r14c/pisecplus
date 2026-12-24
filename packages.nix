# Sandboxed MCP server packages.
#
# pi-sandbox wraps bash and gates the built-in read/write/edit tools, while MCP
# servers are plain child processes of pi. Each server therefore gets its own
# nixpak bubblewrap jail, built here in the flake's package set. The plain
# package is exported as `<name>-unwrapped`; `<name>` is the sandboxed wrapper,
# so a consumer's programs.mcp can just name `command = lib.getExe pkgs.<name>;`.
{
  inputs,
  system,
  pkgs,
}:

let
  # nixpak: a declarative bubblewrap wrapper. The sandbox starts empty and
  # gets only the store (ro) plus what a server explicitly needs.
  mkNixPak = inputs.nixpak.lib.nixpak {
    inherit (pkgs) lib;
    inherit pkgs;
  };

  mcp-server-memory-unwrapped = pkgs.callPackage ./packages/mcp-server-memory.nix { };

  # Playwright only tests its own browser builds, so stay on Chromium rather
  # than an ungoogled build (version skew breaks the edges: tracing,
  # emulation). One --browser per server entry means a second engine is dead
  # weight, so drop Firefox and WebKit. Both chromium builds stay:
  # playwright-mcp resolves its browser through playwright-core's registry, and
  # this version asks for the full chrome-for-testing build even when
  # --headless is set, while the headless shell covers plain playwright
  # launches. ffmpeg stays for session video.
  playwrightBrowsers = pkgs.playwright-driver.browsers.override {
    withChromium = true;
    withChromiumHeadlessShell = true;
    withFirefox = false;
    withWebkit = false;
    withFfmpeg = true;
  };

  # nixpkgs' playwright-test bakes the full browser linkFarm into its
  # `playwright` wrapper (--set-default PLAYWRIGHT_BROWSERS_PATH), and that is
  # what drags 1.1G of browsers into playwright-mcp's closure even though the
  # MCP never runs that wrapper. Repoint it at the trimmed set;
  # --replace-fail makes a nixpkgs change to the wrapper fail loudly.
  playwright-test = pkgs.playwright-test.overrideAttrs {
    postInstall = ''
      substituteInPlace $out/bin/playwright \
        --replace-fail "${pkgs.playwright-driver.passthru.browsers}" "${playwrightBrowsers}"
    '';
  };

  playwright-mcp-unwrapped = pkgs.playwright-mcp.override {
    playwright-driver = pkgs.playwright-driver // {
      browsers = playwrightBrowsers;
    };
    playwright-test = playwright-test;
  };
in
{
  inherit mcp-server-memory-unwrapped playwright-mcp-unwrapped;

  # peon-ping's wrapper pins its own shell/python deps but leaves desktop
  # notifications to notify-send on PATH, so link libnotify into the same
  # prefix. The peon-ping home module (imported by homeModules.default) uses
  # this package by default.
  peon-ping = pkgs.symlinkJoin {
    name = "peon-ping-linux";
    paths = [
      inputs.peon-ping.packages.${system}.peon-ping
      pkgs.libnotify
    ];
  };

  playwright-browsers = playwrightBrowsers;

  mcp-server-memory =
    (mkNixPak {
      config = { sloth, ... }: {
        app.package = mcp-server-memory-unwrapped;
        app.binPath = "bin/mcp-server-memory";
        dbus.enable = false;
        bubblewrap = {
          # The knowledge graph is a local SQLite file; nothing to talk to.
          network = false;
          tmpfs = [ "/tmp" ];
          # WAL mode writes -wal/-shm next to the database, so the whole
          # directory has to be writable, not just the .db.
          bind.rw = [ (sloth.concat' sloth.homeDir "/.local/share/mcp-memory") ];
        };
      };
    }).config.script;

  # The HTMX web UI over the same knowledge graph, at
  # http://127.0.0.1:3939. It has to share the host's network namespace:
  # bwrap's own netns has no route back to the browser, and pasta's isolate
  # mode forbids inbound ports. HOST stays pinned to loopback so the listener
  # never lands on another interface. Safe to run next to the MCP server — the
  # database is in WAL mode.
  mcp-server-memory-web =
    (mkNixPak {
      config = { sloth, ... }: {
        app.package = mcp-server-memory-unwrapped;
        app.binPath = "bin/mcp-server-memory-web";
        dbus.enable = false;
        bubblewrap = {
          network = true;
          env = {
            HOST = "127.0.0.1";
            MEMORY_FILE_PATH = sloth.concat' sloth.homeDir "/.local/share/mcp-memory/kg.db";
          };
          tmpfs = [ "/tmp" ];
          bind.rw = [ (sloth.concat' sloth.homeDir "/.local/share/mcp-memory") ];
        };
      };
    }).config.script;

  # Queries search.nixos.org / history.nixos.org / api.github.com, so it needs
  # the network and a CA bundle — but no host files. An empty $HOME keeps
  # anything that wants a cache dir inside the sandbox.
  mcp-nixos-unwrapped = pkgs.mcp-nixos;

  mcp-nixos =
    (mkNixPak {
      config = { sloth, ... }: {
        app.package = pkgs.mcp-nixos;
        app.binPath = "bin/mcp-nixos";
        dbus.enable = false;
        etc.sslCertificates.enable = true;
        bubblewrap = {
          network = true;
          tmpfs = [
            "/tmp"
            sloth.homeDir
          ];
        };
      };
    }).config.script;

  # The browser is the one that would otherwise reach any readable file on the
  # host through file://, so it gets the strictest shape: a tmpfs $HOME and
  # /tmp for the profile and shared memory, one host bind for output files,
  # plus fonts so screenshots render text. Chromium's own namespace sandbox
  # still starts: bwrap only takes an OUTER user namespace, and the one the
  # renderer builds for itself is created inside it (verified 2026-11-10 with
  # this jail's argv: sandbox policy logs "Activated seccomp-bpf sandbox for
  # process type: renderer"). So the jail is two layers, not one — bwrap's and
  # Chromium's.
  playwright-mcp =
    (mkNixPak {
      config = { sloth, ... }: {
        app.package = playwright-mcp-unwrapped;
        app.binPath = "bin/playwright-mcp";
        dbus.enable = false;
        etc.sslCertificates.enable = true;
        fonts.enable = true;
        bubblewrap = {
          network = true;
          # pi exports TMPDIR for its own spill files, but the jail's /tmp is a
          # fresh tmpfs, so playwright's mkdtemp would target a path that does
          # not exist.
          env.TMPDIR = "/tmp";
          tmpfs = [
            "/tmp"
            sloth.homeDir
          ];
          # The jail's only host path: playwright writes screenshots (and
          # traces, when enabled) under --output-dir, which
          # modules/services-playwright.nix points at /artifacts, and a tmpfs would eat
          # those files when the process exits. Mounted outside $HOME on
          # purpose — nixpak emits binds before the tmpfs mounts, so a bind
          # under the tmpfs $HOME would be hidden by it. Shared so any jailed
          # server that produces files can drop them where the caller can read
          # them. bwrap's --bind-try skips a missing source instead of failing,
          # so the example has to create the directory.
          bind.rw = [
            [
              (sloth.concat' sloth.homeDir "/.cache/mcp-artifacts")
              "/artifacts"
            ]
          ];
        };
      };
    }).config.script;
}
