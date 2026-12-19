# The sandboxed MCP server example, shipped as an opt-in option: playwright.
#
# `programs.pi.services.playwright.enable = true;` wires the pieces a sandboxed
# MCP server needs, and exercises several sandbox features at once:
#
#   1. the nixpak jail          packages.nix: playwright-mcp
#   2. the programs.mcp entry   command, env, args
#   3. the shared artifact dir  ~/.cache/mcp-artifacts bound at /artifacts
#   4. the pi sandbox grant     allowRead on ~/.cache/mcp-artifacts
#
# Requires pisecplus' overlay on nixpkgs so pkgs.playwright-mcp (the jailed
# wrapper) exists; pkgs.playwright-mcp-unwrapped is the plain package.
#
# The four playwright-specific traps are documented at their fixes in
# packages.nix and below: browser build (trimmed, but both chromium builds
# kept), user-data dir (inside the jail's tmpfs, not the read-only store),
# TMPDIR (the jail's /tmp), and Chromium's own sandbox (kept on via
# PLAYWRIGHT_MCP_SANDBOX=true).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.pi.services.playwright;
in
{
  options.programs.pi.services.playwright = {
    enable = lib.mkEnableOption "the jailed playwright MCP server";

    enabled = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether the server starts enabled in pi's mcp.json.";
    };

    exposure = lib.mkOption {
      type = lib.types.enum [
        "deferred"
        "direct"
        "codemode"
      ];
      default = "deferred";
      description = ''
        How pi exposes the server's tools. Deferred — ~25 tools, only worth
        declaring when a task needs a page; tool_search loads them on demand.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.mcp = {
      enable = lib.mkDefault true;

      # Browser control over CDP: navigate, click, fill, snapshot, screenshot,
      # read console/network. Jailed like the other servers: no host path is
      # bound, so file:// reaches nothing of the user's (and playwright-mcp
      # blocks the file: protocol anyway).
      #
      # Chromium keeps its OWN sandbox: bwrap takes the outer user namespace
      # and the renderer's nested one starts inside it, so no --no-sandbox.
      # The switch is the env var, not the flag — `--sandbox` maps to
      # chromiumSandbox "undefined", whose Linux default for
      # chromium/chrome-for-testing is false, i.e. a no-op.
      # PLAYWRIGHT_MCP_SANDBOX is read as a real value and wins.
      #
      # PLAYWRIGHT_MCP_USER_DATA_DIR has to be set: without it the package
      # wrapper exports PLAYWRIGHT_MCP_ISOLATED=1, and the profile would go
      # into PLAYWRIGHT_BROWSERS_PATH, which points at the read-only store.
      servers.playwright = {
        enabled = cfg.enabled;
        exposure = cfg.exposure;
        command = lib.getExe pkgs.playwright-mcp;
        env = {
          PLAYWRIGHT_MCP_USER_DATA_DIR = "/tmp/playwright-profile";
          PLAYWRIGHT_MCP_SANDBOX = "true";
        };
        args = [
          "--headless"
          # Matches the bind.rw in packages.nix; without it screenshots go to
          # <cwd>/.playwright-mcp inside the jail's tmpfs $HOME, where they are
          # unreadable and then discarded. The host side of that bind is
          # ~/.cache/mcp-artifacts, where the caller reads them. A screenshot
          # `filename` is resolved against the session cwd unless it is
          # absolute, so /artifacts/<name> is the only way to pick a name.
          "--output-dir"
          "/artifacts"
        ];
      };
    };

    # Jailed MCP servers get one shared writable host directory, so what a
    # browser writes survives the jail. The .keep file is what creates the
    # directory — bwrap --bind-try skips a missing source rather than failing,
    # so the path must already exist.
    xdg.cacheFile."mcp-artifacts/.keep".text = "";

    # pi-sandbox does not cover MCP servers, but the agent's own `read` tool
    # does need to see the screenshots the jailed browser wrote.
    programs.pi.sandbox = {
      filesystem.allowRead = [ "~/.cache/mcp-artifacts" ];
    };
  };
}
