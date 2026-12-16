{
  config,
  lib,
  pkgs,
  specialArgs,
  ...
}: let
  # Wrapper that injects the sops-decrypted Komodo MCP credentials from
  # ~/.config/komodo/mcp.env into the process environment before launching
  # the Komodo MCP server. On hosts without the secret the server still
  # starts (credentials simply stay unset).
  komodoMcpWrapper = pkgs.writeShellScriptBin "komodo-mcp-server" ''
    if [ -f "$HOME/.config/komodo/mcp.env" ]; then
      set -a
      . "$HOME/.config/komodo/mcp.env"
      set +a
    fi
    exec ${pkgs.komodo-mcp-server}/bin/komodo-mcp-server "$@"
  '';

  # Wrapper that injects the sops-decrypted Plane MCP credentials from
  # ~/.config/plane/mcp.env (PLANE_API_KEY / PLANE_WORKSPACE_SLUG /
  # PLANE_BASE_URL) into the process env, then launches the official
  # plane-mcp-server in stdio mode via uvx. uvx is invoked by absolute store
  # path (Hermes filters the MCP subprocess env to a safe baseline, so relying
  # on PATH would break). On hosts without the secret the server still starts
  # (creds simply stay unset).
  planeMcpWrapper = pkgs.writeShellScriptBin "plane-mcp" ''
    if [ -f "$HOME/.config/plane/mcp.env" ]; then
      set -a
      . "$HOME/.config/plane/mcp.env"
      set +a
    fi
    exec ${pkgs.uv}/bin/uvx plane-mcp-server stdio
  '';

  # Super Productivity MCP (npm-installed at ~/.npm-global, same as playwright).
  # SP 19.x's local REST API requires a Bearer token; SP writes it to a 0600 file
  # under userData when the API is enabled (Settings -> Misc -> Enable local REST
  # API). This wrapper reads that token at runtime and passes it as SP_API_TOKEN,
  # so the credential never appears in config. If the API is off (no token file)
  # the server still starts; check_connection reports the missing credential.
  spMcpWrapper = pkgs.writeShellScriptBin "sp-mcp" ''
    SP_TOKEN_FILE="$HOME/.config/superProductivity/local-rest-api-token"
    if [ -f "$SP_TOKEN_FILE" ]; then
      export SP_API_TOKEN="$(cat "$SP_TOKEN_FILE")"
    fi
    exec ${pkgs.nodejs_22}/bin/node \
      /home/sam/.npm-global/lib/node_modules/super-productivity-mcp-server/dist/index.js "$@"
  '';

  # LiteLLM Admin MCP (official BerriAI connector). The personal proxy_admin
  # key comes from the sops-decrypted ~/.config/litellm/mcp.env at runtime,
  # so it never appears in the store or git. READ-ONLY MODE IS FORCED here
  # (LITELLM_ADMIN_READ_ONLY=true) until we grow a skill for operating its
  # write tools; to lift it, drop the export below and rebuild.
  litellmAdminMcpWrapper = pkgs.writeShellScriptBin "litellm-admin-mcp" ''
    if [ -f "$HOME/.config/litellm/mcp.env" ]; then
      set -a
      . "$HOME/.config/litellm/mcp.env"
      set +a
    fi
    export LITELLM_BASE_URL="''${LITELLM_BASE_URL:-https://litellm.lauzon.xyz}"
    export LITELLM_ADMIN_READ_ONLY=true
    exec ${pkgs.litellm-admin-mcp}/bin/litellm-admin-mcp "$@"
  '';

  # Forgejo MCP (goern/agentic-forges forgejo-mcp, in nixpkgs; 3.4.0 on the
  # unstable channel the workstations run) pointed at git.lauzon.xyz. The PAT
  # is read at runtime from the sops-decrypted ~/.config/git/lauzon.env
  # (GIT_LAUZON_TOKEN — the same secret tea and the git credential helper use)
  # and exported as FORGEJO_ACCESS_TOKEN, so the token never appears in the
  # store, git, or the process arguments. stdio transport only.
  forgejoMcpWrapper = pkgs.writeShellScriptBin "forgejo-mcp" ''
    if [ -f "$HOME/.config/git/lauzon.env" ]; then
      export FORGEJO_ACCESS_TOKEN="$(sed -n 's/^GIT_LAUZON_TOKEN=//p' "$HOME/.config/git/lauzon.env")"
    fi
    exec ${pkgs.forgejo-mcp}/bin/forgejo-mcp -transport stdio -url https://git.lauzon.xyz "$@"
  '';

  # magnet-dl — turn a btih info-hash (40-char hex or 32-char base32) into a
  # magnet link and download it with aria2c; full magnet: URIs pass through.
  # The body lives in ./magnet-dl.sh so the bash ${...} expansions don't fight
  # nix's indented-string interpolation.
  magnetDl = pkgs.writeShellScriptBin "magnet-dl" (builtins.readFile ./magnet-dl.sh);

  # Steam launcher that hides the host's virtual network interfaces (Docker
  # bridges, ZeroTier links) from the game. Ghost Recon Breakpoint's protection
  # crashes seconds after launch when it sees them (recurring ProtonDB report,
  # 2026-11); pasta spawns Steam in a network namespace that carries only the
  # interface with the default route. Steam must be fully closed before this is
  # used — it is a dedicated launcher, not the normal way to start Steam.
  #   steam-ns            regular client
  #   steam-ns -silent    tray-only start (matches the autostart service)
  steamNsWrapper = pkgs.writeShellScriptBin "steam-ns" ''
    exec ${pkgs.passt}/bin/pasta --config-net unshare --user --map-user="$(id -u)" --map-group="$(id -g)" -- steam "$@"
  '';
