# SPDX-License-Identifier: MIT
# UUPS implementation V2: an upgradeable counter. Run behind uups_proxy.s.
#
# V2 keeps V1's storage layout (slot 0 = number) and appends slot 1 = step.
# Adds: decrement(), step(), setStep(uint256); version() now returns 2 and increment()
# adds `step` (1 while step == 0). Everything else (UUPS machinery) is unchanged:
# every implementation MUST keep upgradeToAndCall/proxiableUUID or the proxy gets stuck.
#
# UUPS rules enforced here:
#  * upgradeToAndCall is `onlyProxy` + `onlyOwner` (owner = EIP-1967 admin slot of the proxy)
#  * the new implementation must have code and answer proxiableUUID() with the EIP-1967
#    implementation slot (so you can't upgrade to something that can't be upgraded again)
#  * proxiableUUID() only answers when called directly on the implementation (notDelegated)
#  * `onlyProxy` = the EIP-1967 implementation slot of the *current storage context* is set;
#    on the bare implementation that slot is empty, so it can neither be upgraded nor owned.
#
# Errors revert with the 4-byte Solidity error selector (no arguments).
# Register use: x17..x30 survive ecalls. x19 = selector, x30 = link, x28 = saved link.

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

    _start:   # initcode entry: jump over the runtime code to the init routine at the end of the image
    jal x0, _init

runtime_code_start:
# --- dispatcher: selector = first 4 bytes of calldata ---
    addi x1, zero, 0
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    add x19, x2, zero
# number
    addi x3, zero, 1052
    slli x3, x3, 11
    addi x3, x3, 125
    slli x3, x3, 10
    addi x3, x3, 394
    beq x19, x3, _h_number
# increment
    addi x3, zero, 1668
    slli x3, x3, 11
    addi x3, x3, 1912
    slli x3, x3, 10
    addi x3, x3, 138
    beq x19, x3, _h_increment
# owner
    addi x3, zero, 1133
    slli x3, x3, 11
    addi x3, x3, 370
    slli x3, x3, 10
    addi x3, x3, 859
    beq x19, x3, _h_owner
# transferOwnership
    addi x3, zero, 1943
    slli x3, x3, 11
    addi x3, x3, 1912
    slli x3, x3, 10
    addi x3, x3, 907
    beq x19, x3, _h_transfer
# upgradeToAndCall
    addi x3, zero, 632
    slli x3, x3, 11
    addi x3, x3, 1980
    slli x3, x3, 10
    addi x3, x3, 646
    beq x19, x3, _h_upgrade
# proxiableUUID
    addi x3, zero, 662
    slli x3, x3, 11
    addi x3, x3, 1124
    slli x3, x3, 10
    addi x3, x3, 45
    beq x19, x3, _h_uuid
# version
    addi x3, zero, 679
    slli x3, x3, 11
    addi x3, x3, 1875
    slli x3, x3, 10
    addi x3, x3, 336
    beq x19, x3, _h_version
# decrement
    addi x3, zero, 349
    slli x3, x3, 11
    addi x3, x3, 947
    slli x3, x3, 10
    addi x3, x3, 695
    beq x19, x3, _h_decrement
# setStep
    addi x3, zero, 1990
    slli x3, x3, 11
    addi x3, x3, 1839
    slli x3, x3, 10
    addi x3, x3, 475
    beq x19, x3, _h_set_step
# step
    addi x3, zero, 1810
    slli x3, x3, 11
    addi x3, x3, 2040
    slli x3, x3, 10
    addi x3, x3, 373
    beq x19, x3, _h_step
    jal x0, _revert_empty

_h_number:
    jal x30, _slot_0
    addi x31, zero, ECALL_SLOAD
    ecall
    jal x0, _ret_word

_h_version:
    addi x9, zero, 0
    addi x10, zero, 0
    addi x11, zero, 0
    addi x12, zero, 0
    addi x13, zero, 0
    addi x14, zero, 0
    addi x15, zero, 0
    addi x16, zero, 2
    jal x0, _ret_word

_h_owner:
    jal x30, _slot_admin
    addi x31, zero, ECALL_SLOAD
    ecall
    jal x0, _ret_word

_h_increment:
# step -> x17..x24 (1 if unset)
    jal x30, _slot_1
    addi x31, zero, ECALL_SLOAD
    ecall
    add x17, x9, zero
    add x18, x10, zero
    add x19, x11, zero
    add x20, x12, zero
    add x21, x13, zero
    add x22, x14, zero
    add x23, x15, zero
    add x24, x16, zero
    or x3, x17, x18
    or x3, x3, x19
    or x3, x3, x20
    or x3, x3, x21
    or x3, x3, x22
    or x3, x3, x23
    or x3, x3, x24
    bne x3, zero, _inc_have_step
    addi x24, zero, 1
