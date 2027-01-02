# services.zcash.zecd — zecd, the audited zcashd wallet replacement, as a
# systemd service.
#
# THIS MODULE DOES NOT CREATE A WALLET AND NEVER TOUCHES THE SEED.
#
# zecd derives every address from one BIP-39 seed kept in `keys.toml`, encrypted
# to an age identity. Creating it, writing the mnemonic down, and confirming the
# backup are irreversible, key-bearing operations; a module that ran `zecd init`
# on first boot would produce a wallet nobody backed up and call it convenience.
# Initialise the wallet yourself, with the same network, backend and identity the
# unit will use. A static service user makes that a directory you can own:
#
#   services.zcash.zecd = {
#     enable = true;
#     user = "wallet";
#     node = "zebra-mainnet";
#     rpcPasswordFile = "/run/secrets/zecd-rpc";
#     ageIdentityFile = "/run/secrets/zecd-age";
#     settings = { network = "main"; rpc.user = "zec"; };
#   };
#
# Then, with the node running and a bootstrap config that carries what the
# daemon will read from its own generated config and credentials:
#
#   install -d -o wallet -g wallet -m 0700 /var/lib/zecd
#   age-keygen -o /run/secrets/zecd-age
#   cat > /var/lib/zecd/init.toml <<'EOF'
#   network = "main"
#   datadir = "/var/lib/zecd"
#   [backend]
#   server = "zebra://127.0.0.1:8234"
#   [zebra]
#   rpc_cookie = "/var/lib/zebra-mainnet/.cookie"
#   [keys]
#   age_identity = "/run/secrets/zecd-age"
#   [rpc]
#   port = 8232
#   user = "zec"
#   EOF
#   sudo -u wallet zecd --conf /var/lib/zecd/init.toml init --restore --wallet default
#
# The unit's own config is generated, and points at the LoadCredential copies of
# the password, the age identity and the node cookie; the bootstrap file only
# has to agree with it about network, backend and identity. DynamicUser has no
# user to `sudo -u`, so set `user` for the one-time initialisation or run the
# commands through `systemd-run` as that dynamic identity. The module never
# creates the seed.
# The daemon needs the age identity to decrypt that seed and the RPC password
# clients authenticate with. Both are handed over by LoadCredential: a string
# path outside the store, copied by systemd into /run/credentials/zecd.service/
# where only this service's group can read it. Neither is a `types.path` (which
# would be copied to the world-readable store) and neither is on argv (which
# would be in the unit file, also in the store).
#
# When `node` names a zebra or zakura instance on this host, that node's RPC
# cookie is handed over the same way: a DynamicUser cannot read a file owned by
# another service, and zebra's only authentication is the cookie. The unit is
# ordered after the node and restarted with it, because the cookie rotates.
#
# RPC is spend authority: whoever can reach an unlocked wallet's RPC can move
# its funds. It stays on loopback here, and there is deliberately no
# openFirewall option — a remote client belongs behind a TLS proxy that you
# chose, not behind a firewall flag this module flipped.
self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.zcash.zecd;
  name = "zecd";
  service = import ../service.nix {
    inherit
      lib
      self
      pkgs
      name
      ;
    description = "zecd, a Bitcoin-Core-style Zcash wallet RPC server";
  };
  unit = "zecd";
  stateDir = "/var/lib/${unit}";
  toml = pkgs.formats.toml { };

  # `node` names a unit, `<type>-<instance>`, and the address zecd dials is
  # that instance's own `rpc.listen_addr`. zecd's built-in default (8234) is
  # a convention, not a fact about this host: a zebra that listens on 8232 or
  # on another instance's port would leave the wallet syncing against nothing.
  # No address, no service — the assertion below says what it saw.
  nodeParts = lib.splitString "-" (if cfg.node == null then "" else cfg.node);
  nodeType = lib.head nodeParts;
  nodeInstance = lib.concatStringsSep "-" (lib.tail nodeParts);
  nodeListen =
    if cfg.node == null then
      null
    else
      config.services.zcash.${nodeType}.${nodeInstance}.settings.rpc.listen_addr or null;

  # The module owns the keys it must act on (the paths to secrets, the loopback
  # bind, auto_unlock) and leaves everything else to `settings`. Anything set in
  # `settings` for those keys is overwritten here; the assertion below refuses a
  # non-loopback bind instead of silently ignoring it.
  settings = lib.recursiveUpdate cfg.settings {
    inherit (cfg) datadir;
    backend =
      (cfg.settings.backend or { })
      // lib.optionalAttrs (nodeListen != null) {
        server = "zebra://${nodeListen}";
      };
    rpc = (cfg.settings.rpc or { }) // {
      bind = "127.0.0.1";
      password_file = service.credentialPath unit "rpc-password";
    };
    keys = (cfg.settings.keys or { }) // {
      age_identity = service.credentialPath unit "age-identity";
      auto_unlock = cfg.autoUnlock;
    };
    zebra =
      (cfg.settings.zebra or { })
      // lib.optionalAttrs (cfg.node != null) {
        rpc_cookie = service.credentialPath unit "zebra-cookie";
      };
  };
