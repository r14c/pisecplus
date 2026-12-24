# pi secure plus

a generic pi harness, with a pretty nice sandbox. including patterns for
operating sandboxed MCP servers.

Everything is declarative: pi's extension tree is built by Nix from a pinned
`package.json`/`package-lock.json` (`importNpmLock`), local extensions and
skills are built into store paths, and the container sandbox is a nix-built
podman image. pi never installs or updates packages at runtime.

## Security posture

- **Declarative dependencies.** Everything pi loads is built by Nix from pinned
  sources: the npm extension tree comes from a lockfile, pruned to the
  extension list in `settings.packages`; local extensions and skills are store
  paths; the container image is a nix-built `streamLayeredImage`. pi never
  installs or updates packages at runtime, so the code a session can load is
  the code pinned in the flake.
- **Container sandbox (workmux).** Agent panes run in a podman container built
  by the flake, and the container is the filesystem boundary. The host agent
  dir is not mounted; the container gets its own `agent-sandbox` dir whose
  symlinks point only at the pi store paths the image carries, plus explicitly
  configured bind mounts (auth, secrets). Configured MCP servers are carried
  into the container through a writable `mcp.json` copy, with their server
  command closures in the image.
- **Egress control in the agent container.** Inside the container pi-sandbox
  keeps its bwrap network sandbox: commands run in a netns with only loopback,
  and DNS/filtering happen at a host-side proxy that only allows the configured
  domains. Its filesystem sandbox is disabled because the container is the
  filesystem boundary.
- **MCP servers in bwrap jails.** pi-sandbox wraps bash and the built-in
  file tools, not MCP servers — those are plain child processes of pi, so each
  server gets its own nixpak bubblewrap jail: an empty sandbox with read-only
  `/nix/store` and only the network, tmpfs and binds it declares. Plain
  packages are `<name>-unwrapped`; `<name>` is the sandboxed wrapper. The
  playwright jail is two layers: nixpak outside, Chromium's own sandbox inside.

## What's in the box

- **`programs.pi.*` schema** (`modules/pi-schema.nix`) — typed options for
  `settings.json`, `models.json`, `sandbox.json`, `auth.json`,
  `pi-plan-mode.json`, `web-search.json`, plus the declarative build and
  container options.
- **`programs.pi` deployment** (`modules/pi.nix`) — agent dir generation, the
  `pi` wrapper, writable copies of the files pi must be able to rewrite
  (`pi-plan-mode.json`, `mcp.json`, `auth.json`), the merge-at-build-time skills
  tree (bundled skills + `extraSkillDirs`), the extension tree
  (bundled `inject-context.ts` always, plus optional `extensionsSource`), and
  the pinned npm tree.
- **container sandbox** (`programs.pi.container`) — the workmux podman sandbox
  extracted from home-manager: a `streamLayeredImage` with the pi harness and
  tools, a separate `agent-sandbox` agent dir whose store symlinks resolve
  inside the image, and a systemd user oneshot that stream-loads the image and
  re-checks `podman image inspect`. When MCP servers are configured, the
  container agent dir gets a writable `mcp.json` copy and the image carries
  the closures of the configured stdio MCP server commands. `pi-plan-mode.json`
  is not copied into the container; plan mode is an optional extension users
  can bring themselves. Inside the container pi-sandbox keeps its bwrap network
  egress allowlist while its filesystem sandbox is disabled (the container is
  the filesystem boundary).
- **sandboxed MCP server patterns** (`packages.nix`,
  `modules/services-playwright.nix`) — nixpak bubblewrap jails: the plain
  package is `pkgs.<name>-unwrapped`, and `pkgs.<name>` is the sandboxed
  wrapper (`mcp-server-memory`, `mcp-server-memory-web`, `mcp-nixos`,
  `playwright-mcp`). `programs.pi.services.playwright.enable = true;` ships the
  playwright example: the jail, the `programs.mcp` entry, the shared
  `~/.cache/mcp-artifacts` directory bound at `/artifacts`, and the pi-sandbox
  `allowRead` grant.
- **peon-ping integration** (`packages.nix`, `flake.nix`, `modules/pi.nix`) —
  `pkgs.peon-ping` is the flake's peon-ping package joined with `libnotify`
  (so desktop notifications find `notify-send`), `homeModules.default` imports
  the peon-ping home module, and enabling `programs.peon-ping` puts `peon` on
  the pi wrapper's PATH and in `home.packages`, so `pi-peon-adapter` (when
  listed in `programs.pi.settings.packages`) finds it.
- **bundled skills** (`share/skills/`) — `jail-mcp-server` (the scaffold, the
  defaults that must be turned off, the `--bind-try` trap, and how to probe a
  jailed stdio server end to end), `git-commit` (the harness/model co-author
  trailer format used on automated commits), and `memory` (the starter skill
  shipped by the `mcp-server-memory` repo for the knowledge-graph server).

## Usage

