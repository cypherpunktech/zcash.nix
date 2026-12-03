# Boots a regtest zebra and a zecd wallet pointed at it.
#
# The pairing is the point: zecd has no chain of its own. It dials the node's
# JSON-RPC, authenticates with that node's cookie, and answers bitcoind-style
# wallet calls. A module that gets the backend address, the cookie credential,
# or the unit ordering wrong produces a wallet that starts and syncs against
# nothing -- which is exactly what this test can see and a smoke check cannot.
#
# packages/zecd claims x86_64-linux only. On the other systems this test still
# boots the node and asserts that the wallet unit is absent, so an ARM run is
# visibly a statement about packaging, not a wallet verification.
self: _: {
  name = "zcash-zecd";

  nodes.machine =
    { pkgs, lib, ... }:
    {
      services.zcash.zebra.regtest = {
        enable = true;
        settings = {
          # The address the module must copy into zecd's [backend] server.
          rpc.listen_addr = "127.0.0.1:18232";
          rpc.enable_cookie_auth = true;
        };
      };

      services.zcash.zecd = lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
        enable = true;
        user = "zecd";
        node = "zebra-regtest";
        rpcPasswordFile = "/var/lib/test-secrets/zecd-rpc-password";
        ageIdentityFile = "/var/lib/test-secrets/zecd-age-identity";
        settings = {
          network = "regtest";
          rpc.user = "zec";
          # zecd's own listener. The node's RPC is on 18232 and only the
          # backend dials it; clients authenticate here.
          rpc.port = 8232;
        };
      };

      environment.systemPackages = [
        pkgs.jq
      ]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
        pkgs.age
        (lib.getBin self.packages.${pkgs.stdenv.hostPlatform.system}.zecd)
      ];

      # The RPC password is a credential in the unit; the test only needs a file
      # for LoadCredential to read. The age identity is generated at test time
      # because it has to decrypt the wallet's keys.toml.
      systemd.tmpfiles.rules = [
        "d /var/lib/test-secrets 0700 root root -"
        "f /var/lib/test-secrets/zecd-rpc-password 0400 root root - test-rpc-password"
      ];

      virtualisation.memorySize = 2048;
    };

  testScript =
    { nodes, ... }:
    if nodes.machine.nixpkgs.hostPlatform.isx86_64 then
      ''
        machine.wait_for_unit("zebra-regtest.service")
        machine.wait_for_open_port(18232)

        # Initialise the wallet as the operator would: the module starts a
        # wallet, it never creates one. The bootstrap config carries the same
        # network, backend and identity the unit's generated config will use;
        # `init` itself reads the node's chain tip, so it needs the node's
        # cookie while the service is stopped and the credential directory does
        # not exist yet. The mnemonic is BIP-39's all-zero test vector.
        machine.succeed("age-keygen -o /var/lib/test-secrets/zecd-age-identity")
        machine.succeed("chmod 0400 /var/lib/test-secrets/zecd-age-identity")
        machine.succeed("systemctl stop zecd")
        machine.succeed("install -d -o zecd -g zecd -m 0700 /var/lib/zecd")
        machine.succeed(
            """cat > /var/lib/zecd/init.toml <<'EOF'
        network = "regtest"
        datadir = "/var/lib/zecd"
        [backend]
        server = "zebra://127.0.0.1:18232"
        [zebra]
        rpc_cookie = "/var/lib/zebra-regtest/.cookie"
        [keys]
        age_identity = "/var/lib/test-secrets/zecd-age-identity"
        [rpc]
        port = 8232
        user = "zec"
        EOF"""
        )
        machine.succeed(
            "ZECD_MNEMONIC='abandon abandon abandon abandon abandon abandon "
            "abandon abandon abandon abandon abandon about' "
            "zecd --conf /var/lib/zecd/init.toml init --restore --wallet default"
        )
        machine.succeed("chown -R zecd:zecd /var/lib/zecd")

        machine.succeed("systemctl start zecd")
        machine.wait_for_unit("zecd.service")

        # A successful call must be a success *body*: `{"result": null,
        # "error": ...}` passes a grep for "result" but proves the daemon never
        # reached the node.
        machine.wait_until_succeeds(
            "curl -sS --fail --user zec:test-rpc-password "
            "-H 'Content-Type: application/json' "
            "--data '{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"getblockchaininfo\",\"params\":[]}' "
            "http://127.0.0.1:8232 | "
            "jq -e '.error == null and (.result.blocks | type == \"number\")'",
            timeout=240,
        )

        # The password is authentication, not decoration: a wrong one is
        # refused rather than answered.
        machine.fail(
            "curl -sf --user zec:wrong-password "
            "-H 'Content-Type: application/json' "
            "--data '{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"getblockchaininfo\",\"params\":[]}' "
            "http://127.0.0.1:8232"
        )
      ''
    else
      ''
        machine.wait_for_unit("zebra-regtest.service")

        # zecd is not packaged for this system, so the wallet module is disabled.
        # This is the packaging claim, not a wallet test.
        machine.fail("systemctl cat zecd.service")
      '';
}
