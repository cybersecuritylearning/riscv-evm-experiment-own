import sys
import os
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..') + '/'

def li(r, v):
    v &= 0xFFFFFFFF
    if v < 2048: return [f"addi {r}, zero, {v}"]
    top, mid, low = v >> 21, (v >> 10) & 0x7FF, v & 0x3FF
    out = []
    if top: out += [f"addi {r}, zero, {top}", f"slli {r}, {r}, 11", f"addi {r}, {r}, {mid}"]
    else:   out += [f"addi {r}, zero, {mid}"]
    out.append(f"slli {r}, {r}, 10")
    if low: out.append(f"addi {r}, {r}, {low}")
    return out

def limbs(h):
    h = h[2:] if h.startswith('0x') else h
    h = h.rjust(64, '0')
    return [int(h[i*8:(i+1)*8], 16) for i in range(8)]

IMPL_SLOT  = '0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc'
ADMIN_SLOT = '0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103'
UPGRADED   = '0xbc7cd75a20ee27fd9adebab32041f755214dbc6bffa90cc0225b39da2e5c2d3b'
SEL = dict(number=0x8381f58a, increment=0xd09de08a, owner=0x8da5cb5b, transferOwnership=0xf2fde38b,
           upgradeToAndCall=0x4f1ef286, proxiableUUID=0x52d1902d, version=0x54fd4d50,
           decrement=0x2baeceb7, setStep=0xf8dcbddb, step=0xe25fe175)
ERR = dict(unauthorized=0x118cdaa7, invalid_owner=0x1e4fbdf7, call_context=0xe07c8dba,
           bad_uuid=0xaa1d49a4, invalid_impl=0x4c9c8ce3, failed_call=0xd6bda275)

SCRATCH = 0x4000   # 32-byte return words / error selectors
ARGBUF  = 0x4100   # staticcall args
RETBUF  = 0x4200   # staticcall return data
BUF     = 0x8000   # calldata / returndata forwarding buffer

ECALLS = """\
.equ ECALL_CALLER, 0x33         # |-> caller address in x1..x5
.equ ECALL_CALLDATALOAD, 0x35   # [x1 = offset] -> 32 bytes in x2..x9 (big-endian limbs)
.equ ECALL_CALLDATASIZE, 0x36   # |-> x1 = size
.equ ECALL_CALLDATACOPY, 0x37   # [x1 = dest, x2 = offset, x3 = size]
.equ ECALL_EXTCODESIZE, 0x3B    # [x1..x5 = address] -> x6 = size
.equ ECALL_RETURNDATASIZE, 0x3D # |-> x1 = size of the last delegatecall output
.equ ECALL_RETURNDATACOPY, 0x3E # [x1 = dest, x2 = offset, x3 = size]
.equ ECALL_LOG2, 0xA2           # [x1 = offset, x2 = size, x3..x10 = topic1, x11..x18 = topic2]
.equ ECALL_RETURN, 0xF3         # [x1 = offset, x2 = size]
.equ ECALL_DELEGATECALL, 0xF4   # [x9..x13 = address, x22 = args off, x23 = args size, x24/x25 = ret off/size] -> x1 = success
.equ ECALL_STATICCALL, 0xFA     # [x9..x13 = address, x22 = args off, x23 = args size, x24/x25 = ret off/size]
.equ ECALL_REVERT, 0xFD         # [x1 = offset, x2 = size]
.equ ECALL_SLOAD, 0x54          # [x1..x8 = slot] -> x9..x16 = value
.equ ECALL_SSTORE, 0x55         # [x1..x8 = slot, x9..x16 = value]
"""

def ec(name): return [f"addi x31, zero, ECALL_{name}", "ecall"]
def zero(*rs): return [f"addi x{r}, zero, 0" for r in rs]
def mov(dst, src): return [f"add x{dst}, x{src}, zero"]
def lbl(n): return [f"{n}:"]
def slot_routine(name, hexslot, comment):
    out = [f"# {comment}", f"{name}:"]
    for i, l in enumerate(limbs(hexslot)):
        out += li(f"x{i+1}", l)
    out.append("jalr x0, x30, 0")
    return out

def emit(lines): return "\n".join(("" if l.startswith(("#", ".equ")) or l.endswith(":") else "    ") + l if l else "" for l in lines) + "\n"

