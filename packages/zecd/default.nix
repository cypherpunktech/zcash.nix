# zecd — an audited zcashd wallet replacement.
#
# WHY THIS EXISTS: zcashd reached its end-of-support halt on 18 July 2026 and
# does not support NU6.3. Zallet is the supported destination but is still beta;
# zecd is the production-tested alternative for server-side integrators — a
# Bitcoin-Core-style JSON-RPC wallet server that talks to a local zebra or
# zakura over JSON-RPC and needs no indexer. nixpkgs has no zecd attribute.
#
# Version bumps: `just update zecd`. Both hashes below came out of the build
# that first fetched this release; never guess one, and paste the whole value.
{
  lib,
  rustPlatform,
  fetchFromGitHub,
  protobuf,
  pkg-config,
}:
let
  # v0.10.0 is the newest non-prerelease tag. It was published after the Zellic
  # audit report (2026-07-23) and after the pre-release audit hardening, so it
  # contains every published finding's fix.
  version = "0.10.0";

  src = fetchFromGitHub {
    owner = "zecrocks";
    repo = "zecd";
    tag = "v${version}";
    hash = "sha256-Snm24Qj3fkdrxUidDg2YcIVutgUfMIBye2OjQIC4kXY=";
  };
in
rustPlatform.buildRustPackage {
  pname = "zecd";
  inherit version src;

  cargoHash = "sha256-QCxNh2ldOji+lLERqGVVSsIsY0u/l0trbjvQn2zgHBg=";

  # Upstream's tests are the regtest harness in regtest-harness/, which boots
  # nodes and drives them over RPC. The sandbox has no network and no chain;
  # the smoke check that runs the binary is this package's proof, as with zebra.
  doCheck = false;

  nativeBuildInputs = [
    protobuf
    pkg-config
    # zecd links sqlite through librustzcash; the *-sys crates and any bindgen
    # step need libclang, which this hook provides without all of LLVM.
    rustPlatform.bindgenHook
  ];

  env.PROTOC = "${protobuf}/bin/protoc";

  passthru.smokeArgs = [ "--version" ];

  meta = {
    description = "Audited zcashd wallet replacement: a Bitcoin-Core-style JSON-RPC wallet server for Zcash";
    homepage = "https://github.com/zecrocks/zecd";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "zecd";
    # Only the platform this repository has actually built and run it on. The
    # other two systems are a build away, not a claim to make first.
    platforms = [ "x86_64-linux" ];
  };
}
