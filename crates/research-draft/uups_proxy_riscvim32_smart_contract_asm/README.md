# UUPS proxy in RISC-V assembly

An ERC-1967 / UUPS (ERC-1822) upgradeable proxy for the `riscv_evm` VM, written in RV32IM assembly
(sources in `crates/riscv_smart_contracts/`):

| File | Role |
|---|---|
| `uups_proxy.s` | The proxy. Init code stores the implementation (EIP-1967 slot) and the deployer (EIP-1967 admin slot = owner), emits `Upgraded(address)`. Runtime = `calldatacopy` + `DELEGATECALL` + bubble return/revert data. |
| `uups_counter_v1.s` | Implementation V1: `number()`, `increment()`, `owner()`, `transferOwnership(address)`, `upgradeToAndCall(address,bytes)`, `proxiableUUID()`, `version()` |
| `uups_counter_v2.s` | Implementation V2 (same storage layout, appended slot): adds `decrement()`, `step()`, `setStep(uint256)`; `version()` = 2 |
| `tools/gen_uups.py` | Generates the three `.s` files (it expands the 32-bit constants, see below) |

Selectors are the real Solidity selectors and arguments are 32-byte big-endian words.

## UUPS rules implemented
* `upgradeToAndCall` is `onlyProxy` + `onlyOwner`.
* The new implementation must have code and return the EIP-1967 implementation slot from `proxiableUUID()` (so you cannot upgrade to something that can't be upgraded again).
* `proxiableUUID()` only answers when called directly on the implementation.
* `data` (optional) is delegatecalled on the new implementation in the proxy's storage (migration); if it reverts, the upgrade reverts and its revert data is bubbled up.
* Errors revert with the 4-byte Solidity error selector (no arguments).

Deploy: `initcode = assemble(uups_proxy.s) ++ <implementation address (20 bytes)>` (the init code reads it from the end of its own image, like a constructor argument). The deployer is the owner.

## Run the tests
```
cargo test -p uups_proxy_riscvim32_smart_contract_asm -- --test-threads=1
```
`--test-threads=1` because `Vm::new()` reserves 4 G words (16 GiB of virtual memory) per VM; several in parallel can exhaust the address space on small machines.

## Changes made to the VM to make a proxy possible
All other behaviour is unchanged (the 52 original `riscv_evm` tests still pass).
* **`DELEGATECALL`** (`ecall_manager.rs`) was unusable for a proxy: calldata was built with `vec![0; n]` + push (n leading zero bytes), the callee ran in a *cloned* context so its storage writes were discarded, and there was no success flag / return data. It now runs the target in the current frame (same `address`, caller and journal), swaps/restores calldata, sets `context.return_data` (so `RETURNDATASIZE/COPY` work), copies at most `ret_size` bytes and returns success in **x1**.
* **`STATICCALL`**: same zero-prefix calldata bug fixed; no longer `finalize()`s the caller's journal (that dropped the caller's pending state; a static call has nothing to commit).
* **`REVERT`** sets `vm.exit_code = 1` (also set when the VM aborts with an error), which `DELEGATECALL` uses to detect failure.
* **`LOG2`** implemented (it was a TODO).
* **`jal`** used `pc += imm as u32 - 4`, which overflow-panics on backward jumps in debug builds; now wrapping.
* **`Vm::run`** stopped every contract after 100 instructions; now `MAX_STEPS = 100_000`.

## Things to know
* The text assembler's `lui` can only load values up to 24 bits (its range check and `encode_u` disagree), so 32-bit constants are built from `addi`/`slli`.
* Labels must not be named like mnemonics/registers (`sub`, `s1`, ...).
* The VM does not implement real revert rollback: `REVERT` drops the pending journal. The contracts are written so a revert never leaves a partial upgrade, but this is worth knowing.
* Not covered: `OwnershipTransferred` event (needs `LOG3`), payable checks (the VM does not transfer call value in `DELEGATECALL`).
