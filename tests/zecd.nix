# Boots a regtest zebra and a zecd wallet pointed at it.
#
# The pairing is the point: zecd has no chain of its own. It dials the node's
# JSON-RPC, authenticates with that node's cookie, and answers bitcoind-style
# wallet calls. A module that gets the backend address, the cookie credential,
# or the unit ordering wrong produces a wallet that starts and syncs against
# nothing -- which is exactly what this test can see and a smoke check cannot.
#
# Only x86_64-linux is claimed by packages/zecd today, so the wallet half is
# gated there; the node half still evaluates everywhere and keeps the test's
# module surface covered on the other systems.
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

      environment.systemPackages = lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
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

  testScript = ''
    machine.wait_for_unit("zebra-regtest.service")
    machine.wait_for_open_port(18232)

    # Initialise the wallet as the operator would: the module starts a wallet,
    # it never creates one. The mnemonic is BIP-39's all-zero test vector; the
    # age identity is generated here and then handed to the unit by
    # LoadCredential.
    machine.succeed("age-keygen -o /var/lib/test-secrets/zecd-age-identity")
    machine.succeed("chmod 0400 /var/lib/test-secrets/zecd-age-identity")
    machine.succeed("systemctl stop zecd")
    machine.succeed("install -d -o zecd -g zecd -m 0700 /var/lib/zecd")
    machine.succeed(
        "ZECD_MNEMONIC='abandon abandon abandon abandon abandon abandon "
        "abandon abandon abandon abandon abandon about' "
        "ZECD_AGE_IDENTITY=/var/lib/test-secrets/zecd-age-identity "
        "zecd --datadir /var/lib/zecd init --restore --wallet default"
    )
    machine.succeed("chown -R zecd:zecd /var/lib/zecd")

    machine.succeed("systemctl start zecd")
    machine.wait_for_unit("zecd.service")

    # A wallet question, answered by the node's chain: the same shape zaino's
    # stack test asks, through the RPC zecd exists to serve.
    machine.wait_until_succeeds(
        "curl -s --user zec:test-rpc-password "
        "-H 'Content-Type: application/json' "
        "--data '{\"jsonrpc\":\"1.0\",\"id\":1,\"method\":\"getblockchaininfo\",\"params\":[]}' "
        "http://127.0.0.1:8232 | grep -q result",
        timeout=180,
    )
  '';
}
