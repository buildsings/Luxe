# Luxe

High-end product authentication layer built on the Stacks blockchain. Luxe provides serial-level verification that separates genuine luxury goods from convincing counterfeits. Each product is registered with a unique serial hash, tracked through ownership changes, and audited via an immutable on-chain verification log.

---

## Table of Contents

- [Overview](#overview)
- [How It Works](#how-it-works)
- [Features](#features)
- [Contract Architecture](#contract-architecture)
  - [Data Structures](#data-structures)
  - [Product Status Codes](#product-status-codes)
  - [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Verifier Management](#verifier-management)
  - [Brand Management](#brand-management)
  - [Product Registration](#product-registration)
  - [Product Verification](#product-verification)
  - [Ownership Transfer](#ownership-transfer)
  - [Theft and Counterfeit Reporting](#theft-and-counterfeit-reporting)
  - [Read-Only Queries](#read-only-queries)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Luxe is a Clarity smart contract deployed on the Stacks blockchain that enables luxury brands and authorized third-party verifiers to register, authenticate, and track physical products on-chain. By committing a SHA-256 hash of each product's serial number, the contract provides strong authenticity guarantees without exposing proprietary serial data publicly.

The system supports a full product lifecycle: registration, authentication, two-step ownership transfer, theft reporting, recovery, recall, and destruction.

---

## How It Works

1. The contract owner registers luxury brands and authorizes third-party verifiers.
2. A brand owner registers individual products by submitting a `serial-hash` — the SHA-256 hash of `(brand-id || serial-number)` computed off-chain — along with product metadata.
3. Any authorized verifier, brand owner, or the contract owner can log verification events against a product, building an immutable audit trail.
4. Product owners transfer ownership via a two-step propose-and-accept flow, preventing accidental or unauthorized transfers.
5. Stolen, recalled, or destroyed products are flagged on-chain, making their status immediately queryable by any party.

---

## Features

- **Brand Registry** — Contract owner approves and manages luxury brand accounts; each brand maps to a unique ID and owner address.
- **Serial Hash Commitment** — Only a 32-byte `sha256(brand-id || serial-number)` is stored on-chain, protecting trade-secret serial data while still enabling trustless verification.
- **Immutable Verification Log** — Every authentication event is appended to a per-product log with verifier identity, block height, and an optional note.
- **Two-Step Ownership Transfer** — A `propose-transfer` / `accept-transfer` pattern prevents assets from being sent to the wrong address.
- **Theft and Counterfeit Reporting** — Owners, brand owners, verifiers, and the contract owner can flag products as stolen. Flagged products automatically have pending transfers cancelled.
- **Product Lifecycle Management** — Products can be marked as active, stolen, recalled, or destroyed, with each state change queryable via read-only functions.
- **Role-Based Access Control** — Three distinct authority layers: contract owner, brand owners, and authorized verifiers.
- **Global Registry Stats** — On-chain counters track total registered products and brands.

---

## Contract Architecture

### Data Structures

| Map / Variable | Key | Value Summary |
|---|---|---|
| `total-products` | — | Global count of registered products |
| `total-brands` | — | Global count of registered brands |
| `verifiers` | `address: principal` | Verifier name, active status, and metadata |
| `brands` | `brand-id: uint` | Brand name, owner, active flag, product count |
| `brand-by-owner` | `owner: principal` | Reverse lookup from owner address to brand ID |
| `products` | `serial-hash: (buff 32)` | Full product record including owner, status, and verification timestamps |
| `pending-transfers` | `serial-hash: (buff 32)` | In-flight ownership transfer (from, to, initiated-at) |
| `verification-log` | `serial-hash`, `log-index` | Individual verification event records |
| `verification-count` | `serial-hash: (buff 32)` | Per-product verification event counter |
| `theft-reports` | `serial-hash`, `report-index` | Individual theft/counterfeit report records |
| `theft-report-count` | `serial-hash: (buff 32)` | Per-product theft report counter |

### Product Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-ACTIVE` | `u1` | Product is genuine and in circulation |
| `STATUS-STOLEN` | `u2` | Product has been reported stolen or suspected counterfeit |
| `STATUS-RECALLED` | `u3` | Product has been recalled by the brand |
| `STATUS-DESTROYED` | `u4` | Product has been permanently retired |

### Error Codes

| Constant | Code | Trigger Condition |
|---|---|---|
| `ERR-NOT-OWNER` | `u100` | Caller is not the contract owner |
| `ERR-NOT-AUTHORIZED` | `u101` | Caller lacks the required role for the operation |
| `ERR-ALREADY-REGISTERED` | `u102` | Brand or verifier is already registered |
| `ERR-NOT-FOUND` | `u103` | Product, brand, or verifier does not exist |
| `ERR-ALREADY-VERIFIED` | `u104` | Reserved for future use |
| `ERR-SERIAL-INVALID` | `u105` | Reserved for future use |
| `ERR-BRAND-NOT-FOUND` | `u106` | Specified brand ID does not exist |
| `ERR-BRAND-INACTIVE` | `u107` | Brand has been deactivated |
| `ERR-PRODUCT-STOLEN` | `u108` | Operation blocked because product is not in active status |
| `ERR-TRANSFER-PENDING` | `u109` | A transfer is already pending for this product |
| `ERR-NO-PENDING-TRANSFER` | `u110` | No pending transfer exists for this product |
| `ERR-WRONG-RECIPIENT` | `u111` | Caller is not the intended transfer recipient |
| `ERR-SELF-TRANSFER` | `u112` | Sender and recipient are the same principal |
| `ERR-ALREADY-REPORTED` | `u113` | Reserved for future use |

---

## Contract Functions

### Verifier Management

These functions are restricted to the contract owner and manage a whitelist of trusted third-party authenticators such as resellers, customs agents, or authentication services.

---

#### `add-verifier`

Registers a new authorized verifier.

| Parameter | Type | Description |
|---|---|---|
| `address` | `principal` | Stacks address of the verifier |
| `name` | `string-ascii 64` | Human-readable name of the verifying entity |

- **Authorization**: Contract owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-OWNER`, `ERR-ALREADY-REGISTERED`

---

#### `deactivate-verifier`

Revokes an active verifier's authentication privileges without deleting the record.

| Parameter | Type | Description |
|---|---|---|
| `address` | `principal` | Address of the verifier to deactivate |

- **Authorization**: Contract owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-OWNER`, `ERR-NOT-FOUND`

---

#### `reactivate-verifier`

Restores authentication privileges to a previously deactivated verifier.

| Parameter | Type | Description |
|---|---|---|
| `address` | `principal` | Address of the verifier to reactivate |

- **Authorization**: Contract owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-OWNER`, `ERR-NOT-FOUND`

---

### Brand Management

These functions control the lifecycle of luxury brand accounts. Only registered, active brands may register products.

---

#### `register-brand`

Registers a new luxury brand and assigns it a unique sequential brand ID.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Display name of the brand |
| `brand-owner` | `principal` | Stacks address that will own and manage the brand |

- **Authorization**: Contract owner only.
- **Returns**: `(ok brand-id)` where `brand-id` is the assigned `uint`.
- **Errors**: `ERR-NOT-OWNER`, `ERR-ALREADY-REGISTERED`

---

#### `transfer-brand-ownership`

Transfers ownership of a brand to a new principal, updating both the primary brand record and the reverse-lookup index.

| Parameter | Type | Description |
|---|---|---|
| `brand-id` | `uint` | ID of the brand to transfer |
| `new-owner` | `principal` | Address of the incoming brand owner |

- **Authorization**: Current brand owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-BRAND-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-BRAND-INACTIVE`, `ERR-SELF-TRANSFER`

---

#### `deactivate-brand`

Deactivates a brand, preventing further product registrations under it. Intended for fraud enforcement or legal compliance actions.

| Parameter | Type | Description |
|---|---|---|
| `brand-id` | `uint` | ID of the brand to deactivate |

- **Authorization**: Contract owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-OWNER`, `ERR-BRAND-NOT-FOUND`

---

### Product Registration

---

#### `register-product`

Creates an on-chain authenticity record for a physical product. The `serial-hash` must be computed off-chain as `sha256(brand-id || serial-number)` before calling this function.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | SHA-256 hash of the concatenated brand ID and serial number |
| `brand-id` | `uint` | ID of the brand that manufactures the product |
| `product-name` | `string-ascii 128` | Full product name |
| `category` | `string-ascii 64` | Product category (e.g., "Handbag", "Watch", "Jewellery") |
| `model-number` | `string-ascii 64` | Manufacturer model or SKU reference |
| `manufacture-year` | `uint` | Four-digit year of manufacture |
| `initial-owner` | `principal` | Stacks address of the first owner (may differ from registrant) |

- **Authorization**: Brand owner of the specified `brand-id`, or contract owner.
- **Returns**: `(ok serial-hash)` on success.
- **Errors**: `ERR-BRAND-NOT-FOUND`, `ERR-BRAND-INACTIVE`, `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-REGISTERED`
- **Side Effects**: Increments the brand's `product-count` and the global `total-products` counter.

---

### Product Verification

---

#### `verify-product`

Appends an authentication event to the product's immutable verification log and updates the `last-verified-at` and `last-verified-by` fields on the product record.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |
| `note` | `string-ascii 256` | Free-text note describing the verification context |

- **Authorization**: Active verifiers, brand owner of the product's brand, or contract owner.
- **Returns**: `(ok log-index)` where `log-index` is the zero-based index of the written log entry.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`

---

### Ownership Transfer

Product ownership changes follow a two-step propose-and-accept pattern to prevent misdirected transfers.

---

#### `propose-transfer`

Initiates an ownership transfer by recording the intended recipient on-chain. The product must be in `STATUS-ACTIVE` and must not already have a pending transfer.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |
| `recipient` | `principal` | Stacks address of the intended new owner |

- **Authorization**: Current product owner only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-PRODUCT-STOLEN`, `ERR-SELF-TRANSFER`, `ERR-TRANSFER-PENDING`

---

#### `accept-transfer`

Completes an ownership transfer. The caller must be the exact recipient recorded in the pending transfer. Updates the product owner and increments the `transfer-count`.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |

- **Authorization**: Designated recipient from the pending transfer only.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NO-PENDING-TRANSFER`, `ERR-NOT-FOUND`, `ERR-WRONG-RECIPIENT`, `ERR-PRODUCT-STOLEN`

---

#### `cancel-transfer`

Cancels an in-flight transfer. Only the original proposing owner may cancel.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |

- **Authorization**: Original transfer proposer (the `from` address).
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NO-PENDING-TRANSFER`, `ERR-NOT-AUTHORIZED`

---

### Theft and Counterfeit Reporting

---

#### `report-stolen`

Flags a product as stolen or suspected counterfeit. Appends a timestamped report to the theft log, sets product status to `STATUS-STOLEN`, and automatically cancels any pending transfer.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |
| `description` | `string-ascii 256` | Description of the theft or counterfeit suspicion |

- **Authorization**: Product owner, brand owner, active verifier, or contract owner.
- **Returns**: `(ok report-index)` where `report-index` is the zero-based index of the written report entry.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`

---

#### `mark-recovered`

Clears the `STATUS-STOLEN` flag and returns a product to `STATUS-ACTIVE` after it has been recovered.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |

- **Authorization**: Brand owner or contract owner.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`

---

#### `recall-product`

Sets a product's status to `STATUS-RECALLED` and cancels any pending transfer. Intended for safety recalls or quality-control withdrawals.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |

- **Authorization**: Brand owner or contract owner.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`

---

#### `destroy-product`

Permanently retires a product by setting its status to `STATUS-DESTROYED` and cancelling any pending transfer. Destroyed products cannot be verified.

| Parameter | Type | Description |
|---|---|---|
| `serial-hash` | `(buff 32)` | Hash identifying the product |

- **Authorization**: Brand owner or contract owner.
- **Returns**: `(ok true)` on success.
- **Errors**: `ERR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`

---

### Read-Only Queries

All read-only functions are free to call and do not require a transaction.

---

#### `get-product`

Returns the full product record for a given serial hash, or `none` if not found.

```
(get-product (serial-hash (buff 32)))
```

---

#### `is-authentic`

Returns `true` if the serial hash corresponds to a registered product currently in `STATUS-ACTIVE`. Returns `false` for unknown hashes or any non-active status.

```
(is-authentic (serial-hash (buff 32)))
```

---

#### `get-owner`

Returns `(some principal)` representing the current owner, or `none` if the product does not exist.

```
(get-owner (serial-hash (buff 32)))
```

---

#### `get-status-label`

Returns a human-readable status string: `"active"`, `"stolen"`, `"recalled"`, or `"destroyed"`. Returns `ERR-NOT-FOUND` if the product does not exist.

```
(get-status-label (serial-hash (buff 32)))
```

---

#### `get-verification-entry`

Returns a single verification log entry by product and log index.

```
(get-verification-entry (serial-hash (buff 32)) (log-index uint))
```

---

#### `get-verification-total`

Returns the total number of verification events recorded for a product.

```
(get-verification-total (serial-hash (buff 32)))
```

---

#### `get-theft-report`

Returns a single theft report entry by product and report index.

```
(get-theft-report (serial-hash (buff 32)) (report-index uint))
```

---

#### `get-theft-report-total`

Returns the total number of theft reports filed for a product.

```
(get-theft-report-total (serial-hash (buff 32)))
```

---

#### `get-pending-transfer`

Returns the pending transfer record for a product, or `none` if no transfer is in progress.

```
(get-pending-transfer (serial-hash (buff 32)))
```

---

#### `get-brand`

Returns the full brand record for a given brand ID.

```
(get-brand (brand-id uint))
```

---

#### `get-brand-id-by-owner`

Returns the brand ID associated with a given owner address.

```
(get-brand-id-by-owner (owner principal))
```

---

#### `get-verifier`

Returns the verifier record for a given address.

```
(get-verifier (address principal))
```

---

#### `get-total-products`

Returns the global count of all registered products.

```
(get-total-products)
```

---

#### `get-total-brands`

Returns the global count of all registered brands.

```
(get-total-brands)
```

---

#### `is-verifier-active`

Returns `true` if the given address is a registered and currently active verifier.

```
(is-verifier-active (address principal))
```

---

## Installation

### Prerequisites

- [Node.js](https://nodejs.org/) v18 or later
- [Clarinet](https://github.com/hirosystems/clarinet) v2 or later

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via cargo
cargo install clarinet
```

### Clone the Repository

```bash
git clone https://github.com/your-org/luxe.git
cd luxe
```

### Initialize the Clarinet Project

If starting from scratch, initialize a new Clarinet project and add the contract:

```bash
clarinet new luxe
cd luxe
clarinet contract new luxe
```

Copy the contract source into `contracts/luxe.clar`.

### Verify the Project

```bash
clarinet check
```

A clean output with no errors confirms the contract parses and type-checks correctly.

---

## Running Tests

Tests are located in the `tests/` directory. Clarinet uses the Deno test runner.

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/luxe_test.ts
```

To launch the interactive REPL for manual testing:

```bash
clarinet console
```

Example REPL session:

```
>> (contract-call? .luxe get-total-brands)
(ok u0)

>> (contract-call? .luxe register-brand "Maison Example" 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)
(ok u1)

>> (contract-call? .luxe get-total-brands)
(ok u1)
```

---

## Deployment

### Testnet Deployment

1. Ensure your `Clarinet.toml` is configured with the deployer account and network settings.

2. Fund your testnet wallet using the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy using the Stacks CLI or Clarinet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. Note the deployed contract address returned in the output. It will follow the format:

```
ST1DEPLOYER_ADDRESS.luxe
```

### Mainnet Deployment

1. Confirm the contract has been thoroughly tested on testnet.

2. Generate a mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Review the generated plan in `deployments/` before proceeding.

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

5. Confirm the transaction on the [Stacks Explorer](https://explorer.hiro.so/).

### Post-Deployment Setup

After deployment, the deploying address is automatically set as the `CONTRACT-OWNER`. Perform the following steps to configure the system:

1. Register the first luxury brand:

```bash
(contract-call? .luxe register-brand "Brand Name" 'BRAND_OWNER_ADDRESS)
```

2. Add authorized verifiers:

```bash
(contract-call? .luxe add-verifier 'VERIFIER_ADDRESS "Verifier Entity Name")
```

3. The brand owner can now begin registering products using `register-product`, providing the off-chain computed `serial-hash`.

---

## Security Considerations

- **Serial Hash Privacy**: Serial numbers are never stored on-chain. Only `sha256(brand-id || serial-number)` is committed. Ensure the off-chain hashing logic is consistent and uses the canonical byte encoding of `brand-id` to prevent hash collisions or mismatches.

- **Contract Owner Key**: The `CONTRACT-OWNER` constant is set to the `tx-sender` at deployment time and is immutable. Secure the deploying private key with the same care given to a multisig treasury key. Loss of this key removes the ability to register new brands and manage verifiers.

- **Two-Step Transfers**: The propose-and-accept pattern protects against accidental transfers but does not implement a timeout. A pending transfer will remain open indefinitely until accepted or cancelled. Applications built on top of Luxe should surface pending transfer age to users.

- **Stolen Product Propagation**: Marking a product stolen does not retroactively invalidate past ownership records. Downstream applications should query `get-status-label` or `is-authentic` before accepting a product as genuine.

- **Brand Deactivation**: Deactivating a brand does not alter the status of products already registered under it. Existing products remain queryable and their ownership history is preserved.

---

## License

This project is released under the MIT License. See `LICENSE` for details.