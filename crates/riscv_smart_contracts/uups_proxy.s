# SPDX-License-Identifier: MIT
# UUPS (ERC-1822) / ERC-1967 proxy in RISC-V RV32IM assembly.
#
# The proxy is deliberately tiny: it stores the implementation address in the EIP-1967
# implementation slot and forwards every call to it with DELEGATECALL. All upgrade logic
# lives in the implementation (see uups_counter_v1.s), which is what makes it UUPS.
#
# Deployment: initcode = assemble(this file) ++ <implementation address, 20 bytes>.
# The init code reads the appended address (like a Solidity constructor argument), checks
# that it has code, stores it in the EIP-1967 implementation slot, stores the deployer in
# the EIP-1967 admin slot (used by the implementation as `owner`), emits Upgraded(address)
# and returns the runtime code.
#
# Storage layout (EIP-1967):
#   0x360894a1...382bbc  implementation address
#   0xb5312768...5d6103  admin / owner address
#
# Register use: x17..x30 are never touched by ecalls; x30 is the link register.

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

    .text

# ==============================================================
# INITCODE (runs once, in the context of the new proxy)
# ==============================================================
_start:
# stash the deployer (msg.sender of the creation) in x17..x21
    addi x31, zero, ECALL_CALLER
    ecall
    add x17, x1, zero
    add x18, x2, zero
    add x19, x3, zero
    add x20, x4, zero
    add x21, x5, zero
# load the constructor argument (implementation address) from the end of the code image into x23..x27
    addi x22, zero, ctor_args
    lw x23, 0(x22)
    lw x24, 4(x22)
    lw x25, 8(x22)
    lw x26, 12(x22)
    lw x27, 16(x22)
# require(implementation.code.length != 0)
    add x1, x23, zero
    add x2, x24, zero
    add x3, x25, zero
    add x4, x26, zero
    add x5, x27, zero
    addi x31, zero, ECALL_EXTCODESIZE
    ecall
    beq x6, zero, _init_revert
# sstore(IMPLEMENTATION_SLOT, implementation)
    jal x30, _slot_impl
    addi x9, zero, 0
    addi x10, zero, 0
    addi x11, zero, 0
    add x12, x23, zero
    add x13, x24, zero
    add x14, x25, zero
    add x15, x26, zero
    add x16, x27, zero
    addi x31, zero, ECALL_SSTORE
    ecall
# sstore(ADMIN_SLOT, deployer)
    jal x30, _slot_admin
    addi x9, zero, 0
    addi x10, zero, 0
    addi x11, zero, 0
    add x12, x17, zero
    add x13, x18, zero
    add x14, x19, zero
    add x15, x20, zero
    add x16, x21, zero
    addi x31, zero, ECALL_SSTORE
    ecall
# emit Upgraded(address indexed implementation)
    addi x1, zero, 0
    addi x2, zero, 0
    addi x3, zero, 1507
    slli x3, x3, 11
    addi x3, x3, 1845
    slli x3, x3, 10
    addi x3, x3, 858
    addi x4, zero, 263
    slli x4, x4, 11
    addi x4, x4, 905
    slli x4, x4, 10
    addi x4, x4, 1021
    addi x5, zero, 1238
    slli x5, x5, 11
    addi x5, x5, 1966
    slli x5, x5, 10
    addi x5, x5, 691
    addi x6, zero, 258
    slli x6, x6, 11
    addi x6, x6, 125
    slli x6, x6, 10
    addi x6, x6, 853
    addi x7, zero, 266
    slli x7, x7, 11
    addi x7, x7, 879
    slli x7, x7, 10
    addi x7, x7, 107
    addi x8, zero, 2045
    slli x8, x8, 11
    addi x8, x8, 579
    slli x8, x8, 10
    addi x8, x8, 192
    addi x9, zero, 274
    slli x9, x9, 11
    addi x9, x9, 1742
    slli x9, x9, 10
    addi x9, x9, 474
    addi x10, zero, 370
    slli x10, x10, 11
    addi x10, x10, 1803
    slli x10, x10, 10
    addi x10, x10, 315
    addi x11, zero, 0
    addi x12, zero, 0
    addi x13, zero, 0
    add x14, x23, zero
    add x15, x24, zero
    add x16, x25, zero
    add x17, x26, zero
    add x18, x27, zero
    addi x31, zero, ECALL_LOG2
    ecall
# return the runtime code
    addi x5, zero, runtime_code_start
    addi x6, zero, runtime_code_end
    sub x2, x6, x5
    add x1, x5, zero
    addi x31, zero, ECALL_RETURN
    ecall