_inc_have_step:
    jal x30, _slot_0
    addi x31, zero, ECALL_SLOAD
    ecall
# number += step (256-bit add with carry), x25 = carry
    addi x25, zero, 0
    add x26, x16, x24
    sltu x27, x26, x16
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x16, x26, zero
    add x26, x15, x23
    sltu x27, x26, x15
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x15, x26, zero
    add x26, x14, x22
    sltu x27, x26, x14
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x14, x26, zero
    add x26, x13, x21
    sltu x27, x26, x13
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x13, x26, zero
    add x26, x12, x20
    sltu x27, x26, x12
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x12, x26, zero
    add x26, x11, x19
    sltu x27, x26, x11
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x11, x26, zero
    add x26, x10, x18
    sltu x27, x26, x10
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x10, x26, zero
    add x26, x9, x17
    sltu x27, x26, x9
    add x26, x26, x25
    sltu x28, x26, x25
    or x25, x27, x28
    add x9, x26, zero
    addi x31, zero, ECALL_SSTORE
    ecall
    jal x0, _return_empty

_h_decrement:
    jal x30, _slot_0
    addi x31, zero, ECALL_SLOAD
    ecall
# number -= 1; revert on underflow
    bne x16, zero, _dec_16
    addi x16, zero, -1
    bne x15, zero, _dec_15
    addi x15, zero, -1
    bne x14, zero, _dec_14
    addi x14, zero, -1
    bne x13, zero, _dec_13
    addi x13, zero, -1
    bne x12, zero, _dec_12
    addi x12, zero, -1
    bne x11, zero, _dec_11
    addi x11, zero, -1
    bne x10, zero, _dec_10
    addi x10, zero, -1
    bne x9, zero, _dec_9
    addi x9, zero, -1
    jal x0, _revert_empty
_dec_16:
    addi x16, x16, -1
    jal x0, _dec_store
_dec_15:
    addi x15, x15, -1
    jal x0, _dec_store
_dec_14:
    addi x14, x14, -1
    jal x0, _dec_store
_dec_13:
    addi x13, x13, -1
    jal x0, _dec_store
_dec_12:
    addi x12, x12, -1
    jal x0, _dec_store
_dec_11:
    addi x11, x11, -1
    jal x0, _dec_store
_dec_10:
    addi x10, x10, -1
    jal x0, _dec_store
_dec_9:
    addi x9, x9, -1
    jal x0, _dec_store
_dec_store:
    addi x31, zero, ECALL_SSTORE
    ecall
    jal x0, _return_empty

_h_step:
    jal x30, _slot_1
    addi x31, zero, ECALL_SLOAD
    ecall
    jal x0, _ret_word

    _h_set_step:   # onlyOwner
    jal x30, _only_owner
    addi x1, zero, 4
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    add x16, x9, zero
    add x15, x8, zero
    add x14, x7, zero
    add x13, x6, zero
    add x12, x5, zero
    add x11, x4, zero
    add x10, x3, zero
    add x9, x2, zero
    jal x30, _slot_1
    addi x31, zero, ECALL_SSTORE
    ecall
    jal x0, _return_empty

    _h_transfer:   # transferOwnership(address) -- onlyOwner, new owner != 0
    jal x30, _only_owner
    addi x1, zero, 4
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    or x3, x5, x6
    or x3, x3, x7
    or x3, x3, x8
    or x3, x3, x9
    beq x3, zero, _err_invalid_owner
    add x17, x5, zero
    add x18, x6, zero
    add x19, x7, zero
    add x20, x8, zero
    add x21, x9, zero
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
    jal x0, _return_empty

    _h_uuid:   # proxiableUUID() -- notDelegated
    jal x30, _slot_impl
    addi x31, zero, ECALL_SLOAD
    ecall
    or x17, x12, x13
    or x17, x17, x14
    or x17, x17, x15
    or x17, x17, x16
    bne x17, zero, _err_call_context
    add x9, x1, zero
    add x10, x2, zero
    add x11, x3, zero
    add x12, x4, zero
    add x13, x5, zero
    add x14, x6, zero
    add x15, x7, zero
    add x16, x8, zero
    jal x0, _ret_word