# ----------------------------------------------------------------------------------------------
# PROXY
# ----------------------------------------------------------------------------------------------
def proxy():
    L = []
    L += ["# SPDX-License-Identifier: MIT",
          "# UUPS (ERC-1822) / ERC-1967 proxy in RISC-V RV32IM assembly.",
          "#",
          "# The proxy is deliberately tiny: it stores the implementation address in the EIP-1967",
          "# implementation slot and forwards every call to it with DELEGATECALL. All upgrade logic",
          "# lives in the implementation (see uups_counter_v1.s), which is what makes it UUPS.",
          "#",
          "# Deployment: initcode = assemble(this file) ++ <implementation address, 20 bytes>.",
          "# The init code reads the appended address (like a Solidity constructor argument), checks",
          "# that it has code, stores it in the EIP-1967 implementation slot, stores the deployer in",
          "# the EIP-1967 admin slot (used by the implementation as `owner`), emits Upgraded(address)",
          "# and returns the runtime code.",
          "#",
          "# Storage layout (EIP-1967):",
          "#   0x360894a1...382bbc  implementation address",
          "#   0xb5312768...5d6103  admin / owner address",
          "#",
          "# Register use: x17..x30 are never touched by ecalls; x30 is the link register.",
          ""]
    L += ECALLS.splitlines()
    L += ["", ".text", "",
          "# ==============================================================",
          "# INITCODE (runs once, in the context of the new proxy)",
          "# ==============================================================",
          "_start:",
          "# stash the deployer (msg.sender of the creation) in x17..x21"]
    L += ec("CALLER") + [f"add x{17+i}, x{1+i}, zero" for i in range(5)]
    L += ["# load the constructor argument (implementation address) from the end of the code image into x23..x27",
          "addi x22, zero, ctor_args"]
    L += [f"lw x{23+i}, {4*i}(x22)" for i in range(5)]
    L += ["# require(implementation.code.length != 0)"]
    L += [f"add x{1+i}, x{23+i}, zero" for i in range(5)] + ec("EXTCODESIZE") + ["beq x6, zero, _init_revert"]
    L += ["# sstore(IMPLEMENTATION_SLOT, implementation)", "jal x30, _slot_impl"]
    L += zero(9, 10, 11) + [f"add x{12+i}, x{23+i}, zero" for i in range(5)] + ec("SSTORE")
    L += ["# sstore(ADMIN_SLOT, deployer)", "jal x30, _slot_admin"]
    L += zero(9, 10, 11) + [f"add x{12+i}, x{17+i}, zero" for i in range(5)] + ec("SSTORE")
    L += ["# emit Upgraded(address indexed implementation)"]
    L += zero(1, 2)
    for i, l in enumerate(limbs(UPGRADED)): L += li(f"x{3+i}", l)
    L += zero(11, 12, 13) + [f"add x{14+i}, x{23+i}, zero" for i in range(5)] + ec("LOG2")
    L += ["# return the runtime code", "addi x5, zero, runtime_code_start", "addi x6, zero, runtime_code_end",
          "sub x2, x6, x5", "add x1, x5, zero"] + ec("RETURN")
    L += ["", "_init_revert:"] + zero(1, 2) + ec("REVERT")
    L += slot_routine("_slot_admin", ADMIN_SLOT, "x1..x8 = EIP-1967 admin slot")
    L += ["",
          "# ==============================================================",
          "# RUNTIME CODE: forward everything to the implementation",
          "# ==============================================================",
          "runtime_code_start:",
          "# calldata -> memory[BUF..]"]
    L += ec("CALLDATASIZE") + mov(20, 1) + li("x1", BUF) + ["addi x2, zero, 0"] + mov(3, 20) + ec("CALLDATACOPY")
    L += ["# implementation = sload(IMPLEMENTATION_SLOT); the address is the low 20 bytes (x12..x16)",
          "jal x30, _slot_impl"] + ec("SLOAD")
    L += [f"add x{9+i}, x{12+i}, zero" for i in range(5)]
    L += ["# success = delegatecall(implementation, calldata)"]
    L += li("x22", BUF) + mov(23, 20) + zero(24, 25) + ec("DELEGATECALL") + mov(21, 1)
    L += ["# copy the output back and return / revert with it"]
    L += ec("RETURNDATASIZE") + mov(20, 1) + li("x1", BUF) + ["addi x2, zero, 0"] + mov(3, 20) + ec("RETURNDATACOPY")
    L += li("x1", BUF) + mov(2, 20) + ["beq x21, zero, _proxy_revert"] + ec("RETURN")
    L += ["_proxy_revert:"] + ec("REVERT")
    L += slot_routine("_slot_impl", IMPL_SLOT, "x1..x8 = EIP-1967 implementation slot")
    L += ["", "runtime_code_end:", "ctor_args:   # <implementation address> is appended here by the deployer", ""]
    open(OUT + 'uups_proxy.s', 'w').write(emit(L))