_init_revert:
    addi x1, zero, 0
    addi x2, zero, 0
    addi x31, zero, ECALL_REVERT
    ecall
# x1..x8 = EIP-1967 admin slot
_slot_admin:
    addi x1, zero, 1449
    slli x1, x1, 11
    addi x1, x1, 1097
    slli x1, x1, 10
    addi x1, x1, 872
    addi x2, zero, 594
    slli x2, x2, 11
    addi x2, x2, 1442
    slli x2, x2, 10
    addi x2, x2, 817
    addi x3, zero, 925
    slli x3, x3, 11
    addi x3, x3, 900
    slli x3, x3, 10
    addi x3, x3, 953
    addi x4, zero, 1989
    slli x4, x4, 11
    addi x4, x4, 384
    slli x4, x4, 10
    addi x4, x4, 366
    addi x5, zero, 289
    slli x5, x5, 11
    addi x5, x5, 1944
    slli x5, x5, 10
    addi x5, x5, 950
    addi x6, zero, 1863
    slli x6, x6, 11
    addi x6, x6, 900
    slli x6, x6, 10
    addi x6, x6, 376
    addi x7, zero, 1717
    slli x7, x7, 11
    addi x7, x7, 453
    slli x7, x7, 10
    addi x7, x7, 901
    addi x8, zero, 90
    slli x8, x8, 11
    addi x8, x8, 1880
    slli x8, x8, 10
    addi x8, x8, 259
    jalr x0, x30, 0

# ==============================================================
# RUNTIME CODE: forward everything to the implementation
# ==============================================================
runtime_code_start:
# calldata -> memory[BUF..]
    addi x31, zero, ECALL_CALLDATASIZE
    ecall
    add x20, x1, zero
    addi x1, zero, 32
    slli x1, x1, 10
    addi x2, zero, 0
    add x3, x20, zero
    addi x31, zero, ECALL_CALLDATACOPY
    ecall
# implementation = sload(IMPLEMENTATION_SLOT); the address is the low 20 bytes (x12..x16)
    jal x30, _slot_impl
    addi x31, zero, ECALL_SLOAD
    ecall
    add x9, x12, zero
    add x10, x13, zero
    add x11, x14, zero
    add x12, x15, zero
    add x13, x16, zero
# success = delegatecall(implementation, calldata)
    addi x22, zero, 32
    slli x22, x22, 10
    add x23, x20, zero
    addi x24, zero, 0
    addi x25, zero, 0
    addi x31, zero, ECALL_DELEGATECALL
    ecall
    add x21, x1, zero
# copy the output back and return / revert with it
    addi x31, zero, ECALL_RETURNDATASIZE
    ecall
    add x20, x1, zero
    addi x1, zero, 32
    slli x1, x1, 10
    addi x2, zero, 0
    add x3, x20, zero
    addi x31, zero, ECALL_RETURNDATACOPY
    ecall
    addi x1, zero, 32
    slli x1, x1, 10
    add x2, x20, zero
    beq x21, zero, _proxy_revert
    addi x31, zero, ECALL_RETURN
    ecall
_proxy_revert:
    addi x31, zero, ECALL_REVERT
    ecall
# x1..x8 = EIP-1967 implementation slot
_slot_impl:
    addi x1, zero, 432
    slli x1, x1, 11
    addi x1, x1, 549
    slli x1, x1, 10
    addi x1, x1, 161
    addi x2, zero, 477
    slli x2, x2, 11
    addi x2, x2, 104
    slli x2, x2, 10
    addi x2, x2, 801
    addi x3, zero, 51
    slli x3, x3, 11
    addi x3, x3, 498
    slli x3, x3, 10
    addi x3, x3, 40
    addi x4, zero, 585
    slli x4, x4, 11
    addi x4, x4, 878
    slli x4, x4, 10
    addi x4, x4, 397
    addi x5, zero, 1617
    slli x5, x5, 11
    addi x5, x5, 1928
    slli x5, x5, 10
    addi x5, x5, 118
    addi x6, zero, 1633
    slli x6, x6, 11
    addi x6, x6, 1485
    slli x6, x6, 10
    addi x6, x6, 425
    addi x7, zero, 261
    slli x7, x7, 11
    addi x7, x7, 242
    slli x7, x7, 10
    addi x7, x7, 592
    addi x8, zero, 745
    slli x8, x8, 11
    addi x8, x8, 1546
    slli x8, x8, 10
    addi x8, x8, 956
    jalr x0, x30, 0

runtime_code_end:
    ctor_args:   # <implementation address> is appended here by the deployer

