# services.zcash.zebra — run Zebra as a hardened systemd service.
#
# The structure lives in ../node.nix, shared with Zakura, which is a Zebra fork
# and identical in every way a systemd unit can see.
self:
import ../node.nix {
  inherit self;
  name = "zebra";
  description = "Zebra, the Zcash Foundation's Zcash node";
  documentation = [ "https://zebra.zfnd.org/" ];
  defaultPeerPort = "[::]:8233";
  # The Zcash Foundation publishes chain-state archives at snapshots.zfnd.org,
  # one manifest per network, newest first. A full mainnet sync otherwise takes
  # days; this is the upstream-supported way to start near the tip.
  #
  # Only archive-mode snapshots are published, and only for the current state
  # database format. Zebra ignores an archive cut for another major and syncs
  # from genesis without an error, so the restore script compares db_major
  # against the number this build was compiled with (packages/zebra installs it
  # at share/zebra/database-format-version) before it downloads anything.
  snapshotManifests = {
    mainnet.archive = "https://snapshots.zfnd.org/mainnet/snapshots.json";
    testnet.archive = "https://snapshots.zfnd.org/testnet/snapshots.json";
  };
  snapshotVersionField = "zebrad_version";
  snapshotMajorPath = "/share/zebra/database-format-version";
}
