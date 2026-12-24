{
  description = "pisecplus — a generic declarative pi harness with a sandbox";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    flake-parts.url = "github:hercules-ci/flake-parts";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixpak = {
      url = "github:nixpak/nixpak";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    workmux = {
      url = "github:raine/workmux";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # llm-agents keeps its own nixpkgs pin: forcing it to follow here would
    # rebuild the pi package against a different nixpkgs than home-manager.
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    peon-ping = {
      url = "github:PeonPing/peon-ping";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs:
    let
      inherit (inputs.nixpkgs) lib;

      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      pisecplusLib = import ./lib.nix { inherit lib; };
    in
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      inherit systems;

      imports = [ inputs.flake-parts.flakeModules.easyOverlay ];

      flake = {
        lib = pisecplusLib;

        homeModules = {
          # The peon-ping home module is re-exported here so consumers only
          # need this module to configure programs.peon-ping (with the
          # overlaid pkgs.peon-ping default, including notify-send).
          default = {
            imports = [
              ./modules
              inputs.peon-ping.homeManagerModules.default
            ];
          };
          pi-schema = ./modules/pi-schema.nix;
          pi = ./modules/pi.nix;
          playwright = ./modules/services-playwright.nix;
          playwright-example = ./examples/playwright.nix;
        };
      };

      perSystem =
        { system, pkgs, ... }:
        let
          # pkgs, not final: packages.nix wraps pkgs.playwright-mcp (and
          # pkgs.mcp-nixos) in a jail and needs the package set it is applied
          # to, not the finished overlay output. easyOverlay reruns this with
          # pkgs = prev of the consumer's nixpkgs.
          packages = import ./packages.nix {
            inherit inputs system;
            inherit pkgs;
          };

          # The checks' home-manager config needs the sandboxed MCP packages
          # and pi/workmux defaults, which perSystem's plain pkgs lacks.
          overlaidPkgs = pkgs.extend inputs.self.overlays.default;
        in
        {
          packages = packages // {
            pi = inputs.llm-agents.packages.${system}.pi;
          };

          overlayAttrs = packages // {
            pi = inputs.llm-agents.packages.${system}.pi;
            workmux = inputs.workmux.packages.${system}.default;
          };

          # Imports the module with the playwright example enabled, so the
          # option declarations, generated config and jailed packages all
          # evaluate. The container check is the container sandbox: image,
          # agent-sandbox dir, workmux config.
          checks =
            let
              example =
                (inputs.home-manager.lib.homeManagerConfiguration {
                  pkgs = overlaidPkgs;
                  modules = [
                    inputs.self.homeModules.default
                    {
                      home = {
                        username = "example";
                        homeDirectory = "/home/example";
                        stateVersion = "26.05";
                      };
                      programs.pi = {
                        enable = true;
                        services.playwright.enable = true;
                        settings.packages = [ "npm:pi-peon-adapter@1.1.1" ];
                      };
                      programs.peon-ping.enable = true;
                    }
                  ];
                }).activationPackage;

              container =
                (inputs.home-manager.lib.homeManagerConfiguration {
                  pkgs = overlaidPkgs;
                  modules = [
                    inputs.self.homeModules.default
                    (
                      { config, pkgs, ... }:
                      {
                        home = {
                          username = "example";
                          homeDirectory = "/home/example";
                          stateVersion = "26.05";
                        };
                        programs.pi = {
                          enable = true;
                          settings = {
                            defaultProvider = "deepseek";
                            extensions = [
                              "${config.programs.pi.agentDir}/extensions/inject-context.ts"
                            ];
                            packages = [
                              "npm:pi-sandbox@0.9.0"
                              "npm:pi-subagents@0.90.0"
                              "npm:@narumitw/pi-plan-mode@0.66.2"
                            ];
                          };
                          sandbox = {
                            filesystem.denyRead = [ "~/.ssh" ];
                          };
                          auth.deepseek = {
                            type = "api_key";
                            key = "!cat /run/secrets/deepseek";
                          };
                          container = {
                            enable = true;
                            workmux.enable = true;
                            # Keep the check light: the default tool list
                            # includes workmux, a Tauri build. The image shape
                            # is the same.
                            tools = with pkgs; [
                              bashInteractive
                              coreutils
                            ];
                            extraMounts = [
                              "~/.config/sops-nix/secrets/deepseek-api-key"
                            ];
                          };
                        };
                        programs.mcp = {
                          enable = true;
                          servers.example = {
                            enabled = true;
                            exposure = "deferred";
                            command = pkgs.lib.getExe pkgs.hello;
                          };
                        };
                      }
                    )
                  ];
                }).activationPackage;
            in
            {
              inherit example container;
            };
        };
    };
}
