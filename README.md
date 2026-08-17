# medusa_faucet

An on-chain token faucet for a Logos Execution Zone (LEZ), written as a RISC Zero zkVM program.

It hands out testnet tokens without anyone holding a hot wallet full of them: the treasuries are
program-derived accounts the faucet program itself owns, and the per-claimant cooldown is enforced
**on chain** by the guest, not by a server that can be restarted or bypassed.

Built for the [Medusa wallet](https://github.com/paradoxcomputer/medusa), but it has no dependency
on the wallet: the client here is a normal CLI and the program is a normal LEZ program.

- **Program id (ImageID):** `fe68ee1535e3a97c05c44c9d5f3e36337474de98014f46e5b26476b990c568e6`
- **Deployed on:** `paradox-clearnet` and `logos-testnet` (addresses below)
- **Licence:** Apache-2.0

---

## Contents

| Path | What it is |
|---|---|
| `guest/` | the zkVM program: the thing that actually decides what may be claimed |
| `shared/` | the instruction enum, PDA derivations and the claim-amount formula, shared by guest and client so the encodings cannot drift |
| `client/` | `medusa-faucet-client`: deploy, initialise treasuries, claim |
| `patches/` | the engine patch series `setup-engine.sh` applies |
| `guest/medusa_faucet.bin` | the exact deployed guest, so you can verify rather than rebuild |

---

## How it works

### The accounts

Two kinds of program-derived account, both in the faucet program's own public PDA namespace:

| PDA | Seed | Holds |
|---|---|---|
| treasury(definition) | `SHA-256("MEDUSA/treasury/" ‖ definition_id)` | a token holding, one per token definition |
| marker(claimant) | `SHA-256("MEDUSA/claim/" ‖ claimant_id)` | `last_claim_ms: u64` |

A PDA has no private key. Nobody can spend a treasury except the program, and only along the one
path the guest allows: a `Claim` that satisfies every assertion below.

### A claim

`Claim` takes `2n + 3` accounts, in order:

```
[owner, ata_1 … ata_n, treasury_1 … treasury_n, marker, CLOCK_01]
```

and the guest asserts, before anything moves:

- **The owner is authorized.** It is the only signature in the claim, so it is the only thing
  proving who is claiming, and the cooldown binds to it. Without this, a caller could name
  somebody else's ATAs, or their own with a marker they picked.
- **Each destination really is that owner's ATA for that definition**, re-derived rather than
  trusted because it sits in the right slot. Otherwise a claim would pay whatever account the
  caller put there while still spending the owner's cooldown.
- **The marker is the faucet's PDA for this claimant**, and the cooldown has elapsed. A fresh
  (default) marker means "never claimed".
- **No definition appears twice.** Distinctness is a property of the *set*, so no per-pair check
  can catch it: a claim naming the same token in several pairs once drained
  `n × claim_amount` against a single cooldown. That build is superseded; see
  [Previous builds](#previous-builds).
- **The timestamp comes from `CLOCK_01`**, the system clock account, not from the caller.

The payout is a pure function of committed inputs (`clock_ms`, claimant, definition), so the
prover has **no freedom over the amount**: between `MIN_AMOUNT` (10) and `MAX_AMOUNT` (500) per
token, decided on chain.

The cooldown is **6 hours** (`COOLDOWN_MS = 21_600_000`) per claimant, across all tokens.

### Why the ImageID matters

A RISC Zero program's id **is** the hash of its binary, and every treasury address is a PDA of
that id. So rebuilding the guest with any change moves every treasury and produces a different
program. That is also why the wallet checks the id of the `.bin` on disk before claiming: whoever
writes that file otherwise chooses which program your signature goes to.

---

## Using the already-deployed faucet

Nothing to build. The program is deployed and funded on both public zones.

### Addresses

**paradox-clearnet** (`https://seq-testnet.paradox.computer/`)

| Token | Definition | Treasury |
|---|---|---|
| GOLD | `8s3is166TjLLnnW2ark7P8EaXd6JctmB8TdFyQjfcXcC` | `Ecsr89CYDJ9cnB4E8tVdvVM3xUjqexUGh6fGAKFHmYgJ` |
| SILV | `ESzFSiGDHffJBxrTR9bRUsbDf6AyqXX5oCL3QJszJNWy` | `HadizEAxcniTjwrxfX5fmjHTRdSYQ8ZAa1FyBKb4H4s1` |
| BRNZ | `87F1T6q5F5aRasjRsrMcrhS7MXzxH6QwMAUSDWBtErLn` | `ERuQAMcL3ZJb9FXXvmh9dw7vN2pnmeaLYuZKdc9DQLtP` |

**logos-testnet** (`https://testnet.lez.logos.co/`)

| Token | Definition | Treasury |
|---|---|---|
| GOLD | `CbFY4JMzmbUQXCgRDCTB2RjEfZsC3RWdyjqU3cUYhbhW` | `BReTgMo9KZaE4cZQT4uSEZdhsiEgaSaUD1EvbqNuPZQG` |
| SILV | `6g6uu2qY8UmUkxGFDuv66LfuJhx51eS3SGjKpY6oMK66` | `EhhtUHWLeniaDwGZynToX2GPUygZmSmWuuMHtzLtw8U9` |
| BRNZ | `6SEMCjTX5Zkkf5R1b8hWLmfUhy9WVBsDPHtU8ponF4w1` | `Hbkh6N9wk1PKwTeZPqUgs9nL3kXhd99byT3f9Lq2qWqe` |

Treasuries are PDAs of the program id, so these are derived, not chosen.
`shared/tests/derive_addrs.rs` re-derives all six and fails if the table and the program id are
ever edited apart.

### Easiest route: the wallet

The [Medusa wallet](https://github.com/paradoxcomputer/medusa) has a faucet button that runs this
claim for you and needs no CLI at all. It bundles `medusa-faucet-client` and the guest `.bin`, and
verifies the binary's ImageID before it signs anything.

### From this CLI

You need a wallet home with an account that exists on the zone, and the wallet CLI to create one.
Every subcommand reads the wallet password on **stdin** and prints a single JSON object.

```sh
# 0) build the client (see Building below)
export LEE_WALLET_HOME_DIR=~/.local/share/medusa-wallet

# 1) confirm the binary you have is the deployed program (offline: no wallet, no network)
./client/target/release/medusa-faucet-client info --bin guest/medusa_faucet.bin
# -> {"ok":true,"programId":"fe68ee15…","binSizeBytes":446828}

# 2) claim. --account is the ONE account whose ATAs receive the tokens;
#    --definitions is a comma-separated list for that zone (see the tables above).
printf '%s\n' "$WALLET_PASSWORD" | ./client/target/release/medusa-faucet-client claim \
    --bin guest/medusa_faucet.bin \
    --account Public/<your-account-id> \
    --definitions 8s3is166TjLLnnW2ark7P8EaXd6JctmB8TdFyQjfcXcC,ESzFSiGDHffJBxrTR9bRUsbDf6AyqXX5oCL3QJszJNWy
```

The client creates any missing ATAs first and waits for each to land, then submits the claim and
polls for inclusion. Two failures it names for you rather than letting the sequencer swallow them:
an **unelapsed cooldown** (it says how many minutes remain) and an **uninitialised treasury**.

If a claim is not included within a few blocks the client fails loudly. On a LEZ that usually
means the program rejected it: re-check the definitions belong to the zone you are pointed at.

---

## Running your own faucet

Do this if you run your own zone, or want your own tokens.

You get a **different program id**, because the id is the hash of the binary and yours will differ
from the deployed one the moment anything about the build differs. That is expected. Every
treasury address moves with it.

### 1. Build the engine tree

```sh
./setup-engine.sh          # clones logos-execution-zone at the pinned rev, applies patches/
```

The crates here have path dependencies on that tree. The pin matters: the engine types decide the
on-chain encodings, so a guest built against a different generation is a program that reads
accounts differently.

### 2. Build the guest reproducibly

```sh
cargo risczero build --manifest-path guest/Cargo.toml
# -> target/riscv32im-risc0-zkvm-elf/docker/medusa_faucet.bin  (+ prints the ImageID)
```

This runs in Docker on purpose: the ImageID must not depend on your local toolchain. Record the
ImageID it prints, it is your program id.

### 3. Build the client and deploy

```sh
cargo build --release --manifest-path client/Cargo.toml
export LEE_WALLET_HOME_DIR=~/.local/share/medusa-wallet

printf '%s\n' "$PW" | ./client/target/release/medusa-faucet-client deploy \
    --bin target/riscv32im-risc0-zkvm-elf/docker/medusa_faucet.bin
```

### 4. Create and fund a treasury per token

`init-treasury` is idempotent, so it is safe to re-run.

```sh
printf '%s\n' "$PW" | ./client/target/release/medusa-faucet-client init-treasury \
    --bin <your bin> --definition <DEFINITION_ID>
```

It prints the treasury address. **Funding it is a plain token send** from whatever account holds
your supply, using the wallet CLI:

```sh
wallet token send --from Public/<SUPPLY_ID> --to Public/<TREASURY_ID> --amount 300000
```

The treasury is initialised by then, so a cross-wallet credit lands fine. The faucet cannot mint:
it only hands out what you put in, which is why an empty treasury is the one failure the client
cannot pre-check for you.

### 5. Point your users at it

The definition and treasury ids are all a claimant needs. If you want the Medusa wallet to offer
your faucet, it reads its zone table from `kFaucetZones` in the wallet source; a zone the wallet
does not know still works from this CLI.

---

## Building

```sh
./setup-engine.sh                                        # once
cargo test  --manifest-path shared/Cargo.toml            # pure: no chain, no network
cargo build --release --manifest-path client/Cargo.toml
cargo risczero build --manifest-path guest/Cargo.toml    # needs Docker
```

`shared/`'s tests are worth running on any change: they cover the amount band, the seed
domain-separation, the duplicate-definition rule, and a known-answer vector that re-derives the
addresses of a **previously deployed** program. That vector is frozen on purpose. It is only worth
something if it stays frozen, so do not refresh it to match the current table.

## Previous builds

**2026-08-03**, ImageID `3c56ad0e1d2be3b57582d91187892daa8be2b63d300c2c9d9df318a494dcb885`.
The first guest to refuse a claim naming the same token twice. Superseded by the v0.2.2 rebuild;
the chains it was deployed on no longer exist.

**2026-07-30**, ImageID `523320bdfff97cdbec1f01fdb5de9c37b4555abb7585cd123d77e9d09756e571`.
Superseded because one claim could drain `n × claim_amount` from a treasury against a single
cooldown by naming the same token in several pairs. Do not deploy this build.

## Licence

Apache-2.0, see `LICENSE`.

`patches/` contains modifications to
[logos-execution-zone](https://github.com/logos-blockchain/logos-execution-zone) (MIT or
Apache-2.0); `setup-engine.sh` fetches that project at a pinned commit and applies them.
