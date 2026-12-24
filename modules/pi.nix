# programs.pi deployment
#
# Builds everything pi reads from the options declared in pi-schema.nix:
# the agent dir config files, the declaratively built extension tree (pinned
# npm packages + local extensions + skills), the pi wrapper, writable copies
# of the files pi must be able to rewrite, and the podman container sandbox.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.pi;
  pisecplusLib = import ../lib.nix { inherit lib; };
  inherit (pisecplusLib) removeNull;

  jfmt = pkgs.formats.json { };
  json = v: if v == null then { } else removeNull v;

  # pi's extension tree is pinned and built here; pi never installs or updates
  # npm packages itself. The direct dependencies are derived from pi's own
  # extension list (programs.pi.settings.packages, npm: specs); the lockfile in
  # npmRoot is the pinned catalog of versions, and the transitive closure is
  # pruned to exactly what that extension list needs.
  npmCatalog =
    if cfg.npm == null then
      null
    else
      builtins.fromJSON (builtins.readFile "${cfg.npm.npmRoot}/package-lock.json");

  npmManifest =
    if cfg.npm == null then
      null
    else
      builtins.fromJSON (builtins.readFile "${cfg.npm.npmRoot}/package.json");

  npmLockPackages = if npmCatalog == null then { } else npmCatalog.packages or { };

  npmLockVersion =
    name:
    let
      key = "node_modules/${name}";
    in
    if npmLockPackages ? ${key} then npmLockPackages.${key}.version or null else null;

  parseNpmSpec =
    spec:
    let
      raw = if builtins.isAttrs spec then spec.source or "" else spec;
      rest = lib.removePrefix "npm:" raw;
      scoped = builtins.match "@([^/@]+)/([^@]+)@(.+)" rest;
      plain = builtins.match "([^@]+)@(.+)" rest;
      scopedNoV = builtins.match "@([^/@]+)/([^@]+)" rest;
      plainNoV = builtins.match "([^@]+)" rest;
    in
    if !lib.hasPrefix "npm:" raw then
      throw "programs.pi.npm: package '${raw}' is not an npm: spec; declarative builds only support pinned npm packages (set programs.pi.npm = null to let pi manage other sources)"
    else if scoped != null then
      {
        name = "@${builtins.elemAt scoped 0}/${builtins.elemAt scoped 1}";
        version = builtins.elemAt scoped 2;
      }
    else if plain != null then
      {
        name = builtins.elemAt plain 0;
        version = builtins.elemAt plain 1;
      }
    else if scopedNoV != null then
      {
        name = "@${builtins.elemAt scopedNoV 0}/${builtins.elemAt scopedNoV 1}";
        version = null;
      }
    else if plainNoV != null then
      {
        name = builtins.elemAt plainNoV 0;
        version = null;
      }
    else
      throw "programs.pi.npm: cannot parse package spec '${raw}'";

  settingsPackageSpecs =
    if cfg.settings != null && cfg.settings.packages != null then cfg.settings.packages else null;

  npmSpecs =
    if cfg.npm == null then
      [ ]
    else if settingsPackageSpecs != null then
      map parseNpmSpec settingsPackageSpecs
    else
      lib.mapAttrsToList (name: version: {
        inherit name version;
      }) (npmManifest.dependencies or { });

  derivedNpmDeps = lib.listToAttrs (
    map (
      spec:
      let
        pinned = npmLockVersion spec.name;
      in
      if pinned == null then
        throw "programs.pi.npm: '${spec.name}' is not in ${toString cfg.npm.npmRoot}/package-lock.json (add it and refresh the lockfile)"
      else if spec.version != null && spec.version != pinned then
        throw "programs.pi.npm: ${spec.name}@${spec.version} does not match the pinned version ${pinned}"
      else
        {
          name = spec.name;
          value = pinned;
        }
    ) npmSpecs
  );

  parentOfNpmPath =
    path:
    let
      parts = lib.splitString "/node_modules/" path;
    in
    if builtins.length parts <= 1 then "" else lib.concatStringsSep "/node_modules/" (lib.init parts);

  resolveNpmPath =
    parent: dep:
    let
      cand = (if parent == "" then "" else "${parent}/") + "node_modules/${dep}";
    in
    if npmLockPackages ? ${cand} then
      cand
    else if parent == "" then
      null
    else
      resolveNpmPath (parentOfNpmPath parent) dep;

  collectNpmPaths =
    queue: seen:
    if queue == [ ] then
      seen
    else
      let
        path = builtins.head queue;
        rest = builtins.tail queue;
        entry = npmLockPackages.${path};
        deps =
          (builtins.attrNames (entry.dependencies or { }))
          ++ (builtins.attrNames (entry.optionalDependencies or { }));
        children = lib.unique (lib.filter (p: p != null) (map (dep: resolveNpmPath path dep) deps));
        new = lib.filter (p: !(seen ? ${p})) children;
      in
      collectNpmPaths (rest ++ new) (seen // lib.genAttrs new (_: true));

  npmStartPaths = lib.unique (
    lib.filter (p: p != null) (map (name: resolveNpmPath "" name) (builtins.attrNames derivedNpmDeps))
  );

  prunedNpmPackages =
    if cfg.npm == null then
      { }
    else
      let
        root = (npmLockPackages."" or { }) // {
          dependencies = derivedNpmDeps;
        };
        closure = collectNpmPaths npmStartPaths (lib.genAttrs npmStartPaths (_: true));
      in
      lib.genAttrs (builtins.attrNames closure) (p: npmLockPackages.${p}) // { "" = root; };

  npmPackageJson =
    if cfg.npm == null then null else npmManifest // { dependencies = derivedNpmDeps; };

  npmPackageLock = if cfg.npm == null then null else npmCatalog // { packages = prunedNpmPackages; };

  npmPackageJsonFile =
    if cfg.npm == null then
      null
    else
      pkgs.writeText "pi-npm-package.json" (builtins.toJSON npmPackageJson);

  npmPackageLockFile =
    if cfg.npm == null then
      null
    else
      pkgs.writeText "pi-npm-package-lock.json" (builtins.toJSON npmPackageLock);

  piNpm =
    if cfg.npm == null then
      null
    else
      pkgs.importNpmLock.buildNodeModules {
        nodejs = cfg.npm.nodejs;
        package = npmPackageJson;
        packageLock = npmPackageLock;
        derivationArgs = {
          npmFlags = cfg.npm.npmFlags;
        };
      };

  piPins =
    if cfg.npm == null then
      null
    else
      pkgs.writeShellApplication {
        name = "pi-pins";
        runtimeInputs = [
          cfg.npm.nodejs
          pkgs.libnotify
        ];
        text = ''
          export PI_PINS_MANIFEST=${lib.escapeShellArg (toString cfg.npm.npmRoot)}
          export PI_PINS_SEMVER=${lib.escapeShellArg "${cfg.npm.nodejs}/lib/node_modules/npm/node_modules/semver"}
          export PI_PINS_ATTR=${lib.escapeShellArg cfg.pins.attr}
          ${lib.optionalString (cfg.pins.repo != null) (
            "export PI_PINS_REPO=${lib.escapeShellArg cfg.pins.repo}"
          )}
          exec node ${../share/pi-pins.cjs} "$@"
        '';
      };

  pinsEnabled = cfg.pins.enable && cfg.npm != null;

  pi-extensions = pkgs.runCommand "pi-extensions" { } ''
    mkdir -p $out
    # pisecplus's bundled extensions (inject-context.ts, which appends the
    # harness/model/MCP manifest to the system prompt) are always included and
    # auto-discovered from <agentDir>/extensions.
    cp -r ${../share/pi-extensions}/. $out/
    ${lib.optionalString (cfg.extensionsSource != null) ''
      cp -r ${cfg.extensionsSource}/. $out/
    ''}
    chmod -R u+w $out
    ${lib.optionalString (cfg.includeWorkmuxStatus && pkgs ? workmux) ''
      for f in ${pkgs.workmux.src}/resources/pi/extensions/workmux-status.ts \
               ${pkgs.workmux.src}/.pi/extensions/workmux-status.ts; do
        if [ -f "$f" ]; then
          cp "$f" $out/workmux-status.ts
          break
        fi
      done
      if [ ! -f $out/workmux-status.ts ]; then
        echo "workmux-status.ts not found in ${pkgs.workmux.src}" >&2
        exit 1
      fi
    ''}
  '';

  # pi discovers a skill as any directory under ${agentDir}/skills that holds a
  # SKILL.md. Merging at build time keeps the whole tree one store path (a
  # symlinked dir cannot have entries added inside it) and turns a duplicate
  # skill name into a build error rather than a silent overwrite.
  skillSources = [ ../share/skills ] ++ cfg.extraSkillDirs;
  pi-skills = pkgs.runCommand "pi-skills" { } ''
    mkdir -p $out
    for src in ${lib.concatMapStringsSep " " (p: "${p}") skillSources}; do
      for d in "$src"/*; do
        [ -e "$d" ] || continue
        name=$(basename "$d")
        if [ -e "$out/$name" ]; then
          echo "duplicate skill: $name" >&2
          exit 1
        fi
        cp -r "$d" "$out/$name"
      done
    done
  '';

  pi-settings = jfmt.generate "pi-settings" (json cfg.settings);
  pi-models = jfmt.generate "pi-models" (json cfg.models);
  pi-sandbox = jfmt.generate "pi-sandbox" (json cfg.sandbox);
  pi-web-search = jfmt.generate "pi-web-search" (json cfg.webSearch);
  pi-auth = jfmt.generate "pi-auth" (json cfg.auth);
  pi-plan-mode = jfmt.generate "pi-plan-mode" (json cfg.planMode);

  # mcp.json is written by home-manager's programs.mcp module; pi reads the
  # same file from its agent dir. The copy installed by activation is
  # writable because `/mcp` saves enable/exposure toggles back to it.
  mcpJsonSource =
    let
      mcp = config.programs.mcp or null;
    in
    if mcp != null && mcp.enable && mcp.servers != { } then
      config.xdg.configFile."mcp/mcp.json".source
    else
      null;

  # peon-ping is configured through its own home-manager module (imported by
  # homeModules.default). When enabled, put its package on the pi wrapper's
  # PATH (pi-peon-adapter shells out to `peon`) and in home.packages so the
  # CLI is available in sessions and to units that call it.
  peonPing =
    if (config.programs ? peon-ping) && config.programs.peon-ping.enable then
      config.programs.peon-ping.package
    else
      null;

  piWrapper = pkgs.writeShellApplication {
    name = "pi";
    runtimeInputs = [
      cfg.package
      pkgs.nodejs_24
      pkgs.socat
      pkgs.bubblewrap
    ]
    ++ lib.optional (peonPing != null) peonPing
    ++ cfg.extraRuntimeInputs;
    text = ''
      export PI_CODING_AGENT_DIR="''${PI_CODING_AGENT_DIR:-${cfg.agentDir}}"
      # pi writes truncated tool output (pi-bash-*.log, pi-mcp-*.txt) into
      # os.tmpdir() and never deletes it, so keep that spill in one
      # user-private directory instead of scattering /tmp. The sandbox runtime
      # sets its own TMPDIR for tool commands.
      export TMPDIR="''${TMPDIR:-/tmp/pi-mcp}"

      mkdir -p "$TMPDIR"
      chmod 700 "$TMPDIR"

      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: value: "export ${name}=${lib.escapeShellArg value}") cfg.wrapperEnv
      )}

      exec pi "$@"
    '';
  };

  # ── container sandbox ──────────────────────────────────────────────

  container = cfg.container;
  imageRef = "${container.imageName}:${container.imageTag}";

  expandHome =
    p: if lib.hasPrefix "~/" p then "${config.home.homeDirectory}/${lib.removePrefix "~/" p}" else p;

  normalizeMount =
    m:
    if builtins.isString m then
      {
        hostPath = m;
        guestPath = expandHome m;
      }
    else
      {
        inherit (m) hostPath;
        guestPath = if m.guestPath == null then expandHome m.hostPath else m.guestPath;
      };

  containerMounts = map normalizeMount (
    lib.optional (cfg.auth != null) {
      hostPath = "${config.xdg.configHome}/pi/agent/auth.json";
      guestPath = "/tmp/pi-auth/auth.json";
    }
    ++ container.extraMounts
  );
  guestDirs = lib.filter (d: d != "/" && d != "") (
    lib.unique (map (m: builtins.dirOf m.guestPath) containerMounts)
  );
  mkdirDirs = lib.unique (
    [
      "/tmp"
      container.homeDirectory
    ]
    ++ guestDirs
  );
  mkdirDirsRel = lib.concatMapStringsSep " " (
    d: lib.escapeShellArg (lib.removePrefix "/" d)
  ) mkdirDirs;
  chmodDirs = lib.unique (
    lib.filter (d: lib.hasPrefix "/tmp" d || d == container.homeDirectory) mkdirDirs
  );
  chmodDirsRel = lib.concatMapStringsSep " " (
    d: lib.escapeShellArg (lib.removePrefix "/" d)
  ) chmodDirs;

  # The podman sandbox gets its own agent dir because the host agent dir's
  # files are symlinks through the whole home-manager-files generation, whose
  # closure is many gigabytes. These links target just the pi store paths the
  # image also carries, so they resolve inside the container.
  piSandboxSettings = jfmt.generate "pi-settings-sandbox" (
    let
      base = json cfg.settings;
      extensions = lib.optionals (base ? extensions && base.extensions != null) base.extensions;
    in
    removeNull (
      base
      // {
        extensions = map (
          e: "${pi-extensions}/${lib.removePrefix "${cfg.agentDir}/extensions/" e}"
        ) extensions;
      }
    )
  );

  # The container is the filesystem boundary; keep pi-sandbox for its bwrap
  # network egress allowlist only.
  piSandboxConfig = jfmt.generate "pi-sandbox-sandboxed" (
    let
      base = json cfg.sandbox;
    in
    base
    // {
      filesystem = (base.filesystem or { }) // {
        disabled = true;
      };
    }
  );

  piSandboxAgents =
    if cfg.agentsMd != null then
      pkgs.writeText "pi-sandbox-AGENTS.md" (builtins.readFile cfg.agentsMd)
    else
      null;

  piSandboxGlossary =
    if cfg.glossary != null then
      pkgs.writeText "pi-sandbox-glossary.json" (builtins.readFile cfg.glossary)
    else
      null;

  workmuxSandboxEtc = pkgs.runCommand "pi-container-etc" { } ''
    mkdir -p $out/etc
    cat > $out/etc/passwd <<EOF
    root:x:0:0:root:/root:/bin/sh
    ${container.userName}:x:${toString container.uid}:${toString container.gid}:${container.userName}:${container.homeDirectory}:/bin/sh
    EOF
    cat > $out/etc/group <<EOF
    root:x:0:
    ${container.userName}:x:${toString container.gid}:
    EOF
  '';

  workmuxSandboxUsrBinEnv = pkgs.runCommand "pi-container-usr-bin-env" { } ''
    mkdir -p $out/usr/bin
    ln -s ${pkgs.coreutils}/bin/env $out/usr/bin/env
  '';

  containerStorePaths = [
    piWrapper
    pi-extensions
    pi-skills
    pi-models
    piSandboxSettings
    piSandboxConfig
  ]
  ++ lib.optional (cfg.npm != null) piNpm
  ++ lib.optional (cfg.webSearch != null) pi-web-search
  ++ lib.optional (cfg.agentsMd != null) piSandboxAgents
  ++ lib.optional (cfg.glossary != null) piSandboxGlossary
  # mcp.json is included so the server commands it names pull their store
  # closures into the image. The container agent dir gets a writable copy,
  # not a symlink, because `/mcp` writes enable/exposure toggles back to it.
  ++ lib.optional (mcpJsonSource != null) mcpJsonSource
  ++ container.extraStorePaths;

  # Content is dummy; the file's store-path references are what pull the pi
  # closures into the image without their trees landing at /.
  containerClosure = pkgs.runCommand "pi-container-store-paths" { } ''
    mkdir -p $out/etc/pi-container
    printf '%s\n' ${
      lib.concatStringsSep " " (map (p: lib.escapeShellArg (toString p)) containerStorePaths)
    } \
      > $out/etc/pi-container/store-paths
  '';

  workmuxSandboxImage = pkgs.dockerTools.streamLayeredImage {
    name = container.imageName;
    tag = container.imageTag;
    extraCommands = ''
      mkdir -p ${mkdirDirsRel}
      chmod 1777 ${chmodDirsRel}
    '';
    contents = [
      (pkgs.buildEnv {
        name = "pi-container-root";
        paths = (container.tools ++ container.extraPackages) ++ [
          piWrapper
          workmuxSandboxUsrBinEnv
          workmuxSandboxEtc
          containerClosure
        ];
        pathsToLink = [
          "/bin"
          "/etc"
          "/usr"
        ];
      })
    ];
    config = {
      Cmd = [ "/bin/bash" ];
      Env = [
        "PATH=/usr/local/bin:/usr/bin:/bin"
        "HOME=${container.homeDirectory}"
        "PI_CODING_AGENT_DIR=${container.guestAgentDir}"
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "CURL_CA_BUNDLE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "GIT_SSL_CAINFO=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "LANG=C.UTF-8"
      ];
    };
  };

  workmuxSandboxLoad = pkgs.writeShellApplication {
    name = "pi-container-image-load";
    runtimeInputs = [
      pkgs.podman
      pkgs.coreutils
    ];
    text = ''
      stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/pi-container-image/stamp"
      mkdir -p "$(dirname "$stamp")"
      if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "${workmuxSandboxImage}" ] &&
        podman image inspect ${lib.escapeShellArg imageRef} >/dev/null 2>&1; then
        exit 0
      fi
      echo "Loading pi container sandbox image..." >&2
      ${workmuxSandboxImage} | podman load
      printf '%s' "${workmuxSandboxImage}" > "$stamp"
    '';
  };

  tildePath =
    p:
    if lib.hasPrefix "${config.home.homeDirectory}/" p then
      "~/${lib.removePrefix "${config.home.homeDirectory}/" p}"
    else
      p;

  renderMount =
    m:
    let
      n = normalizeMount m;
    in
    [
      "    - host_path: ${tildePath n.hostPath}"
      "      guest_path: ${n.guestPath}"
    ];

  workmuxYaml =
    lib.concatStringsSep "\n" (
      [
        "nerdfont: true"
        "merge_strategy: rebase"
        "agent: pi"
        "# \`pi\` resolves to the nix wrapper on the host and to the same wrapper in"
        "# the podman image; \`type\` keeps pi's prompt-injection format and status hooks."
        "agents:"
        "  pi:"
        "    command: pi"
        "    type: pi"
        "# Image and sandbox agent dir are defined by programs.pi.container."
        "sandbox:"
        "  enabled: true"
        "  image: ${imageRef}"
        "  agent_config_dir: ${tildePath container.agentConfigDir}"
        "  container:"
        "    runtime: podman"
      ]
      ++ (
        if containerMounts == [ ] then
          [ "  extra_mounts: []" ]
        else
          [ "  extra_mounts:" ] ++ lib.concatMap renderMount containerMounts
      )
      ++ [
        "status_format: false"
        "panes:"
        "  - command: <agent>"
        "    focus: true"
        "  - split: horizontal"
      ]
      ++ lib.optionals (container.workmux.extraConfig != "") [ container.workmux.extraConfig ]
    )
    + "\n";

in
{
  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home.packages = [
        piWrapper
      ]
      ++ lib.optional pinsEnabled piPins
      ++ lib.optional (peonPing != null) peonPing;

      home.file = {
        "${cfg.agentDir}/models.json".source = pi-models;
        "${cfg.agentDir}/settings.json".source = pi-settings;
        "${cfg.agentDir}/sandbox.json".source = pi-sandbox;
        "${cfg.agentDir}/skills".source = pi-skills;
        "${cfg.agentDir}/extensions".source = pi-extensions;
        # pi's compiled-in default config root is ~/.pi/agent, but we run with
        # PI_CODING_AGENT_DIR set to the XDG agentDir. Extensions that hardcode
        # the default must land in the same tree, so make ~/.pi the live root:
        # a link to the whole XDG dir, not a copy. The target is created by the
        # entries above.
        ".pi".source = config.lib.file.mkOutOfStoreSymlink "${config.xdg.configHome}/pi";
      }
      // lib.optionalAttrs (cfg.agentsMd != null) {
        "${cfg.agentDir}/AGENTS.md".source = cfg.agentsMd;
      }
      // lib.optionalAttrs (cfg.glossary != null) {
        "${cfg.agentDir}/glossary.json".source = cfg.glossary;
      }
      // lib.optionalAttrs (cfg.npm != null) {
        # pi loads npm packages by reading node_modules/<name>/package.json
        # under this directory and only installs when one is missing or its
        # version fails the declared range. With exact versions in
        # settings.json and the matching tree from the store, pi never reaches
        # for the registry; `pi update --extensions` is a no-op for pinned
        # packages. A runtime `pi install` still wants a writable npm dir and
        # will fail.
        "${cfg.agentDir}/npm/package.json".source = npmPackageJsonFile;
        "${cfg.agentDir}/npm/package-lock.json".source = npmPackageLockFile;
        "${cfg.agentDir}/npm/node_modules".source = "${piNpm}/node_modules";
      }
      // lib.optionalAttrs (cfg.webSearch != null) {
        "${cfg.agentDir}/web-search.json".source = pi-web-search;
      };

      # Three files must be regular, pi-writable files rather than nix-store
      # symlinks, so activation installs copies of them:
      #
      # - pi-plan-mode.json: pi-plan-mode opens it with O_NOFOLLOW and reports
      #   "settings path is not a regular file", silently ignoring the file.
      # - mcp.json: `/mcp` saves enable/exposure changes back to the file that
      #   defines the server, which a store symlink refuses. The copy is
      #   rewritten on every activation, so a session can toggle servers and
      #   the next switch restores the declared defaults.
      # - auth.json: pi takes a credential-store lock next to the *resolved*
      #   file, so through a store symlink the lock path is
      #   /nix/store/<hash>-pi-auth.lock and mkdir fails with EROFS.
      home.activation.writePiWritableConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        ${lib.optionalString (cfg.planMode != null) ''
          install -Dm600 ${pi-plan-mode} ${cfg.agentDir}/pi-plan-mode.json
        ''}
        ${lib.optionalString (mcpJsonSource != null) ''
          install -Dm600 ${mcpJsonSource} ${cfg.agentDir}/mcp.json
        ''}
        ${lib.optionalString (cfg.auth != null) ''
          install -Dm600 ${pi-auth} ${cfg.agentDir}/auth.json
        ''}
      '';
    })
    (lib.mkIf (cfg.enable && pinsEnabled && cfg.pins.audit) {
      systemd.user.services.pi-pins-audit = {
        Unit.Description = "Check pinned pi extensions for security advisories";
        Service = {
          Type = "oneshot";
          ExecStart = "${piPins}/bin/pi-pins audit --notify";
          # notify-send needs the session bus; the user manager may not have
          # DBUS_SESSION_BUS_ADDRESS in its environment under linger. %t is
          # the user runtime dir (/run/user/<uid>), available at unit runtime;
          # home.uid is null in standalone home-manager.
          Environment = [ "DBUS_SESSION_BUS_ADDRESS=unix:path=%t/bus" ];
          # OSV querybatch plus per-advisory fetches can outlast the 90s default.
          TimeoutStartSec = "300";
        };
      };

      systemd.user.timers.pi-pins-audit = {
        Unit.Description = "Daily pi extension pin security check";
        Timer = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    })
    (lib.mkIf (cfg.enable && container.enable) {
      home.activation.writePiContainerConfig = lib.hm.dag.entryAfter [ "writePiWritableConfig" ] ''
        dir="${container.agentConfigDir}"
        install -d -m 700 "$dir"
        ${lib.optionalString (cfg.npm != null) ''install -d -m 700 "$dir/npm"''}
        ln -sfnT ${piSandboxSettings} "$dir/settings.json"
        ln -sfnT ${pi-models} "$dir/models.json"
        ln -sfnT ${piSandboxConfig} "$dir/sandbox.json"
        ${lib.optionalString (cfg.agentsMd != null) ''ln -sfnT ${piSandboxAgents} "$dir/AGENTS.md"''}
        ${lib.optionalString (cfg.glossary != null) ''ln -sfnT ${piSandboxGlossary} "$dir/glossary.json"''}
        ln -sfnT ${pi-extensions} "$dir/extensions"
        ln -sfnT ${pi-skills} "$dir/skills"
        ${lib.optionalString (cfg.npm != null) ''
          ln -sfnT ${piNpm}/node_modules "$dir/npm/node_modules"
          install -Dm644 ${npmPackageJsonFile} "$dir/npm/package.json"
          install -Dm644 ${npmPackageLockFile} "$dir/npm/package-lock.json"
        ''}
        ${lib.optionalString (cfg.webSearch != null) ''ln -sfnT ${pi-web-search} "$dir/web-search.json"''}
        ${lib.optionalString (mcpJsonSource != null) ''install -Dm600 ${mcpJsonSource} "$dir/mcp.json"''}
        ${lib.optionalString (cfg.auth != null) ''ln -sfnT /tmp/pi-auth/auth.json "$dir/auth.json"''}
      '';

      systemd.user.services.pi-container-image = {
        Unit.Description = "Load the pi container sandbox image";
        Service = {
          Type = "oneshot";
          ExecStart = "${workmuxSandboxLoad}/bin/pi-container-image-load";
          TimeoutStartSec = "300";
        };
        Install.WantedBy = [ "default.target" ];
      };
    })
    (lib.mkIf (cfg.enable && container.enable && container.workmux.enable) {
      xdg.configFile."workmux/config.yaml".text = workmuxYaml;
    })
  ];
}