in
{
  options.services.zcash.zecd = service.options // {
    # This flake builds zecd for x86_64-linux only, and `packages` is filtered
    # by meta.platforms. A mkPackageOption default would therefore be an
    # evaluation error on the other two systems, in every module set that
    # includes this one. Null instead, with an assertion that names what is
    # missing; a user on another system can still set a package explicitly.
    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.zecd or null;
      defaultText = lib.literalMD "`zcash-nix.packages.\${system}.zecd` on systems this flake builds it for";
      description = ''
        The zecd package to run. Defaults to this flake's build where its
        `meta.platforms` includes the system; elsewhere set a package for that
        system explicitly.
      '';
    };

    datadir = lib.mkOption {
      type = lib.types.str;
      default = stateDir;
      description = ''
        zecd's data directory: the wallet, `keys.toml` and the daemon's files.
        Must already contain an initialised wallet — see the example in the
        header of this module. The service starts a wallet; it does not create
        one.

        Only the default (`/var/lib/zecd`) is supported: the unit's
        `StateDirectory`, its ownership and the hardening sandbox are built
        around it. A path outside it would be read-only to the service, so this
        is an assertion rather than a silent failure at first write.
      '';
    };

    node = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "zebra-mainnet";
      description = ''
        Unit name of the zebra or zakura instance on this host that this wallet
        follows, `<node>-<instance>`. The wallet then starts after the node's RPC
        answers, restarts when the node does, and authenticates with the node's
        cookie, which systemd hands over as a credential so the two keep
        separate users. The instance's `settings.rpc.listen_addr` is written as
        `[backend] server = "zebra://<that address>"`; zecd's built-in
        `127.0.0.1:8234` is not assumed. An instance without a `listen_addr`
        fails evaluation rather than pointing the wallet at nothing.
      '';
    };

    settings = lib.mkOption {
      inherit (toml) type;
      default = { };
      example = lib.literalExpression ''
        {
          network = "main";
          # zebrad ships with RPC disabled; give it this port (next to its P2P
          # port) and the default `server = "zebra"` resolves to it.
          backend.server = "zebra://127.0.0.1:8234";
          rpc.port = 8232;
        }
      '';
      description = ''
        Contents of `zecd.toml`, as a Nix attribute set. `zecd example-config`
        prints the annotated reference for the pinned release.

        The module sets `datadir`, `rpc.bind` (loopback only), `rpc.password_file`,
        `keys.age_identity`, `keys.auto_unlock`, and — when `node` is set —
        `zebra.rpc_cookie`. Those values cannot be overridden from here.
      '';
    };

    rpcPasswordFile = service.secretFile ''
      A file holding the password RPC clients authenticate with. zecd also
      accepts a cookie instead of a password, but a fixed password is what a
      payment processor rotates and stores.
    '';

    ageIdentityFile = service.secretFile ''
      The age identity that decrypts the wallet seed in `keys.toml`. Without it
      the wallet can hold watch-only data but cannot spend.
    '';

    autoUnlock = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Decrypt the wallet seed at startup so unattended sends work.

        This keeps spending authority resident in memory for the life of the
        daemon: a process that can read zecd's memory can move funds without any
        further secret. Leave it off unless unattended sending is the point, and
        then treat the host as holding the keys it does.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.package != null;
        message = "services.zcash.zecd.package is null: this flake builds zecd for x86_64-linux only. Set services.zcash.zecd.package to a zecd build for ${pkgs.stdenv.hostPlatform.system}.";
      }
      {
        assertion = cfg.node == null || nodeListen != null;
        message =
          if cfg.node == null then
            "services.zcash.zecd.node is null, so there is no address for [backend] server. Set node to a zebra/zakura unit or set settings.backend.server explicitly."
          else
            "services.zcash.zecd.node = '${cfg.node}' has no settings.rpc.listen_addr, so there is no address for [backend] server. Set services.zcash.${nodeType}.${nodeInstance}.settings.rpc.listen_addr; zecd's 127.0.0.1:8234 default is not assumed.";
      }
      {
        assertion = cfg.node != null || (cfg.settings.backend.server or "") != "";
        message = "services.zcash.zecd: neither node nor settings.backend.server is set, so zecd would fall back to its 127.0.0.1:8234 default. This module does not assume that address; set node to a zebra/zakura unit or set settings.backend.server.";
      }
      {
        assertion = cfg.datadir == stateDir;
        message = "services.zcash.zecd.datadir is '${cfg.datadir}', but only ${stateDir} is supported: the unit's StateDirectory, its ownership and the hardening sandbox are built around it. Leave datadir unset or set it to ${stateDir}.";
      }
      {
        assertion = (cfg.settings.rpc.user or "") != "";
        message = "services.zcash.zecd: settings.rpc.user is '${cfg.settings.rpc.user or ""}'. zecd only enables password authentication when both user and password are set, so an empty user would silently leave the RPC on cookie auth even though rpcPasswordFile is set. Set a non-empty settings.rpc.user (for example \"zec\").";
      }
      {
        assertion = cfg.rpcPasswordFile != null;
        message = "services.zcash.zecd.rpcPasswordFile is not set; the RPC password is delivered as a systemd credential, never from the store or argv.";
      }
      {
        assertion = cfg.ageIdentityFile != null;
        message = "services.zcash.zecd.ageIdentityFile is not set; the age identity decrypts the wallet seed and is delivered as a systemd credential.";
      }
      (service.notInStore "services.zcash.zecd.rpcPasswordFile" cfg.rpcPasswordFile)
      (service.notInStore "services.zcash.zecd.ageIdentityFile" cfg.ageIdentityFile)
      {
        assertion = service.loopback "${cfg.settings.rpc.bind or "127.0.0.1"}:0";
        message = "services.zcash.zecd: settings.rpc.bind is '${
          cfg.settings.rpc.bind or "127.0.0.1"
        }', but the RPC is spend authority and stays on loopback. Put a TLS proxy in front for remote clients.";
      }
    ];

    systemd.services.zecd = {
      description = "zecd Zcash wallet RPC server";
      documentation = [
        "https://github.com/zecrocks/zecd"
        "https://zecd.org"
      ];
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ] ++ lib.optional (cfg.node != null) "${cfg.node}.service";
      wants = [ "network-online.target" ] ++ lib.optional (cfg.node != null) "${cfg.node}.service";
      partOf = lib.optional (cfg.node != null) "${cfg.node}.service";
      unitConfig.RequiresMountsFor = [ cfg.datadir ];

      serviceConfig =
        service.identity cfg unit
        // service.credentials {
          rpc-password = cfg.rpcPasswordFile;
          age-identity = cfg.ageIdentityFile;
          zebra-cookie = lib.mapNullable (node: "/var/lib/${node}/.cookie") cfg.node;
        }
        // {
          ExecStart = lib.escapeShellArgs (
            [
              (lib.getExe (
                lib.throwIfNot (
                  cfg.package != null
                ) "services.zcash.zecd.package is null: this flake builds zecd for x86_64-linux only." cfg.package
              ))
              "--conf"
              (toml.generate "zecd.toml" settings)
            ]
            ++ cfg.extraArgs
          );
        };
    };

    users = service.users { inherit cfg; };
  };
}
