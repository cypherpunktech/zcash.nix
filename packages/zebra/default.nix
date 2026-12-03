# zebra — the Zcash Foundation's Zcash full node.
#
# WHY THIS EXISTS: nixpkgs' only Zcash node is `zcash` 5.4.2, i.e. zcashd, which
# is sunset. Zebra is the maintained replacement and has no nixpkgs attribute at
# all. This derivation is the anchor of the repo.
#
# Version bumps: `just update zebra`. Never hand-write a hash — set it to
# lib.fakeHash, build, and copy the real one out of the error.
{
  lib,
  rustPlatform,
  fetchFromGitHub,
  protobuf,
}:
let
  version = "7.2.0";
  src = fetchFromGitHub {
    owner = "ZcashFoundation";
    repo = "zebra";
    # `tag`, not `rev`: the hash below is what actually pins the bytes, so the
    # field's job is to say which release this is. A moved tag changes the hash
    # and fails the build loudly rather than silently building something else.
    tag = "v${version}";
    hash = "sha256-CHXkqEI0bmCO8vNMdNlaKtEbkAkCWrXVin/jeNRvPOw=";
  };
in
rustPlatform.buildRustPackage {
  pname = "zebra";
  inherit src version;

  # cargoHash (fetchCargoVendor), not cargoLock.lockFile: the lockfiles across
  # this repo's packages carry git dependencies, which fetchCargoVendor resolves
  # on its own where cargoLock would demand a hand-maintained outputHashes map.
  # One mechanism for all six packages.
  cargoHash = "sha256-Kts9puGu3pCvxYu3fK6Y4GOJK9kHSXYILlvwLiAdhM4=";

  # The workspace also builds zebra-utils' developer tools. They are
  # feature-gated, useful to Zebra maintainers rather than node operators, and
  # would be dead weight in the closure. The node is the point.
  cargoBuildFlags = [
    "-p"
    "zebrad"
  ];

  # `indexer` is off in upstream's default build and required by zallet: it
  # adds a spending-transaction index to the state database (the on-disk
  # format version carries `+indexer`), which zallet's backend, compiled with
  # the same feature, reads directly. A node without it produces a database
  # the wallet cannot use, and services.zcash.zallet would be a lie.
  #
  # `internal-miner` is what makes Regtest usable: without it a local network
  # has no way to produce blocks except an external miner. Inert unless
  # `mining.internal_miner = true`; tests/stack.nix depends on it.
  buildFeatures = [
    "indexer"
    "internal-miner"
  ];

  # Zebra's suite is node integration testing: it wants live network peers and
  # real chain state, neither of which exists in the sandbox. The smoke check
  # that runs the binary is this package's actual proof.
  doCheck = false;

  # The state database FORMAT major version this build expects, read from the
  # pinned source rather than restated here. Zebra loads a published snapshot
  # only when the archive's db_major equals this number, and the failure is
  # silent: an archive from another major is ignored and the node syncs from
  # genesis. modules/zebra passes this file to the restore script so the
  # selection can refuse an incompatible archive instead of pretending.
  postInstall = ''
    install -d "$out/share/zebra"
    grep -oE 'DATABASE_FORMAT_VERSION: u64 = [0-9]+' \
      "${src}/zebra-state/src/constants.rs" \
      | grep -oE '[0-9]+$' > "$out/share/zebra/database-format-version"
    test -s "$out/share/zebra/database-format-version"
  '';

  nativeBuildInputs = [
    protobuf
    # librocksdb-sys runs bindgen. The hook sets LIBCLANG_PATH without dragging
    # all of LLVM into the build. These two are exactly what zebra's own
    # docker/Dockerfile apt-installs: libclang-dev and protobuf-compiler.
    rustPlatform.bindgenHook
  ];

  env.PROTOC = "${protobuf}/bin/protoc";

  passthru.smokeArgs = [ "--version" ];

  meta = {
    description = "Zcash Foundation's independent, consensus-compatible Zcash node";
    homepage = "https://zfnd.org/zebra/";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "zebrad";
    # Every platform here has been built AND had its binary run, by CI on all
    # three (.github/workflows/discover.yml decides the runners).
    platforms = [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
}