# ----------------------------------------------------------------------------------------------
# IMPLEMENTATIONS
# ----------------------------------------------------------------------------------------------
def impl(version):
    v2 = version == 2
    L = ["# SPDX-License-Identifier: MIT",
         f"# UUPS implementation V{version}: an upgradeable counter. Run behind uups_proxy.s.",
         "#"]
    if not v2:
        L += ["# ABI (real Solidity selectors, 32-byte big-endian words, so ethers/cast encode it as usual):",
              "#   number() -> uint256               increment()",
              "#   owner() -> address                transferOwnership(address)",
              "#   upgradeToAndCall(address,bytes)   proxiableUUID() -> bytes32",
              "#   version() -> uint256"]
    else:
        L += ["# V2 keeps V1's storage layout (slot 0 = number) and appends slot 1 = step.",
              "# Adds: decrement(), step(), setStep(uint256); version() now returns 2 and increment()",
              "# adds `step` (1 while step == 0). Everything else (UUPS machinery) is unchanged:",
              "# every implementation MUST keep upgradeToAndCall/proxiableUUID or the proxy gets stuck."]
    L += ["#",
          "# UUPS rules enforced here:",
          "#  * upgradeToAndCall is `onlyProxy` + `onlyOwner` (owner = EIP-1967 admin slot of the proxy)",
          "#  * the new implementation must have code and answer proxiableUUID() with the EIP-1967",
          "#    implementation slot (so you can't upgrade to something that can't be upgraded again)",
          "#  * proxiableUUID() only answers when called directly on the implementation (notDelegated)",
          "#  * `onlyProxy` = the EIP-1967 implementation slot of the *current storage context* is set;",
          "#    on the bare implementation that slot is empty, so it can neither be upgraded nor owned.",
          "#",
          "# Errors revert with the 4-byte Solidity error selector (no arguments).",
          "# Register use: x17..x30 survive ecalls. x19 = selector, x30 = link, x28 = saved link.",
          ""]
    L += ECALLS.splitlines()
    L += ["", ".text", "",
          "_start:   # initcode entry: jump over the runtime code to the init routine at the end of the image",
          "jal x0, _init"]
    L += ["", "runtime_code_start:", "# --- dispatcher: selector = first 4 bytes of calldata ---", "addi x1, zero, 0"] + ec("CALLDATALOAD") + mov(19, 2)
    table = [("number", "_h_number"), ("increment", "_h_increment"), ("owner", "_h_owner"),
             ("transferOwnership", "_h_transfer"), ("upgradeToAndCall", "_h_upgrade"),
             ("proxiableUUID", "_h_uuid"), ("version", "_h_version")]
    if v2: table += [("decrement", "_h_decrement"), ("setStep", "_h_set_step"), ("step", "_h_step")]
    for name, h in table:
        L += [f"# {name}"] + li("x3", SEL[name]) + [f"beq x19, x3, {h}"]
    L += ["jal x0, _revert_empty", ""]

    # --- handlers
    L += ["_h_number:", "jal x30, _slot_0"] + ec("SLOAD") + ["jal x0, _ret_word", ""]
    L += ["_h_version:"] + zero(9, 10, 11, 12, 13, 14, 15) + [f"addi x16, zero, {version}", "jal x0, _ret_word", ""]
    L += ["_h_owner:", "jal x30, _slot_admin"] + ec("SLOAD") + ["jal x0, _ret_word", ""]

    if not v2:
        L += ["_h_increment:", "jal x30, _slot_0"] + ec("SLOAD") + ["# number += 1 (256-bit, propagate the carry)"]
        for r in range(16, 8, -1):
            L += [f"addi x{r}, x{r}, 1", f"bne x{r}, zero, _store_number"]
        L += lbl("_store_number") + ec("SSTORE") + ["jal x0, _return_empty", ""]
    else:
        L += ["_h_increment:", "# step -> x17..x24 (1 if unset)", "jal x30, _slot_1"] + ec("SLOAD")
        L += [f"add x{17+i}, x{9+i}, zero" for i in range(8)]
        L += ["or x3, x17, x18"] + [f"or x3, x3, x{r}" for r in range(19, 25)] + ["bne x3, zero, _inc_have_step", "addi x24, zero, 1", "_inc_have_step:",
              "jal x30, _slot_0"] + ec("SLOAD") + ["# number += step (256-bit add with carry), x25 = carry", "addi x25, zero, 0"]
        for a, b in zip(range(16, 8, -1), range(24, 16, -1)):
            L += [f"add x26, x{a}, x{b}", f"sltu x27, x26, x{a}", "add x26, x26, x25", "sltu x28, x26, x25", "or x25, x27, x28", f"add x{a}, x26, zero"]
        L += ec("SSTORE") + ["jal x0, _return_empty", ""]
        L += ["_h_decrement:", "jal x30, _slot_0"] + ec("SLOAD") + ["# number -= 1; revert on underflow"]
        for r in range(16, 8, -1):
            L += [f"bne x{r}, zero, _dec_{r}", f"addi x{r}, zero, -1"]
        L += ["jal x0, _revert_empty"]
        for r in range(16, 8, -1):
            L += [f"_dec_{r}:", f"addi x{r}, x{r}, -1", "jal x0, _dec_store"]
        L += ["_dec_store:"] + ec("SSTORE") + ["jal x0, _return_empty", ""]
        L += ["_h_step:", "jal x30, _slot_1"] + ec("SLOAD") + ["jal x0, _ret_word", ""]
        L += ["_h_set_step:   # onlyOwner", "jal x30, _only_owner", "addi x1, zero, 4"] + ec("CALLDATALOAD")
        L += [f"add x{9+i}, x{2+i}, zero" for i in range(7, -1, -1)]
        L += ["jal x30, _slot_1"] + ec("SSTORE") + ["jal x0, _return_empty", ""]

    L += ["_h_transfer:   # transferOwnership(address) -- onlyOwner, new owner != 0", "jal x30, _only_owner", "addi x1, zero, 4"] + ec("CALLDATALOAD")
    L += ["or x3, x5, x6", "or x3, x3, x7", "or x3, x3, x8", "or x3, x3, x9", "beq x3, zero, _err_invalid_owner"]
    L += [f"add x{17+i}, x{5+i}, zero" for i in range(5)] + ["jal x30, _slot_admin"] + zero(9, 10, 11)
    L += [f"add x{12+i}, x{17+i}, zero" for i in range(5)] + ec("SSTORE") + ["jal x0, _return_empty", ""]

    L += ["_h_uuid:   # proxiableUUID() -- notDelegated", "jal x30, _slot_impl"] + ec("SLOAD")
    L += ["or x17, x12, x13", "or x17, x17, x14", "or x17, x17, x15", "or x17, x17, x16", "bne x17, zero, _err_call_context"]
    L += [f"add x{9+i}, x{1+i}, zero" for i in range(8)] + ["jal x0, _ret_word", ""]

    # --- upgradeToAndCall
    L += ["# --------------------------------------------------------------",
          "# upgradeToAndCall(address newImplementation, bytes data)",
          "# --------------------------------------------------------------",
          "_h_upgrade:", "jal x30, _only_proxy", "jal x30, _only_owner",
          "# newImplementation = x17..x21", "addi x1, zero, 4"] + ec("CALLDATALOAD") + [f"add x{17+i}, x{5+i}, zero" for i in range(5)]
    L += ["# x27 = start of `data`, x26 = data.length (standard ABI: head offset at calldata[36])", "addi x1, zero, 36"] + ec("CALLDATALOAD")
    L += ["addi x27, x9, 4", "add x1, x27, zero"] + ec("CALLDATALOAD") + mov(26, 9) + ["addi x27, x27, 32"]
    L += ["# require(newImplementation.code.length != 0)"] + [f"add x{1+i}, x{17+i}, zero" for i in range(5)] + ec("EXTCODESIZE") + ["beq x6, zero, _err_invalid_impl"]
    L += ["# require(newImplementation.proxiableUUID() == IMPLEMENTATION_SLOT)  -- upgrade-safety check"]
    L += li("x4", ARGBUF) + li("x3", SEL["proxiableUUID"]) + ["sw x3, 0(x4)"]
    L += [f"add x{9+i}, x{17+i}, zero" for i in range(5)] + li("x22", ARGBUF) + ["addi x23, zero, 4"] + li("x24", RETBUF) + ["addi x25, zero, 32"] + ec("STATICCALL")
    L += ["jal x30, _slot_impl"] + li("x22", RETBUF) + [f"lw x{9+i}, {4*i}(x22)" for i in range(8)]
    L += [f"bne x{9+i}, x{1+i}, _err_bad_uuid" for i in range(8)]
    L += ["# sstore(IMPLEMENTATION_SLOT, newImplementation)", "jal x30, _slot_impl"] + zero(9, 10, 11)
    L += [f"add x{12+i}, x{17+i}, zero" for i in range(5)] + ec("SSTORE")
    L += ["# emit Upgraded(newImplementation)"] + zero(1, 2)
    for i, l in enumerate(limbs(UPGRADED)): L += li(f"x{3+i}", l)
    L += zero(11, 12, 13) + [f"add x{14+i}, x{17+i}, zero" for i in range(5)] + ec("LOG2")
    L += ["# if data.length == 0 we are done", "beq x26, zero, _return_empty",
          "# delegatecall(newImplementation, data): runs e.g. a migration in the proxy's storage"]
    L += li("x1", BUF) + mov(2, 27) + mov(3, 26) + ec("CALLDATACOPY") + ["addi x1, zero, 4"] + ec("CALLDATALOAD")
    L += [f"add x{9+i}, x{5+i}, zero" for i in range(4, -1, -1)]
    L += li("x22", BUF) + mov(23, 26) + zero(24, 25) + ec("DELEGATECALL") + ["bne x1, zero, _return_empty"]
    L += ["# the migration reverted: bubble its revert data up (FailedCall() if there is none)"] + ec("RETURNDATASIZE")
    L += ["beq x1, zero, _err_failed_call"] + mov(26, 1) + li("x1", BUF) + ["addi x2, zero, 0"] + mov(3, 26) + ec("RETURNDATACOPY")
    L += li("x1", BUF) + mov(2, 26) + ec("REVERT") + [""]

    # --- subroutines
    L += ["# ==============================================================", "# subroutines (called with `jal x30, name`)", "# =============================================================="]
    L += ["_only_proxy:   # revert unless running behind a proxy (EIP-1967 implementation slot set in this storage)", "add x28, x30, zero", "jal x30, _slot_impl"] + ec("SLOAD")
    L += ["or x3, x12, x13", "or x3, x3, x14", "or x3, x3, x15", "or x3, x3, x16", "beq x3, zero, _err_call_context", "jalr x0, x28, 0", ""]
    L += ["_only_owner:   # revert unless msg.sender == sload(ADMIN_SLOT)", "add x28, x30, zero"] + ec("CALLER") + [f"add x{17+i}, x{1+i}, zero" for i in range(5)]
    L += ["jal x30, _slot_admin"] + ec("SLOAD") + [f"bne x{12+i}, x{17+i}, _err_unauthorized" for i in range(5)] + ["jalr x0, x28, 0", ""]
    L += slot_routine("_slot_impl", IMPL_SLOT, "x1..x8 = EIP-1967 implementation slot")
    L += slot_routine("_slot_admin", ADMIN_SLOT, "x1..x8 = EIP-1967 admin slot (owner)")
    L += ["# x1..x8 = storage slot 0 (number)", "_slot_0:"] + zero(1, 2, 3, 4, 5, 6, 7, 8) + ["jalr x0, x30, 0"]
    if v2: L += ["# x1..x8 = storage slot 1 (step)", "_slot_1:"] + zero(1, 2, 3, 4, 5, 6, 7) + ["addi x8, zero, 1", "jalr x0, x30, 0"]
    L += ["", "_ret_word:   # return x9..x16 as one 32-byte word"] + li("x4", SCRATCH) + [f"sw x{9+i}, {4*i}(x4)" for i in range(8)] + mov(1, 4) + ["addi x2, zero, 32"] + ec("RETURN")
    L += ["_return_empty:"] + zero(1, 2) + ec("RETURN")
    L += ["_revert_empty:"] + zero(1, 2) + ec("REVERT")
    L += ["_revert_with_x3:   # revert with the 4-byte error selector in x3"] + li("x4", SCRATCH) + ["sw x3, 0(x4)"] + mov(1, 4) + ["addi x2, zero, 4"] + ec("REVERT")
    for n, v in ERR.items():
        L += [f"_err_{n}:   # {v:#010x}"] + li("x3", v) + ["jal x0, _revert_with_x3"]
    L += ["", "runtime_code_end:",
          "_init:   # no state to set up: return the runtime code [runtime_code_start, runtime_code_end)",
          "auipc x6, 0                  # x6 = pc of this instruction = runtime_code_end (full 32-bit precision)",
          "addi x5, zero, runtime_code_start", "sub x2, x6, x5", "add x1, x5, zero"] + ec("RETURN") + [""]
    open(OUT + f'uups_counter_v{version}.s', 'w').write(emit(L))

proxy(); impl(1); impl(2)
print("ok")