in
  with lib; {
    host = {
      home = {
        applications = {
          # Personal theme control panel (lives in ~/src/desktop-theme-panel).
          # Enabled on sam's workstation hosts (blackhawk, lightning).
          theme-panel.enable = true;
          # Nous Research Hermes Agent. Auth/config is done at runtime with
          # `hermes setup` (writes ~/.hermes); the package comes from the
          # numtide llm-agents flake input.
          hermes-agent.enable = true;
        };
        user = {
          sam = {
            secrets = {
              hermes = {
                env.enable = true;
              };
              komodo = {
                mcpEnv.enable = true;
              };
              plane = {
                mcpEnv.enable = true;
              };
              litellm = {
                mcpEnv.enable = true;
              };
              proton = {
                enable = true;
              };
              git = {
                token.enable = true;
              };
              github = {
                token.enable = true;
              };
              superproductivity = {
                captureToken.enable = true;
              };
              ssh = {
                xl.enable = true;
                sampc.enable = true;
                lumae.enable = true;
              };
            };
          };
        };
        service = {
          # Proton Mail Bridge: headless IMAP/SMTP sidecar so Hermes can reach
          # the Proton mailbox (Proton has no third-party API; Bridge decrypts
          # locally). The MCP server below talks IMAP/SMTP to it.
          protonmail-bridge.enable = true;
        };
      };
    };

    # Hermes Agent points at the LiteLLM gateway (https://litellm.lauzon.xyz/v1
    # — Phase 5b cutover 2026-11-18; previously Open WebUI at ai.lauzon.xyz).
    # The per-user virtual key lives in the sops-encrypted ~/.hermes/.env
    # (AI_LAUZON_API_KEY = sk-... from litellm /key/generate, alias
    # sam-hermes-hosts); config.yaml only names the env var. litellm routes
    # deepseek-v4-flash -> spark vLLM and qwen3.8-flash-next -> radiance.
    # Context length is pinned because our model aliases aren't in models.dev.
    home.file.".hermes/config.yaml" = {
      text = ''
        providers:
          lauzon:
            api: https://litellm.lauzon.xyz/v1
            key_env: AI_LAUZON_API_KEY
            transport: chat_completions
            default_model: deepseek-v4-flash
            models:
              # deepseek-v4-flash on this gateway accepts image_url parts
              # (verified against /v1/chat/completions). Declaring supports_vision
              # makes Hermes attach user images natively AND lets the auxiliary
              # vision task (vision_analyze) use the main provider. Without it the
              # vision auto-chain has no backend and image recognition silently fails.
              deepseek-v4-flash:
                context_length: 1000000
                supports_vision: true
              # qwen3.8-flash-next is NOT vision-capable here: it rejects image
              # parts with HTTP 400 "decoding failed". Leave supports_vision unset.
              # Its real window is 512K (gateway-probed max_model_len 524288,
              # confirmed by sam 2026-11-18), NOT 1M like deepseek.
              qwen3.8-flash-next:
                context_length: 524288
        model:
          provider: custom:lauzon
          default: deepseek-v4-flash
        agent:
          # DeepSeek V4.1's vLLM chat template only accepts reasoning_effort of
          # low/high/xhigh/max (or an integer 1-100) in chat_template_kwargs;
          # Hermes' default `medium` 400s the whole request via the LiteLLM
          # gateway. Hermes v0.23 has no config knob to declare a custom
          # provider's supported level set (clamping exists only for built-in
          # model families), so pin a level the template accepts. `low` is the
          # cheapest accepted tier; raise to high/xhigh/max per-session with
          # /reasoning when a task needs deeper thinking.
          reasoning_overrides:
            deepseek-v4-flash: low
        # The Lauzon gateway models are pinned at a 1M context window, so the
        # default 0.50 compaction threshold (compact at 500k) is far too eager.
        # Raise it to 0.90 so we compact at 900k, leaving a safety margin for
        # tokenizer drift between the client and provider.
        compression:
          enabled: true
          threshold: 0.90
          target_ratio: 0.20
          # Per-model compaction trigger override (ratio of the window).
          # qwen3.8-flash-next: 512K window; compact at 0.95 (~498k).
          model_thresholds:
            qwen3.8-flash-next: 0.95
        # Shared cross-host memory: the OpenViking server on falcon
        # (https://openviking.lauzon.xyz), embeddings served by tei.lauzon.xyz.
        # Connection env (OPENVIKING_ENDPOINT/_API_KEY/_ACCOUNT/_USER) lives in
        # the sops-encrypted ~/.hermes/.env. The plugin itself is installed per
        # host into ~/.hermes/plugins/openviking (git: volcengine/OpenViking).
        memory:
          provider: openviking
        mcp_servers:
          # Shared knowledge-graph memory (same JSONL file as OpenCode, git-versioned).
          memory:
            command: "${pkgs.mcp-server-memory}/bin/mcp-server-memory"
            env:
              MEMORY_FILE_PATH: "${config.home.homeDirectory}/src/kb/memory.jsonl"
          # Real NixOS / Home Manager / nix docs lookup.
          nixos:
            command: "${pkgs.mcp-nixos}/bin/mcp-nixos"
          # Proton Mail via Proton Bridge (read/search/send). Credentials come
          # from sops-decrypted files; the Bridge password is NOT the Proton
          # account password. PROTONMAIL_MODE=assisted keeps the send gate on;
          # tighten to "drafts" to make the agent prepare drafts only.
          proton:
            command: "${pkgs.proton-mail-bridge-client}/bin/proton-mail-bridge-mcp"
            env:
              PROTONMAIL_USERNAME_FILE: "${config.home.homeDirectory}/.config/proton/username"
              PROTONMAIL_PASSWORD_FILE: "${config.home.homeDirectory}/.config/proton/password"
              PROTONMAIL_IMAP_HOST: "127.0.0.1"
              PROTONMAIL_IMAP_PORT: "1143"
              PROTONMAIL_IMAP_SECURE: "false"
              PROTONMAIL_SMTP_HOST: "127.0.0.1"
              PROTONMAIL_SMTP_PORT: "1025"
              PROTONMAIL_SMTP_SECURE: "false"
              # Bridge's cert is self-signed by its own CA; skip verification on
              # loopback rather than trust it.
              PROTONMAIL_TLS_INSECURE_HOSTS: "127.0.0.1"
              PROTONMAIL_MODE: "assisted"
              PROTONMAIL_TOOL_TIER: "core"
            timeout: 180
          # Komodo container/deploy MCP (same local server + sops creds as
          # OpenCode). The komodoMcpWrapper injects ~/.config/komodo/mcp.env
          # into the process env before launch (credentials stay unset if the
          # secret isn't present).
          komodo:
            command: "${komodoMcpWrapper}/bin/komodo-mcp-server"
            env:
              MCP_TRANSPORT: "stdio"
              KOMODO_URL: "https://k.lauzon.xyz"
          # Plane project management (self-hosted on the lumae Komodo host).
          # Credentials (PLANE_API_KEY / PLANE_WORKSPACE_SLUG / PLANE_BASE_URL)
          # come from the sops-decrypted ~/.config/plane/mcp.env via the
          # planeMcpWrapper; the server runs in stdio mode through uvx.
          plane:
            command: "${planeMcpWrapper}/bin/plane-mcp"
          # Web scraping/search via the Lauzon Firecrawl gateway.
          firecrawl:
            command: "${pkgs.firecrawl-mcp}/bin/firecrawl-mcp"
            env:
              FIRECRAWL_API_URL: "https://crawl.lauzon.xyz"
              FIRECRAWL_NO_ENDPOINT_FEEDBACK: "1"
              FIRECRAWL_NO_SEARCH_FEEDBACK: "1"
          # Playwright browser automation (headless Chromium, system binary).
          # Browser options live in ~/.config/opencode/playwright-mcp.json.
          playwright:
            command: "${pkgs.nodejs_22}/bin/node"
            args:
              - "/home/sam/.npm-global/lib/node_modules/@playwright/mcp/cli.js"
              - "--config"
              - "/home/sam/.config/opencode/playwright-mcp.json"
          # Super Productivity day-planning (local REST API on 127.0.0.1:3876).
          # spMcpWrapper reads the SP access token from the 0600 token file SP
          # writes when its local REST API is enabled (Settings -> Misc -> Enable
          # local REST API). Until that toggle is on, the server loads but
          # check_connection reports the missing credential.
          super-productivity:
            command: "${spMcpWrapper}/bin/sp-mcp"
            env:
              SP_API_URL: "http://127.0.0.1:3876"
            timeout: 60
          # LemonLDAP::NG Web-SSO admin (llng-mcp by LinaGora). stdio server;
          # instance details (spectre host, docker exec into auth-lauzon-xyz)
          # come from ~/.llng-mcp.json generated below — no secrets in it,
          # auth is sam's passwordless SSH key to spectre.
          llng:
            command: "${pkgs.llng-mcp}/bin/llng-mcp"
            timeout: 60
          # LiteLLM gateway admin (official BerriAI LiteAdmin connector).
          # READ-ONLY until a skill exists for its write tools; the personal
          # proxy_admin key is sourced from the sops-decrypted
          # ~/.config/litellm/mcp.env by litellmAdminMcpWrapper. Needs
          # host.home.user.sam.secrets.litellm.mcpEnv.enable + the .enc file.
          litellm-admin:
            command: "${litellmAdminMcpWrapper}/bin/litellm-admin-mcp"
            timeout: 60
          # SuperSync remote task capture MCP (sp-sync.lauzon.xyz/mcp). Adds
          # tasks to the Inbox via the sync server from any host; it can only
          # create tasks, not read or edit them. The capture token (sp_cap_...)
          # is kept in ~/.hermes/.env as MCP_SUPERPRODUCTIVITY_SYNC_API_KEY and
          # referenced via env interpolation so it never appears in the store.
          super-productivity-sync:
            url: "https://sp-sync.lauzon.xyz/mcp"
            headers:
              Authorization: "Bearer ''${MCP_SUPERPRODUCTIVITY_SYNC_API_KEY}"
          # Forgejo (git.lauzon.xyz): repos, issues, PRs, files, Actions.
          # The PAT is injected at runtime by forgejoMcpWrapper from the
          # sops-decrypted ~/.config/git/lauzon.env — no secret in the store.
          forgejo:
            command: "${forgejoMcpWrapper}/bin/forgejo-mcp"
            timeout: 60
          # Mantine UI docs (official @mantine/mcp-server). stdio; fetches the
          # docs index from https://mantine.dev/mcp at runtime — no secret.
          mantine:
            command: "${pkgs.mantine-mcp}/bin/mcp-server"
            timeout: 60
      '';
    };

    # llng-mcp instance registry (LemonLDAP::NG admin MCP). The LLNG web-SSO
    # runs as the auth-lauzon-xyz container on spectre; the server drives the
    # LLNG CLIs via `ssh sam@spectre docker exec auth-lauzon-xyz <cli>`.
    # No secrets here (SSH key auth); it's a read-only store symlink, so
    # llng-mcp's 0600-perms warning fires at startup and is harmless.
    home.file.".llng-mcp.json" = {
      text = builtins.toJSON {
        instances.prod = {
          mode = "ssh";
          ssh = {
            host = "spectre.lauzon.xyz";
            user = "sam";
            # LLNG ships its CLIs under this prefix inside the container.
            remoteCommand = "docker exec auth-lauzon-xyz";
          };
        };
        default = "prod";
      };
    };

    # Ollama for llng-mcp's llng_doc_search tool: the tool embeds the query
    # with nomic-embed-text (must match the bundled index's embedding model,
    # 768-dim) and hits OLLAMA_URL ?? http://localhost:11434. CPU-only is
    # plenty for a 275MB embedding model. Models live under ~/.cache so a
    # `nix-collect-garbage` never eats them.
    #
    # SECURITY: Ollama has NO authentication at all — anyone who can reach the
    # port can pull/run models and use the CPU. Defenses here:
    #   - OLLAMA_HOST is the loopback address (127.0.0.1, NOT 0.0.0.0) — never
    #     widen this; nothing on the network needs to reach it.
    #   - OLLAMA_ORIGINS= (empty) rejects browser cross-origin requests, so a
    #     random webpage in your session cannot POST /api/generate. Non-browser
    #     clients (llng-mcp) send no Origin header and are unaffected.
    #   - OLLAMA_NO_CLOUD=1 keeps it off ollama.com's cloud/sign-in surface.
    #   - systemd sandbox: read-only / and home except the two dirs ollama
    #     writes (models + its ed25519 key), plus the common Restrict* set.
    #   - No MemoryDenyWriteExecute: llama.cpp JITs/mmaps executable pages and
    #     the server dies with it (verified upstream reports) — accepted risk
    #     given loopback-only + no privilege (user unit).
    systemd.user.services.ollama = {
      Unit.Description = "Ollama local model server (llng-mcp doc search, loopback-only)";
      Service.ExecStart = "${pkgs.ollama}/bin/ollama serve";
      Service.Restart = "on-failure";
      Service.RestartSec = 5;
      Service.Environment = [
        "OLLAMA_HOST=127.0.0.1:11434"
        "OLLAMA_MODELS=%h/.cache/ollama/models"
        "OLLAMA_NO_CLOUD=1"
        "OLLAMA_ORIGINS="
      ];
      Service.NoNewPrivileges = true;
      Service.ProtectSystem = "strict";
      Service.ProtectHome = "read-only";
      Service.ProtectKernelTunables = true;
      Service.ProtectKernelModules = true;
      Service.ProtectControlGroups = true;
      Service.RestrictNamespaces = true;
      Service.RestrictSUIDSGID = true;
      Service.LockPersonality = true;
      # Loopback AF_INET + AF_UNIX only; no outbound AF_INET6 surprises.
      Service.RestrictAddressFamilies = "AF_INET AF_UNIX";
      Service.ReadWritePaths = [
        "%h/.cache/ollama"
        "%h/.ollama"
      ];
      Service.PrivateTmp = true;
      Install.WantedBy = ["default.target"];
    };

    # Pull nomic-embed-text once; idempotent and near-instant when cached.
    systemd.user.services.ollama-pull-llng-docs = {
      Unit = {
        Description = "Pull nomic-embed-text for llng-mcp doc search";
        After = ["ollama.service"];
        Requires = ["ollama.service"];
      };
      Service.Type = "oneshot";
      Service.ExecStart = "${pkgs.ollama}/bin/ollama pull nomic-embed-text";
      Service.Environment = ["OLLAMA_HOST=127.0.0.1:11434"];
      Install.WantedBy = ["default.target"];
    };

    # Proton/gaming support for Steam games (Breakpoint et al.):
    #   protontricks — per-game prefix fixes (installs Ubisoft Connect into a
    #     game's prefix when Steam's auto-install fails).
    #   passt (+ the steam-ns wrapper above) — namespace launch that hides
    #     Docker bridges / ZeroTier links from Denuvo-adjacent protections.
    #   gamescope — nested compositor; fixes games that mispick resolution or
    #     misbehave in fullscreen with multiple monitors.
    #   gamemode — on-demand perf mode. Works as a plain package; CPU-governor
    #     control additionally needs the NixOS-side programs.gamemode.enable
    #     (system config lives outside this repo).
    #   umu-launcher — run Windows exes under Proton outside Steam (BSG/EFT
    #     launcher + the SPT game client; PROTONPATH points at GE-Proton).
    #   dotnet-aspnetcore_10 — native runtime for SPT 4.1's Linux server and
    #     launcher (Single Player Tarkov; install lives in ~/Games/spt).
    home.packages =
      [
        pkgs.protontricks
        pkgs.passt
        pkgs.gamescope
        pkgs.gamemode
        pkgs.umu-launcher
        pkgs.dotnet-aspnetcore_10
        steamNsWrapper
        # Torrenting: hash -> magnet downloader + its aria2c backend
        # (sam prefers torrent transfer; see ./magnet-dl.sh for usage).
        pkgs.aria2
        magnetDl
      ]
      # Sam's opinionated OpenCode MCP servers. These are scoped to sam's
      # workstation hosts: komodo is built from a local source path that only
      # exists on this machine, and playwright lives under sam's home. They only
      # apply when OpenCode is enabled (the universal module owns the portable MCP
      # servers).
      ++ optionals config.host.home.applications.opencode.enable [
        komodoMcpWrapper
      ];

    programs.mcp = mkIf config.host.home.applications.opencode.enable {
      servers = {
        komodo = {
          command = "${komodoMcpWrapper}/bin/komodo-mcp-server";
          env = {
            MCP_TRANSPORT = "stdio";
            KOMODO_URL = "https://k.lauzon.xyz";
          };
        };
        # Playwright browser automation (headless Chromium, system binary).
        # Browser options live in ~/.config/opencode/playwright-mcp.json.
        playwright = {
          command = "${pkgs.nodejs_22}/bin/node";
          args = [
            "/home/sam/.npm-global/lib/node_modules/@playwright/mcp/cli.js"
            "--config"
            "/home/sam/.config/opencode/playwright-mcp.json"
          ];
        };
        # Super Productivity day-planning (local REST API). spMcpWrapper reads
        # the SP access token from the 0600 token file at runtime.
        super-productivity = {
          command = "${spMcpWrapper}/bin/sp-mcp";
          env = {
            SP_API_URL = "http://127.0.0.1:3876";
          };
        };
        # LemonLDAP::NG Web-SSO admin; instance config in ~/.llng-mcp.json.
        llng = {
          command = "${pkgs.llng-mcp}/bin/llng-mcp";
        };
        # LiteLLM gateway admin, read-only (wrapper forces
        # LITELLM_ADMIN_READ_ONLY). Key via ~/.config/litellm/mcp.env (sops).
        litellm-admin = {
          command = "${litellmAdminMcpWrapper}/bin/litellm-admin-mcp";
        };
        # Forgejo (git.lauzon.xyz); PAT via ~/.config/git/lauzon.env (sops),
        # injected by forgejoMcpWrapper — same entry as the Hermes config.
        forgejo = {
          command = "${forgejoMcpWrapper}/bin/forgejo-mcp";
        };
      };
    };

    # SuperSync remote task capture MCP for OpenCode (declared here rather than
    # in programs.mcp because it needs oauth:false, which the opencode module's
    # transform drops for remote servers). Adds tasks to the Inbox via the sync
    # server from any host; it can only create tasks, not read or edit them.
    # The capture token is read from the sops-decrypted file at runtime via
    # {file:...}, so it never appears in the nix store or git.
    programs.opencode.settings.mcp.super-productivity-sync = {
      type = "remote";
      url = "https://sp-sync.lauzon.xyz/mcp";
      oauth = false;
      headers = {
        Authorization = "Bearer {file:/home/sam/.config/superproductivity/capture-token}";
      };
    };
  }
