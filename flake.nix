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

      # Sandboxed MCP servers (plain packages are `<name>-unwrapped`) plus the
      # pi and workmux packages the modules default to. Also reachable through
      # pisecplus.packages, but an overlay lets a consumer's programs.mcp name
      # them as pkgs.<name>.
      overlay =
        final: prev:
        let
          system = final.stdenv.hostPlatform.system;
          # prev, not final: packages.nix wraps pkgs.playwright-mcp (and
          # pkgs.mcp-nixos) in a jail and needs the original package set to
          # build them from.
          packages = import ./packages.nix {
            inherit inputs system;
            pkgs = prev;
          };
        in
        packages
        // {
          pi = inputs.llm-agents.packages.${system}.pi;
          workmux = inputs.workmux.packages.${system}.default;
        };

      pkgsFor =
        system:
        import inputs.nixpkgs {
          inherit system;
          overlays = [ overlay ];
        };
    in
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      inherit systems;

      flake = {
        lib = pisecplusLib;

        overlays.default = overlay;

        homeModules = {
          default = ./modules;
          pi-schema = ./modules/pi-schema.nix;
          pi = ./modules/pi.nix;
          playwright = ./modules/services-playwright.nix;
          playwright-example = ./examples/playwright.nix;
        };
      };

      perSystem =
        { system, ... }:
        {
          packages =
            import ./packages.nix {
              inherit inputs system;
              pkgs = import inputs.nixpkgs { inherit system; };
            }
            // {
              pi = inputs.llm-agents.packages.${system}.pi;
            };

          # Imports the module with the playwright example enabled, so the
          # option declarations, generated config and jailed packages all
          # evaluate. The container check is the container sandbox: image,
          # agent-sandbox dir, workmux config.
          checks =
            let
              example =
                (inputs.home-manager.lib.homeManagerConfiguration {
                  pkgs = pkgsFor system;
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
                      };
                    }
                  ];
                }).activationPackage;

              container =
                (inputs.home-manager.lib.homeManagerConfiguration {
                  pkgs = pkgsFor system;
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