```nix
{
  inputs.pisecplus.url = "github:r14c/pisecplus";

  # nixpkgs.overlays = [ inputs.pisecplus.overlays.default ];
  # home-manager sharedModules = [ inputs.pisecplus.homeModules.default ];
  # or in a home-manager module:
  imports = [ inputs.pisecplus.homeModules.default ];
}
```

The module uses `pkgs.pi`, `pkgs.workmux` and the sandboxed `pkgs.*` MCP packages from
`pisecplus.overlays.default`; apply the overlay to `nixpkgs.overlays` (or set
`programs.pi.package` explicitly).

Minimal settings module (declaration and settings stay separate, as
home-manager's module system requires):

```nix
{
  programs.pi = {
    enable = true;

    settings = {
      defaultProvider = "deepseek";
      defaultModel = "deepseek-flash";
      packages = [ "npm:pi-sandbox@0.9.0" "npm:pi-subagents@0.90.0" /* ... */ ];
      extensions = [ "${config.programs.pi.agentDir}/extensions/inject-context.ts" ];
    };

    sandbox = {
      filesystem = {
        denyRead = [ "~/.ssh" "~/.config/sops-nix" ];
        allowRead = [ "~/.cache/mcp-artifacts" ];
      };
      network.allowedDomains = [ "example.org" ];
    };

    auth.deepseek = {
      type = "api_key";
      key = "!cat ${config.sops.secrets.deepseek-api-key.path}";
    };
  };

  # sandboxed MCP server example
  programs.pi.services.playwright.enable = true;

  # container sandbox for workmux agent panes
  programs.pi.container = {
    enable = true;
    workmux.enable = true;
    extraMounts = [ "~/.config/sops-nix/secrets/deepseek-api-key" ];
  };
}
```

### Options

- `programs.pi.enable`, `agentDir`, `auth`, `settings`, `models`, `sandbox`,
  `planMode`, `webSearch` — the pi config schema.
- `programs.pi.package`, `extraRuntimeInputs`, `wrapperEnv`, `agentsMd`,
  `glossary`, `extraSkillDirs`, `extensionsSource`,
  `includeWorkmuxStatus`, `npm` — the declarative build. `npm` derives the
  direct dependencies from pi's own extension list
  (`programs.pi.settings.packages`, `npm:name@version` specs), checks them
  against the pinned catalog lockfile in `npm.npmRoot` (default
  `share/pi-npm`), and prunes the lock to that transitive closure before
  `importNpmLock` builds `node_modules`. `npm = null` leaves npm to pi at
  runtime; the bundled fallback manifest contains just `pi-sandbox`.
- `programs.pi.pins.*` — `enable`, `repo`, `attr`, `audit`. Installs the
  `pi-pins` wrapper (audit the pinned npm tree against OSV, `bump`
  security-driven or `--all` pins, verify with
  `nix build path:<repo>#<attr>` when `repo` is set) and, by default, a daily
  `pi-pins-audit` user timer that notifies on new advisories. The manifest is
  `programs.pi.npm.npmRoot`; pass that as a plain string path so `bump` can
  edit it.
- `programs.pi.container.*` — `enable`, `imageName`, `imageTag`,
  `guestAgentDir`, `agentConfigDir`, `tools`, `extraPackages`,
  `extraStorePaths`, `extraMounts`, `workmux.{enable,extraConfig}`.
- `programs.pi.services.playwright.*` — `enable`, `enabled`, `exposure`.
- `programs.peon-ping.*` — the peon-ping home module (`enable`, `package`,
  `settings`, `installPacks`, ...), re-exported by `homeModules.default`; the
  default package is the overlaid `pkgs.peon-ping`. Config is declarative:
  `~/.openpeon/config.json` is a store symlink, so change `settings` and
  switch instead of running `peon volume`/`peon packs use`/etc.
- `programs.mcp.*` — home-manager's own MCP schema; pi reads `mcp.json` and the
  module copies it writable into the agent dir when `programs.mcp.enable` is
  set with at least one server, and into the container agent dir when the
  container sandbox is enabled (the image includes the server command
  closures).

## Layout

| Path                             | Purpose                                              |
| -------------------------------- | ---------------------------------------------------- |
| `flake.nix`                      | inputs, `overlays.default`, `packages`, `homeModules`, checks |
| `packages.nix`                   | nixpak jail builders + playwright browser trimming   |
| `modules/pi-schema.nix`          | `options.programs.pi` declaration                    |
| `modules/pi.nix`                 | pi deployment + container sandbox config             |
| `modules/services-playwright.nix`| the sandboxed-MCP example as a first-class option     |
| `examples/playwright.nix`        | minimal consumer module enabling that option          |
| `share/pi-npm/`                  | pinned extension tree (`package.json` + lockfile)    |
| `share/pi-pins.cjs`              | `pi-pins` audit/bump implementation                  |
| `share/pi-extensions/`           | bundled extensions (inject-context)                  |
| `share/skills/`                  | bundled skills (`jail-mcp-server`, `git-commit`, `memory`) |

## Building

```bash
nix build '.#checks.x86_64-linux.example'
```