# --------------------------------------------------------------
# upgradeToAndCall(address newImplementation, bytes data)
# --------------------------------------------------------------
_h_upgrade:
    jal x30, _only_proxy
    jal x30, _only_owner
# newImplementation = x17..x21
    addi x1, zero, 4
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    add x17, x5, zero
    add x18, x6, zero
    add x19, x7, zero
    add x20, x8, zero
    add x21, x9, zero
# x27 = start of `data`, x26 = data.length (standard ABI: head offset at calldata[36])
    addi x1, zero, 36
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    addi x27, x9, 4
    add x1, x27, zero
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    add x26, x9, zero
    addi x27, x27, 32
# require(newImplementation.code.length != 0)
    add x1, x17, zero
    add x2, x18, zero
    add x3, x19, zero
    add x4, x20, zero
    add x5, x21, zero
    addi x31, zero, ECALL_EXTCODESIZE
    ecall
    beq x6, zero, _err_invalid_impl
# require(newImplementation.proxiableUUID() == IMPLEMENTATION_SLOT)  -- upgrade-safety check
    addi x4, zero, 16
    slli x4, x4, 10
    addi x4, x4, 256
    addi x3, zero, 662
    slli x3, x3, 11
    addi x3, x3, 1124
    slli x3, x3, 10
    addi x3, x3, 45
    sw x3, 0(x4)
    add x9, x17, zero
    add x10, x18, zero
    add x11, x19, zero
    add x12, x20, zero
    add x13, x21, zero
    addi x22, zero, 16
    slli x22, x22, 10
    addi x22, x22, 256
    addi x23, zero, 4
    addi x24, zero, 16
    slli x24, x24, 10
    addi x24, x24, 512
    addi x25, zero, 32
    addi x31, zero, ECALL_STATICCALL
    ecall
    jal x30, _slot_impl
    addi x22, zero, 16
    slli x22, x22, 10
    addi x22, x22, 512
    lw x9, 0(x22)
    lw x10, 4(x22)
    lw x11, 8(x22)
    lw x12, 12(x22)
    lw x13, 16(x22)
    lw x14, 20(x22)
    lw x15, 24(x22)
    lw x16, 28(x22)
    bne x9, x1, _err_bad_uuid
    bne x10, x2, _err_bad_uuid
    bne x11, x3, _err_bad_uuid
    bne x12, x4, _err_bad_uuid
    bne x13, x5, _err_bad_uuid
    bne x14, x6, _err_bad_uuid
    bne x15, x7, _err_bad_uuid
    bne x16, x8, _err_bad_uuid
# sstore(IMPLEMENTATION_SLOT, newImplementation)
    jal x30, _slot_impl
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
# emit Upgraded(newImplementation)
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
    add x14, x17, zero
    add x15, x18, zero
    add x16, x19, zero
    add x17, x20, zero
    add x18, x21, zero
    addi x31, zero, ECALL_LOG2
    ecall
# if data.length == 0 we are done
    beq x26, zero, _return_empty
# delegatecall(newImplementation, data): runs e.g. a migration in the proxy's storage
    addi x1, zero, 32
    slli x1, x1, 10
    add x2, x27, zero
    add x3, x26, zero
    addi x31, zero, ECALL_CALLDATACOPY
    ecall
    addi x1, zero, 4
    addi x31, zero, ECALL_CALLDATALOAD
    ecall
    add x13, x9, zero
    add x12, x8, zero
    add x11, x7, zero
    add x10, x6, zero
    add x9, x5, zero
    addi x22, zero, 32
    slli x22, x22, 10
    add x23, x26, zero
    addi x24, zero, 0
    addi x25, zero, 0
    addi x31, zero, ECALL_DELEGATECALL
    ecall
    bne x1, zero, _return_empty
# the migration reverted: bubble its revert data up (FailedCall() if there is none)
    addi x31, zero, ECALL_RETURNDATASIZE
    ecall
    beq x1, zero, _err_failed_call
    add x26, x1, zero
    addi x1, zero, 32
    slli x1, x1, 10
    addi x2, zero, 0
    add x3, x26, zero
    addi x31, zero, ECALL_RETURNDATACOPY
    ecall
    addi x1, zero, 32
    slli x1, x1, 10
    add x2, x26, zero
    addi x31, zero, ECALL_REVERT
    ecall

