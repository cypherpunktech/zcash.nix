{ callPackage, rustPlatform }:
callPackage ../zebra {
  inherit rustPlatform;
  enableIndexer = true;
}
