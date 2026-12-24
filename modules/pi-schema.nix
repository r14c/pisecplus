# programs.pi option schema
# Based on pi v0.82.0 settings.json / models.json / sandbox.json specs
#
# This defines typed options for the three config files pi reads:
#   settings.json  — general settings (provider, theme, packages, etc.)
#   models.json    — custom provider/model definitions
#   sandbox.json   — filesystem/network sandbox restrictions
#
# Each top-level key uses freeformType so arbitrary future pi fields still
# work — you only get type errors for the fields declared below.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  inherit (lib) types mkOption mkEnableOption;

  # ── helpers ──────────────────────────────────────────────────────────

  # A JSON-safe value that accepts any leaf / list / attrset.
  jsonAtom = types.oneOf [
    types.str
    types.path
    types.int
    types.float
    types.bool
    # types.null
  ];

  jsonValue = types.oneOf [
    jsonAtom
    (types.listOf (types.either jsonAtom (types.attrsOf types.anything)))
    (types.attrsOf types.anything)
  ];

  # ── settings.json options ────────────────────────────────────────────

  setting = type: default: mkOption { inherit type default; };

  settingsOptions = {

    # Provider & model selection
    defaultProvider = setting (types.nullOr types.str) null;
    defaultModel = setting (types.nullOr types.str) null;
    defaultThinkingLevel = setting (types.nullOr (
      types.enum [
        "off"
        "minimal"
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ]
    )) null;

    # UI / display
    theme = setting types.str "dark";
    quietStartup = setting types.bool false;
    tuiMode = setting (types.enum [
      "regular"
      "fullscreen"
    ]) "fullscreen";
    externalEditor = setting (types.nullOr types.str) null;
    defaultProjectTrust = setting (types.enum [
      "ask"
      "always"
      "never"
    ]) "ask";
    collapseChangelog = setting types.bool false;
    doubleEscapeAction = setting (types.enum [
      "tree"
      "fork"
      "none"
    ]) "tree";
    treeFilterMode = setting (types.enum [
      "default"
      "no-tools"
      "user-only"
      "labeled-only"
      "all"
    ]) "default";
    editorPaddingX = setting (types.ints.between 0 3) 0;
    outputPad = setting (types.ints.between 0 1) 1;
    autocompleteMaxVisible = setting (types.ints.between 3 20) 5;
    showHardwareCursor = setting types.bool false;
    hideThinkingBlock = setting types.bool false;
    showCacheMissNotices = setting types.bool false;

    # Telemetry
    enableInstallTelemetry = setting types.bool true;
    enableAnalytics = setting types.bool false;
    trackingId = setting (types.nullOr types.str) null;

    # Network
    httpProxy = setting (types.nullOr types.str) null;
    transport = setting (types.enum [
      "auto"
      "sse"
      "websocket"
      "websocket-cached"
    ]) "auto";
    httpIdleTimeoutMs = setting (types.nullOr types.ints.unsigned) null;
    websocketConnectTimeoutMs = setting (types.nullOr types.ints.unsigned) null;

    # Shell
    shellPath = setting (types.nullOr types.str) null;
    shellCommandPrefix = setting (types.nullOr types.str) null;
    npmCommand = setting (types.nullOr (types.listOf types.str)) null;

    # Sessions
    sessionDir = setting (types.nullOr types.str) null;

    # Packages & resources
    packages = mkOption {
      type = types.nullOr (
        types.listOf (
          types.either types.str (
            types.submodule {
              options = {
                source = mkOption {
                  type = types.str;
                  description = "Package source (npm package name or git URL).";
                };
                skills = mkOption {
                  type = types.nullOr (types.listOf types.str);
                  default = null;
                  description = "Filter: only load these skills from the package.";
                };
                extensions = mkOption {
                  type = types.nullOr (types.listOf types.str);
                  default = null;
                  description = "Filter: only load these extensions from the package.";
                };
              };
            }
          )
        )
      );
      default = null;
      description = "npm/git packages to load resources from.";
    };

    extensions = setting (types.nullOr (types.listOf types.str)) null;
    skills = setting (types.nullOr (types.listOf types.str)) null;
    prompts = setting (types.nullOr (types.listOf types.str)) null;
    themes = setting (types.nullOr (types.listOf types.str)) null;
    enableSkillCommands = setting types.bool true;

    # Model cycling
    enabledModels = setting (types.nullOr (types.listOf types.str)) null;

    # Thinking budgets
    thinkingBudgets = setting (types.nullOr (types.attrsOf types.ints.unsigned)) null;

    # Compaction
    compaction = mkOption {
      description = "Session compaction settings.";
      type = types.nullOr (
        types.submodule {
          options = {
            enabled = setting types.bool true;
            reserveTokens = setting (types.nullOr types.ints.unsigned) null;
            keepRecentTokens = setting (types.nullOr types.ints.unsigned) null;
          };
        }
      );
      default = null;
    };

    # Branch summary
    branchSummary = mkOption {
      description = "Branch summarization settings.";
      type = types.nullOr (
        types.submodule {
          options = {
            reserveTokens = setting types.ints.unsigned 16384;
            skipPrompt = setting types.bool false;
          };
        }
      );
      default = null;
    };

    # Retry
    retry = mkOption {
      description = "Retry settings for transient errors.";
      type = types.nullOr (
        types.submodule {
          options = {
            enabled = setting types.bool true;
            maxRetries = setting types.ints.unsigned 3;
            baseDelayMs = setting types.ints.unsigned 2000;
            provider = mkOption {
              description = "Provider/SDK-level retry settings.";
              type = types.nullOr (
                types.submodule {
                  options = {
                    timeoutMs = setting (types.nullOr types.ints.unsigned) null;
                    maxRetries = setting types.ints.unsigned 0;
                    maxRetryDelayMs = setting types.ints.unsigned 60000;
                  };
                }
              );
              default = null;
            };
          };
        }
      );
      default = null;
    };

    # Message delivery
    steeringMode = setting (types.enum [
      "all"
      "one-at-a-time"
    ]) "one-at-a-time";
    followUpMode = setting (types.enum [
      "all"
      "one-at-a-time"
    ]) "one-at-a-time";

    # Terminal & images
    terminal = mkOption {
      description = "Terminal display settings.";
      type = types.nullOr (
        types.submodule {
          options = {
            showImages = setting types.bool true;
            imageWidthCells = setting types.ints.unsigned 60;
            clearOnShrink = setting types.bool false;
          };
        }
      );
      default = null;
    };
    images = mkOption {
      description = "Image handling settings.";
      type = types.nullOr (
        types.submodule {
          options = {
            autoResize = setting types.bool true;
            blockImages = setting types.bool false;
          };
        }
      );
      default = null;
    };

    # Warnings
    warnings = mkOption {
      description = "Warning toggles.";
      type = types.nullOr (
        types.submodule {
          options = {
            anthropicExtraUsage = setting types.bool true;
          };
        }
      );
      default = null;
    };

    # Markdown
    markdown = mkOption {
      description = "Markdown rendering settings.";
      type = types.nullOr (
        types.submodule {
          options = {
            codeBlockIndent = setting types.str "  ";
          };
        }
      );
      default = null;
    };

    # Last-seen version (auto-managed by pi itself)
    lastChangelogVersion = setting (types.nullOr types.str) null;

    # pi-subagents has no settings file of its own; its keys live here.
    subagents = setting (types.nullOr subagentsSubmodule) null;
  };

  settingsSubmodule = types.submodule {
    freeformType = types.attrsOf jsonValue;
    options = settingsOptions;
  };

  # ── models.json options ──────────────────────────────────────────

  costNumber = types.oneOf [
    types.int
    types.float
  ];

  costOptions = {
    input = setting costNumber 0;
    output = setting costNumber 0;
    cacheRead = setting costNumber 0;
    cacheWrite = setting costNumber 0;
    tiers = mkOption {
      description = "Pricing tiers for large context requests.";
      type = types.nullOr (
        types.listOf (
          types.submodule {
            options = {
              inputTokensAbove = setting types.ints.unsigned 0;
              input = setting costNumber 0;
              output = setting costNumber 0;
              cacheRead = setting costNumber 0;
              cacheWrite = setting costNumber 0;
            };
          }
        )
      );
      default = null;
    };
  };

  compatOptions = {
    supportsStore = setting (types.nullOr types.bool) null;
    supportsDeveloperRole = setting (types.nullOr types.bool) null;
    supportsReasoningEffort = setting (types.nullOr types.bool) null;
    supportsUsageInStreaming = setting (types.nullOr types.bool) null;
    supportsEagerToolInputStreaming = setting (types.nullOr types.bool) null;
    supportsLongCacheRetention = setting (types.nullOr types.bool) null;
    supportsCacheControlOnTools = setting (types.nullOr types.bool) null;
    supportsStrictTools = setting (types.nullOr types.bool) null;
    supportsStrictMode = setting (types.nullOr types.bool) null;
    supportsOpenAIGrammarTools = setting (types.nullOr types.bool) null;
    forceAdaptiveThinking = setting (types.nullOr types.bool) null;
    allowEmptySignature = setting (types.nullOr types.bool) null;
    sendSessionAffinityHeaders = setting (types.nullOr types.bool) null;
    sessionAffinityFormat = setting (types.nullOr types.str) null;
    maxTokensField = setting (types.nullOr (
      types.enum [
        "max_tokens"
        "max_completion_tokens"
      ]
    )) null;
    requiresToolResultName = setting (types.nullOr types.bool) null;
    requiresAssistantAfterToolResult = setting (types.nullOr types.bool) null;
    requiresThinkingAsText = setting (types.nullOr types.bool) null;
    requiresReasoningContentOnAssistantMessages = setting (types.nullOr types.bool) null;
    thinkingFormat = setting (types.nullOr (
      types.enum [
        "reasoning_effort"
        "openrouter"
        "deepseek"
        "together"
        "zai"
        "qwen"
        "chat-template"
        "qwen-chat-template"
      ]
    )) null;
    chatTemplateKwargs = setting (types.nullOr types.attrs) null;
    cacheControlFormat = setting (types.nullOr types.str) null;
    deferredToolsMode = setting (types.nullOr types.str) null;
    openRouterRouting = setting (types.nullOr types.attrs) null;
    vercelGatewayRouting = setting (types.nullOr types.attrs) null;
  };

  modelEntry = types.submodule {
    options = {
      id = mkOption {
        type = types.str;
        description = "Model identifier passed to the API.";
      };
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Human-readable label (falls back to id).";
      };
      api = mkOption {
        type = types.nullOr (
          types.enum [
            "openai-completions"
            "openai-responses"
            "anthropic-messages"
            "google-generative-ai"
          ]
        );
        default = null;
        description = "API type override (defaults to provider-level api).";
      };
      reasoning = mkOption {
        type = types.bool;
        default = false;
        description = "Whether this model supports extended thinking.";
      };
      thinkingLevelMap = mkOption {
        type = types.nullOr types.attrs;
        default = null;
        description = "Maps pi thinking levels to provider-specific values.";
      };
      input = mkOption {
        type = types.listOf (
          types.enum [
            "text"
            "image"
          ]
        );
        default = [ "text" ];
        description = "Input modalities this model accepts.";
      };
      contextWindow = mkOption {
        type = types.ints.unsigned;
        default = 128000;
        description = "Context window size in tokens.";
      };
      maxTokens = mkOption {
        type = types.ints.unsigned;
        default = 16384;
        description = "Maximum output tokens.";
      };
      cost = mkOption {
        type = types.nullOr (
          types.submodule {
            options = costOptions;
            freeformType = types.attrsOf costNumber;
          }
        );
        default = null;
        description = "Per-million-token pricing.";
      };
      compat = mkOption {
        type = types.nullOr (
          types.submodule {
            options = compatOptions;
            freeformType = types.attrsOf types.anything;
          }
        );
        default = null;
        description = "Provider compatibility overrides for this model.";
      };
    };
  };

  providerEntry = types.submodule {
    freeformType = types.attrsOf jsonValue;
    options = {
      baseUrl = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "API endpoint URL.";
      };
      api = mkOption {
        type = types.nullOr (
          types.enum [
            "openai-completions"
            "openai-responses"
            "anthropic-messages"
            "google-generative-ai"
          ]
        );
        default = null;
        description = "API type.";
      };
      apiKey = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "API key value, $ENV_VAR, or !command.";
      };
      authHeader = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = "Set true to send Authorization: Bearer header automatically.";
      };
      headers = mkOption {
        type = types.nullOr (types.attrsOf types.str);
        default = null;
        description = "Custom HTTP headers for this provider.";
      };
      models = mkOption {
        type = types.nullOr (types.listOf modelEntry);
        default = null;
        description = "Model configurations for this provider.";
      };
      modelOverrides = mkOption {
        type = types.nullOr (
          types.attrsOf (
            types.submodule {
              freeformType = types.attrsOf jsonValue;
              options = {
                name = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "Override model display name.";
                };
                reasoning = mkOption {
                  type = types.nullOr types.bool;
                  default = null;
                };
                thinkingLevelMap = mkOption {
                  type = types.nullOr types.attrs;
                  default = null;
                };
                input = mkOption {
                  type = types.nullOr (
                    types.listOf (
                      types.enum [
                        "text"
                        "image"
                      ]
                    )
                  );
                  default = null;
                };
                contextWindow = mkOption {
                  type = types.nullOr types.ints.unsigned;
                  default = null;
                };
                maxTokens = mkOption {
                  type = types.nullOr types.ints.unsigned;
                  default = null;
                };
                cost = mkOption {
                  type = types.nullOr (
                    types.submodule {
                      options = costOptions;
                      freeformType = types.attrsOf costNumber;
                    }
                  );
                  default = null;
                };
                compat = mkOption {
                  type = types.nullOr (
                    types.submodule {
                      options = compatOptions;
                      freeformType = types.attrsOf types.anything;
                    }
                  );
                  default = null;
                };
              };
            }
          )
        );
        default = null;
        description = "Per-model overrides for built-in or extension-registered models.";
      };
      compat = mkOption {
        type = types.nullOr (
          types.submodule {
            options = compatOptions;
            freeformType = types.attrsOf types.anything;
          }
        );
        default = null;
        description = "Provider-level compatibility defaults applied to all models.";
      };
    };
  };

  modelsSubmodule = types.submodule {
    freeformType = types.attrsOf jsonValue;
    options = {
      providers = mkOption {
        type = types.nullOr (types.attrsOf providerEntry);
        default = null;
        description = "Custom provider configurations keyed by provider name.";
      };
    };
  };

  # ── pi-plan-mode.json options ────────────────────────────────────

  # thinkingLevel accepts the standard pi levels plus "inherit" (the
  # plan-mode default), which keeps the parent session's thinking level.
  planThinkingLevel = types.enum [
    "inherit"
    "off"
    "minimal"
    "low"
    "medium"
    "high"
    "xhigh"
    "max"
  ];

  # pi-plan-mode validates every key in src/settings.ts
  # (normalizePlanModeSettings). A known key with an out-of-shape value does not
  # get ignored — it invalidates the whole file — so the types below mirror the
  # validators and catch bad values at build time. Unlike thinkingLevel, the
  # implementation level has no "inherit": omit the key for "same as plan".
  fixedThinkingLevel = types.enum [
    "off"
    "minimal"
    "low"
    "medium"
    "high"
    "xhigh"
    "max"
  ];

  planModeSubmodule = types.submodule {
    options = {
      thinkingLevel = setting (types.nullOr planThinkingLevel) null;
      defaultPlanTools = setting (types.nullOr (types.listOf types.str)) null;
      safeSubcommands = setting (types.nullOr (types.attrsOf (types.listOf types.str))) null;
      implementationPlanRetention = setting (types.nullOr (
        types.enum [
          "clear-on-start"
          "clear-after-first-run"
          "keep"
        ]
      )) null;
      defaultImplementationModel = setting (types.nullOr (
        types.submodule {
          options = {
            provider = mkOption {
              type = types.str;
              description = "Provider id of the fresh-implementation model.";
            };
            modelId = mkOption {
              type = types.str;
              description = "Model id of the fresh-implementation model.";
            };
          };
        }
      )) null;
      defaultImplementationThinkingLevel = setting (types.nullOr fixedThinkingLevel) null;
      defaultPlanExportPath = setting (types.nullOr types.str) null;
      toggleShortcut = setting (types.nullOr types.str) null;
    };
  };

  # ── settings.subagents options (pi-subagents) ──────────────────

  # pi-subagents ignores unknown keys directly under `subagents`, but validates
  # every `agentOverrides.<name>` field strictly: an unknown field there throws
  # while settings load (src/agents/agents.js). The types below mirror that
  # parser, so a placeholder key or a typo fails at build time instead of at
  # runtime. Complex nested shapes (modelScope, machines, watchdog) stay
  # untyped.
  stringOrFalse = types.either types.str (types.enum [ false ]);
  stringListOrFalse = types.either (types.listOf types.str) (types.enum [ false ]);

  subagentOverrideSubmodule = types.submodule {
    options = {
      description = setting (types.nullOr types.str) null;
      advertise = setting (types.nullOr types.bool) null;
      output = setting (types.nullOr stringOrFalse) null;
      outputMode = setting (types.nullOr (
        types.enum [
          "inline"
          "file-only"
        ]
      )) null;
      model = setting (types.nullOr stringOrFalse) null;
      defaultProvider = setting (types.nullOr stringOrFalse) null;
      fast = setting (types.nullOr types.bool) null;
      thinking = setting (types.nullOr (types.either fixedThinkingLevel (types.enum [ false ]))) null;
      systemPromptMode = setting (types.nullOr (
        types.enum [
          "append"
          "replace"
        ]
      )) null;
      inheritProjectContext = setting (types.nullOr types.bool) null;
      inheritGlobalContext = setting (types.nullOr types.bool) null;
      inheritSkills = setting (types.nullOr types.bool) null;
      defaultContext = setting (types.nullOr (
        types.either (types.enum [
          "fresh"
          "fork"
        ]) (types.enum [ false ])
      )) null;
      acceptanceRole = setting (types.nullOr (
        types.either (types.enum [
          "read-only"
          "writer"
        ]) (types.enum [ false ])
      )) null;
      disabled = setting (types.nullOr types.bool) null;
      systemPrompt = setting (types.nullOr types.str) null;
      machine = setting (types.nullOr stringOrFalse) null;
      defaultReads = setting (types.nullOr stringListOrFalse) null;
      skills = setting (types.nullOr stringListOrFalse) null;
      tools = setting (types.nullOr (
        types.either (types.listOf types.str) (
          types.enum [
            "inherit"
            false
          ]
        )
      )) null;
      excludeTools = setting (types.nullOr stringListOrFalse) null;
      allowedAgents = setting (types.nullOr stringListOrFalse) null;
      allowNestedSubagents = setting (types.nullOr types.bool) null;
      extensions = setting (types.nullOr stringListOrFalse) null;
      subagentOnlyExtensions = setting (types.nullOr stringListOrFalse) null;
      mutationTools = setting (types.nullOr stringListOrFalse) null;
      toolBudget = setting (types.nullOr (
        types.either (types.attrsOf types.anything) (types.enum [ false ])
      )) null;
    };
  };

  subagentsSubmodule = types.submodule {
    options = {
      defaultModel = setting (types.nullOr types.str) null;
      defaultProvider = setting (types.nullOr types.str) null;
      defaultThinking = setting (types.nullOr types.str) null;
      maxThinking = setting (types.nullOr fixedThinkingLevel) null;
      disableThinking = setting (types.nullOr types.bool) null;
      disableBuiltins = setting (types.nullOr types.bool) null;
      defaultExtensions = setting (types.nullOr (types.listOf types.str)) null;
      defaultSubagentOnlyExtensions = setting (types.nullOr (types.listOf types.str)) null;
      agentScanDirs = setting (types.nullOr (types.listOf types.str)) null;
      agentExcludeDirs = setting (types.nullOr (types.listOf types.str)) null;
      projectRootResolution = setting (types.nullOr (
        types.enum [
          "nearest"
          "git-root"
        ]
      )) null;
      agentOverrides = setting (types.nullOr (types.attrsOf subagentOverrideSubmodule)) null;
      agentOverridesByProvider = setting (types.nullOr (types.attrsOf (types.attrsOf subagentOverrideSubmodule))) null;
      modelScope = setting (types.nullOr (types.attrsOf types.anything)) null;
      machines = setting (types.nullOr (types.attrsOf (types.attrsOf types.anything))) null;
      watchdog = setting (types.nullOr (types.attrsOf types.anything)) null;
    };
  };

  # ── sandbox.json options ─────────────────────────────────────────

  sandboxSubmodule = types.submodule {
    freeformType = types.attrsOf jsonValue;
    options = {
      filesystem = mkOption {
        description = "Filesystem read/write restrictions for sandboxed tool execution.";
        type = types.nullOr (
          types.submodule {
            options = {
              disabled = mkOption {
                type = types.bool;
                default = false;
                description = "Set true to disable filesystem sandboxing entirely.";
              };
              allowRead = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Paths allowed for read access.";
              };
              denyRead = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Paths denied for read access.";
              };
              allowWrite = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Paths allowed for write access.";
              };
              denyWrite = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Paths denied for write access.";
              };
            };
          }
        );
        default = null;
      };
      network = mkOption {
        description = "Network access restrictions for sandboxed tool execution.";
        type = types.nullOr (
          types.submodule {
            options = {
              disabled = mkOption {
                type = types.bool;
                default = false;
                description = "Set true to disable network sandboxing entirely.";
              };
              allowedDomains = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Domains allowed for network access.";
              };
              deniedDomains = mkOption {
                type = types.nullOr (types.listOf types.str);
                default = null;
                description = "Domains denied for network access.";
              };
              allowAllUnixSockets = mkOption {
                type = types.nullOr types.bool;
                default = null;
              };
              allowLocalBinding = mkOption {
                type = types.nullOr types.bool;
                default = null;
              };
            };
          }
        );
        default = null;
      };
    };
  };

  # ── web-search.json options (pi-web-access) ──────────────────────

  # pi-web-access reads agentDir/web-search.json. Every field is optional,
  # and provider API keys accept a literal, "$ENV_VAR", or "!command".
  # Only the keys we configure or are likely to touch are declared —
  # freeformType carries the rest (other providers, curator, pdf, ...).
  webSearchSubmodule = types.submodule {
    freeformType = types.attrsOf jsonValue;
    options = {
      # One name is strict, "auto"/"all" fan out, and a list (or
      # comma-separated string) runs those providers concurrently.
      provider = setting (types.nullOr (types.either types.str (types.listOf types.str))) null;
      deepseekApiKey = setting (types.nullOr types.str) null;
      geminiApiKey = setting (types.nullOr types.str) null;
      proxy = setting (types.nullOr types.str) null;
      maxInlineContentChars = setting (types.nullOr (types.ints.between 1000 200000)) null;
      workflow = setting (types.nullOr (
        types.enum [
          "none"
          "summary-review"
          "auto-summary"
        ]
      )) null;
      toolActivation = setting (types.nullOr (
        types.enum [
          "auto"
          "dynamic"
          "eager"
          "none"
        ]
      )) null;
      searchRouting = setting (types.nullOr (
        types.submodule {
          freeformType = types.attrsOf jsonValue;
          options = {
            providers = setting (types.nullOr (types.listOf types.str)) null;
            useCurrentModel = setting (types.nullOr types.bool) null;
            fallbackOn = setting (types.nullOr (types.listOf types.str)) null;
            timeoutMs = setting (types.nullOr types.ints.unsigned) null;
            offTopicModel = setting (types.nullOr types.str) null;
          };
        }
      )) null;
      fetchRouting = setting (types.nullOr (
        types.submodule {
          freeformType = types.attrsOf jsonValue;
          options = {
            providers = setting (types.nullOr (types.listOf types.str)) null;
            allowRemoteHostedProviders = setting (types.nullOr types.bool) null;
          };
        }
      )) null;
      tools = setting (types.nullOr (
        types.attrsOf (types.submodule { options.enabled = setting (types.nullOr types.bool) null; })
      )) null;
      webSearch = setting (types.nullOr (
        types.submodule {
          freeformType = types.attrsOf jsonValue;
          options = {
            enabled = setting (types.nullOr types.bool) null;
            allowedProviders = setting (types.nullOr (types.listOf types.str)) null;
          };
        }
      )) null;
      ssrf = setting (types.nullOr (
        types.submodule {
          freeformType = types.attrsOf jsonValue;
          options = {
            allowRanges = setting (types.nullOr (types.listOf types.str)) null;
            trustEnvProxy = setting (types.nullOr types.bool) null;
          };
        }
      )) null;
    };
  };

  # ── container sandbox options ────────────────────────────────────

  mountEntry = types.oneOf [
    types.str
    (types.submodule {
      options = {
        hostPath = mkOption {
          type = types.str;
          description = "Host path to bind into the container (~ is expanded).";
        };
        guestPath = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Path inside the container. Defaults to the expanded host path.";
        };
      };
    })
  ];

  containerSubmodule = types.submodule {
    options = {
      enable = mkEnableOption "podman container sandbox for pi agent panes (workmux)";

      imageName = setting types.str "localhost/workmux-sandbox-pi";
      imageTag = setting types.str "latest";

      userName = mkOption {
        type = types.str;
        default = "pi";
        description = "Unprivileged user name inside the container image.";
      };

      homeDirectory = mkOption {
        type = types.str;
        default = "/home/pi";
        description = ''
          Home directory inside the container image. workmux runs agent panes
          with HOME=/tmp regardless; this is the passwd home and the image's
          default HOME.
        '';
      };

      uid = mkOption {
        type = types.ints.positive;
        default = if config.home.uid != null then config.home.uid else 1000;
        description = "Numeric uid for the container user (match the host uid that runs the container).";
      };

      gid = mkOption {
        type = types.ints.positive;
        default = 100;
        description = "Numeric gid for the container user's primary group.";
      };

      guestAgentDir = mkOption {
        type = types.str;
        default = "/tmp/.pi/agent";
        description = "Where workmux mounts agentConfigDir inside the container.";
      };

      agentConfigDir = mkOption {
        type = types.str;
        default = "${config.xdg.configHome}/pi/agent-sandbox";
        description = ''
          Host directory for the container sandbox's pi agent config. Its files
          are symlinks to the store paths the image also carries, so they
          resolve inside the container.
        '';
      };

      tools = mkOption {
        type = types.listOf types.package;
        default = with pkgs; [
          bashInteractive
          coreutils
          findutils
          gnugrep
          gnused
          gawk
          git
          curl
          jq
          ripgrep
          fd
          less
          tree
          gnutar
          gzip
          xz
          bzip2
          unzip
          diffutils
          patch
          procps
          util-linux
          which
          python3
          nodejs_24
          nixfmt
          poppler-utils
          cacert
          workmux
        ];
        description = "Tools installed in the container image.";
      };

      extraPackages = mkOption {
        type = types.listOf types.package;
        default = [ ];
        description = "Extra packages linked into the image's /bin.";
      };

      extraStorePaths = mkOption {
        type = types.listOf types.package;
        default = [ ];
        description = "Extra store paths pulled into the image closure.";
      };

      extraMounts = mkOption {
        type = types.listOf mountEntry;
        default = [ ];
        description = ''
          Host paths bind-mounted into the container. A string is mounted at
          the same path inside the container (workmux's shorthand); an attrset
          can name a different guestPath. The image creates parent directories
          for every guest path. When programs.pi.auth is set, auth.json is
          mounted read-only at /tmp/pi-auth/auth.json automatically.
        '';
      };

      workmux = mkOption {
        type = types.submodule {
          options = {
            enable = mkEnableOption "write ~/.config/workmux/config.yaml with the sandbox block";
            extraConfig = setting types.str "";
          };
        };
        default = { };
        description = "Generate workmux's config.yaml with the podman sandbox enabled.";
      };
    };
  };

in
{
  options.programs.pi = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable pi coding agent integration.";
    };

    agentDir = mkOption {
      type = types.path;
      default = "${config.home.homeDirectory}/.config/pi/agent";
    };

    auth = mkOption {
      type = types.nullOr (
        types.attrsOf (
          types.submodule {
            options = {
              type = mkOption {
                type = types.nullOr (types.enum [ "api_key" ]);
              };
              key = mkOption {
                type = types.nullOr types.str;
                default = null;
              };
            };
          }
        )
      );
      default = null;
      description = ''
        Pi auth settings
        https://pi.dev/docs/latest/providers#auth-file
      '';
    };

    settings = mkOption {
      type = types.nullOr settingsSubmodule;
      default = null;
      description = ''
        Pi general settings, written to ~/.config/pi/settings.json.
        See https://pi-docs.dev/settings for the full reference.
      '';
    };

    models = mkOption {
      type = types.nullOr modelsSubmodule;
      default = null;
      description = ''
        Custom provider and model definitions, written to ~/.config/pi/models.json.
        See https://pi-docs.dev/models for the full reference.
      '';
    };

    sandbox = mkOption {
      type = types.nullOr sandboxSubmodule;
      default = null;
      description = ''
        Sandbox restrictions for tool execution, written to ~/.config/pi/sandbox.json.
        Controls filesystem and network access for sandboxed ! commands.
      '';
    };

    planMode = mkOption {
      type = types.nullOr planModeSubmodule;
      default = null;
      description = ''
        pi-plan-mode settings, written to ${config.programs.pi.agentDir}/pi-plan-mode.json.
        See https://github.com/narumitw/pi-plan-mode for the full reference.
      '';
    };

    webSearch = mkOption {
      type = types.nullOr webSearchSubmodule;
      default = null;
      description = ''
        pi-web-access settings, written to ${config.programs.pi.agentDir}/web-search.json.
        See https://github.com/nicobailon/pi-web-access for the full reference.
      '';
    };

    # ── declarative build / deployment ────────────────────────────────

    package = mkOption {
      type = types.package;
      default =
        pkgs.pi
          or (throw "pisecplus: apply pisecplus.overlays.default to nixpkgs, or set programs.pi.package");
      description = "The pi coding agent package to install.";
    };

    extraRuntimeInputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Extra packages placed on PATH by the pi wrapper.";
    };

    wrapperEnv = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = "Environment variables exported by the pi wrapper.";
    };

    agentsMd = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "AGENTS.md source installed into agentDir and the container image.";
    };

    glossary = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "glossary.json source installed into agentDir and the container image.";
    };

    extraSkillDirs = mkOption {
      type = types.listOf types.path;
      default = [ ];
      description = ''
        Extra directories whose children are skill directories (each holding a
        SKILL.md). Merged at build time with pisecplus's bundled skills; a
        duplicate skill name fails the build.
      '';
    };

    extensionsSource = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        Extra directory of local pi extensions, copied into agentDir/extensions
        at build time. pisecplus's bundled extensions (inject-context.ts) are
        always included; this option adds more.
      '';
    };

    includeWorkmuxStatus = mkOption {
      type = types.bool;
      default = true;
      description = "Copy workmux-status.ts from the nix-pinned workmux source into the extension tree.";
    };

    npm = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            npmRoot = mkOption {
              type = types.path;
              default = ../share/pi-npm;
              description = ''
                Directory holding the pinned extension catalog
                (package.json + package-lock.json). Direct dependencies are
                derived from programs.pi.settings.packages npm: specs, or from
                this directory's package.json when settings.packages is unset;
                the lockfile is pruned to their transitive closure. Read at
                build time, so under pure flake eval it resolves to a read-only
                store path; set pins.manifestRoot to the writable checkout if
                `pi-pins bump` should edit it in place.
              '';
            };
            nodejs = mkOption {
              type = types.package;
              default = pkgs.nodejs_24;
            };
            npmFlags = mkOption {
              type = types.str;
              default = "--legacy-peer-deps";
            };
          };
        }
      );
      default = { };
      description = ''
        Declarative pi extension tree: direct npm dependencies are derived from
        programs.pi.settings.packages (npm: specs), matched against the pinned
        lockfile in npmRoot, and node_modules is built by importNpmLock and
        installed into agentDir/npm. pi never installs or updates packages
        itself. Set null to leave npm to pi at runtime.
      '';
    };

    pins = mkOption {
      type = types.submodule {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Install the pi-pins audit/bump wrapper. Requires programs.pi.npm.";
          };
          repo = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = ''
              Path to the flake repo pi-pins runs `nix build path:<repo>#<attr>`
              against after a bump. Null skips build verification. Set this as
              a plain string (e.g. `"${config.home.homeDirectory}/..."`) so it
              names the writable checkout rather than a store copy.
            '';
          };
          attr = mkOption {
            type = types.str;
            default = "legacyPackages.${pkgs.stdenv.hostPlatform.system}.homeConfigurations.${config.home.username}.activationPackage";
            description = "Flake attribute (relative to repo) verified after a bump.";
          };
          audit = mkOption {
            type = types.bool;
            default = true;
            description = "Run `pi-pins audit --notify` daily via a systemd user timer.";
          };
          manifestRoot = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = ''
              Directory holding the writable package.json + package-lock.json
              that `pi-pins bump` edits, as a plain string path (e.g.
              `"${config.home.homeDirectory}/..."`). Defaults to
              programs.pi.npm.npmRoot, which under pure flake eval is a
              read-only store path; set this to the checkout to let `bump`
              edit it in place.
            '';
          };
        };
      };
      default = { };
      description = ''
        Audit the pinned npm extension tree against OSV and bump fixable pins.
        The writable manifest is programs.pi.pins.manifestRoot, defaulting to
        programs.pi.npm.npmRoot.
      '';
    };

    container = mkOption {
      type = containerSubmodule;
      default = { };
      description = ''
        Podman container sandbox for workmux agent panes: a nix-built
        streamLayeredImage, a separate agent dir whose store symlinks resolve
        inside the image, and a systemd user oneshot that stream-loads it.
      '';
    };
  };
}