# ==============================================================
# subroutines (called with `jal x30, name`)
# ==============================================================
    _only_proxy:   # revert unless running behind a proxy (EIP-1967 implementation slot set in this storage)
    add x28, x30, zero
    jal x30, _slot_impl
    addi x31, zero, ECALL_SLOAD
    ecall
    or x3, x12, x13
    or x3, x3, x14
    or x3, x3, x15
    or x3, x3, x16
    beq x3, zero, _err_call_context
    jalr x0, x28, 0

    _only_owner:   # revert unless msg.sender == sload(ADMIN_SLOT)
    add x28, x30, zero
    addi x31, zero, ECALL_CALLER
    ecall
    add x17, x1, zero
    add x18, x2, zero
    add x19, x3, zero
    add x20, x4, zero
    add x21, x5, zero
    jal x30, _slot_admin
    addi x31, zero, ECALL_SLOAD
    ecall
    bne x12, x17, _err_unauthorized
    bne x13, x18, _err_unauthorized
    bne x14, x19, _err_unauthorized
    bne x15, x20, _err_unauthorized
    bne x16, x21, _err_unauthorized
    jalr x0, x28, 0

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
# x1..x8 = EIP-1967 admin slot (owner)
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
# x1..x8 = storage slot 0 (number)
_slot_0:
    addi x1, zero, 0
    addi x2, zero, 0
    addi x3, zero, 0
    addi x4, zero, 0
    addi x5, zero, 0
    addi x6, zero, 0
    addi x7, zero, 0
    addi x8, zero, 0
    jalr x0, x30, 0
# x1..x8 = storage slot 1 (step)
_slot_1:
    addi x1, zero, 0
    addi x2, zero, 0
    addi x3, zero, 0
    addi x4, zero, 0
    addi x5, zero, 0
    addi x6, zero, 0
    addi x7, zero, 0
    addi x8, zero, 1
    jalr x0, x30, 0

    _ret_word:   # return x9..x16 as one 32-byte word
    addi x4, zero, 16
    slli x4, x4, 10
    sw x9, 0(x4)
    sw x10, 4(x4)
    sw x11, 8(x4)
    sw x12, 12(x4)
    sw x13, 16(x4)
    sw x14, 20(x4)
    sw x15, 24(x4)
    sw x16, 28(x4)
    add x1, x4, zero
    addi x2, zero, 32
    addi x31, zero, ECALL_RETURN
    ecall
_return_empty:
    addi x1, zero, 0
    addi x2, zero, 0
    addi x31, zero, ECALL_RETURN
    ecall
_revert_empty:
    addi x1, zero, 0
    addi x2, zero, 0
    addi x31, zero, ECALL_REVERT
    ecall
    _revert_with_x3:   # revert with the 4-byte error selector in x3
    addi x4, zero, 16
    slli x4, x4, 10
    sw x3, 0(x4)
    add x1, x4, zero
    addi x2, zero, 4
    addi x31, zero, ECALL_REVERT
    ecall
    _err_unauthorized:   # 0x118cdaa7
    addi x3, zero, 140
    slli x3, x3, 11
    addi x3, x3, 822
    slli x3, x3, 10
    addi x3, x3, 679
    jal x0, _revert_with_x3
    _err_invalid_owner:   # 0x1e4fbdf7
    addi x3, zero, 242
    slli x3, x3, 11
    addi x3, x3, 1007
    slli x3, x3, 10
    addi x3, x3, 503
    jal x0, _revert_with_x3
    _err_call_context:   # 0xe07c8dba
    addi x3, zero, 1795
    slli x3, x3, 11
    addi x3, x3, 1827
    slli x3, x3, 10
    addi x3, x3, 442
    jal x0, _revert_with_x3
    _err_bad_uuid:   # 0xaa1d49a4
    addi x3, zero, 1360
    slli x3, x3, 11
    addi x3, x3, 1874
    slli x3, x3, 10
    addi x3, x3, 420
    jal x0, _revert_with_x3
    _err_invalid_impl:   # 0x4c9c8ce3
    addi x3, zero, 612
    slli x3, x3, 11
    addi x3, x3, 1827
    slli x3, x3, 10
    addi x3, x3, 227
    jal x0, _revert_with_x3
    _err_failed_call:   # 0xd6bda275
    addi x3, zero, 1717
    slli x3, x3, 11
    addi x3, x3, 1896
    slli x3, x3, 10
    addi x3, x3, 629
    jal x0, _revert_with_x3

runtime_code_end:
    _init:   # no state to set up: return the runtime code [runtime_code_start, runtime_code_end)
    auipc x6, 0                  # x6 = pc of this instruction = runtime_code_end (full 32-bit precision)
    addi x5, zero, runtime_code_start
    sub x2, x6, x5
    add x1, x5, zero
    addi x31, zero, ECALL_RETURN
    ecall

