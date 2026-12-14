![zcash.nix](./banner.png)

# zcash.nix [![GitHub Actions][gha-badge]][gha] [![X][x-badge]][x]

[gha]: https://github.com/cypherpunktech/zcash.nix/actions
[gha-badge]: https://github.com/cypherpunktech/zcash.nix/actions/workflows/check.yml/badge.svg
[x]: https://x.com/cypherpunk
[x-badge]: https://img.shields.io/twitter/follow/cypherpunk

Nix packages and NixOS modules for the [Zcash](https://z.cash) ecosystem, built from pinned source.

## Packages

| Package | | Binaries |
| --- | --- | --- |
| **zakura** | Zcash full node built for scale | `zakurad`, `zakura-prune-state`, `zakura-rollback-state` |
| **zebra** | Zcash Foundation's node | `zebrad` |
| **zebra-indexed** | Zebra with the spending-transaction index | `zebrad` |
| **zaino** | Zingo Labs' indexer and proxy | `zainod` |
| **zinder** | ZF's service-oriented indexer | `zinder-ingest`, `-projector`, `-query`, `-compat-lightwalletd` |
| **ztreamer** | Light-wallet server with an embedded zakura node | `ztreamerd` |
| **lightwalletd** | Light-client backend | `lightwalletd` |
| **lightwalletd-rs** | Light-client backend, in Rust | `lightwalletd-rs` |
| **zallet** | RPC wallet replacing zcashd's | `zallet` and its zebra backend |
| **zpay** | Payments facilitator (x402, MPP) | `zpay-runtime`, `zspend-runtime` |

Built and run on `x86_64-linux`, `aarch64-linux`, and `aarch64-darwin`.

## Usage

```console
$ nix run github:cypherpunktech/zcash.nix#zakura -- --version
```

```nix
inputs.zcash-nix.url = "github:cypherpunktech/zcash.nix";
nixpkgs.overlays = [ zcash-nix.overlays.default ];
```

```nix
imports = [ zcash-nix.nixosModules.default ];

services.zcash.zakura.mainnet = {
  enable = true;
  settings.rpc.listen_addr = "127.0.0.1:8232"; # freeform zakura.toml
};
```

### Zebra's spending-transaction index

`zebra` and the `services.zcash.zebra` module default build without the
optional spending-transaction index. Go lightwalletd uses Zebra's standard
JSON-RPC and does not need this index. Zebra's `rpc.indexer_listen_addr` gRPC
listener also works without it.

Zallet's direct database backend uses the index to look up the spending
transaction for a transparent outpoint. If you use Zallet or another direct
database reader that relies on the index, select `zebra-indexed` **before
upgrading** for the Zebra instance that owns that database:

```nix
services.zcash.zebra.mainnet.package =
  zcash-nix.packages.${pkgs.stdenv.hostPlatform.system}.zebra-indexed;
```

With the overlay, the same package is `pkgs.zebra-indexed`. Zallet's module
does not select a Zebra instance; keep its backend pointed at the indexed
database. For standalone runs use the `#zebra-indexed` flake package. For OCI
deployments, switch from `ghcr.io/cypherpunktech/zebra:<version>` to
`ghcr.io/cypherpunktech/zebra-indexed:<version>` to keep the index. The `zebra`
image follows the new default, even when the Zebra version tag stays the same.

When plain Zebra opens an existing indexed database, it removes the index in
place. That pass can be expensive on a large database; finalized blocks are
preserved. Switching back to `zebra-indexed` rebuilds the index.

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) and [`AGENTS.md`](AGENTS.md).

## License

[MIT](LICENSE)
