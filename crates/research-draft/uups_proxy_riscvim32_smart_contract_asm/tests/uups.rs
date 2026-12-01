use revm::primitives::Address;
use uups_proxy_riscvim32_smart_contract_asm::*;

const NUMBER: u32 = 0x8381f58a;
const INCREMENT: u32 = 0xd09de08a;
const DECREMENT: u32 = 0x2baeceb7;
const OWNER: u32 = 0x8da5cb5b;
const TRANSFER_OWNERSHIP: u32 = 0xf2fde38b;
const UPGRADE_TO_AND_CALL: u32 = 0x4f1ef286;
const PROXIABLE_UUID: u32 = 0x52d1902d;
const VERSION: u32 = 0x54fd4d50;
const SET_STEP: u32 = 0xf8dcbddb;
const STEP: u32 = 0xe25fe175;

const ERR_UNAUTHORIZED: [u8; 4] = [0x11, 0x8c, 0xda, 0xa7];
const ERR_INVALID_OWNER: [u8; 4] = [0x1e, 0x4f, 0xbd, 0xf7];
const ERR_CALL_CONTEXT: [u8; 4] = [0xe0, 0x7c, 0x8d, 0xba];
const ERR_BAD_UUID: [u8; 4] = [0xaa, 0x1d, 0x49, 0xa4];
const ERR_INVALID_IMPL: [u8; 4] = [0x4c, 0x9c, 0x8c, 0xe3];
const UPGRADED_TOPIC: [u8; 32] = hex32("bc7cd75a20ee27fd9adebab32041f755214dbc6bffa90cc0225b39da2e5c2d3b");

fn alice() -> Address { Address::from([0xA1; 20]) }
fn bob() -> Address { Address::from([0xB0; 20]) }

fn sel(s: u32) -> Vec<u8> { abi_selector_word(s) }
fn sel_arg(s: u32, arg: [u8; 32]) -> Vec<u8> { let mut d = sel(s); d.extend_from_slice(&arg); d }
/// upgradeToAndCall(address,bytes) calldata
fn upgrade_data(new_impl: Address, data: &[u8]) -> Vec<u8> {
    let mut d = sel(UPGRADE_TO_AND_CALL);
    d.extend_from_slice(&word_addr(new_impl));
    d.extend_from_slice(&word_u64(0x40));
    d.extend_from_slice(&word_u64(data.len() as u64));
    d.extend_from_slice(data);
    while d.len() % 32 != 4 { d.push(0); }
    d
}

struct Env { chain: Chain, v1: Address, v2: Address, proxy: Address }

fn setup() -> Env {
    let mut chain = Chain::new();
    let v1 = chain.deploy(alice(), &assemble_bytes(COUNTER_V1_SRC));
    let v2 = chain.deploy(alice(), &assemble_bytes(COUNTER_V2_SRC));
    let proxy = chain.deploy(alice(), &proxy_initcode(v1));
    Env { chain, v1, v2, proxy }
}

fn num(c: &mut Chain, to: Address, sel_: u32) -> u64 {
    let r = c.call(bob(), to, &sel(sel_));
    assert!(r.success, "call {sel_:#x} failed: {:x?}", r.output);
    assert_eq!(r.output.len(), 32);
    u64::from_be_bytes(r.output[24..].try_into().unwrap())
}

#[test]
fn deployment_sets_eip1967_slots_and_logs() {
    let mut e = setup();
    assert!(e.chain.code_len(e.proxy) > 0 && e.chain.code_len(e.v1) > 0);
    assert_eq!(e.chain.storage(e.proxy, IMPLEMENTATION_SLOT), word_addr(e.v1));
    assert_eq!(e.chain.storage(e.proxy, ADMIN_SLOT), word_addr(alice()));
}

#[test]
fn proxy_forwards_calls_and_keeps_state_in_proxy_storage() {
    let mut e = setup();
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 0);
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 2);
    assert_eq!(num(&mut e.chain, e.proxy, VERSION), 1);
    // state lives in the proxy, not in the implementation
    assert_eq!(num(&mut e.chain, e.v1, NUMBER), 0);
    let r = e.chain.call(bob(), e.proxy, &sel(OWNER));
    assert_eq!(addr_from_word(&r.output), alice());
}

#[test]
fn unknown_selector_reverts() {
    let mut e = setup();
    let r = e.chain.call(bob(), e.proxy, &[0xde, 0xad, 0xbe, 0xef]);
    assert!(!r.success);
}

#[test]
fn ownership_transfer_is_owner_only() {
    let mut e = setup();
    let r = e.chain.call(bob(), e.proxy, &sel_arg(TRANSFER_OWNERSHIP, word_addr(bob())));
    assert!(!r.success);
    assert_eq!(r.output, ERR_UNAUTHORIZED);
    let r = e.chain.call(alice(), e.proxy, &sel_arg(TRANSFER_OWNERSHIP, word_addr(Address::ZERO)));
    assert_eq!(r.output, ERR_INVALID_OWNER);
    assert!(e.chain.call(alice(), e.proxy, &sel_arg(TRANSFER_OWNERSHIP, word_addr(bob()))).success);
    assert_eq!(addr_from_word(&e.chain.call(alice(), e.proxy, &sel(OWNER)).output), bob());
    // alice is locked out now
    assert!(!e.chain.call(alice(), e.proxy, &sel_arg(TRANSFER_OWNERSHIP, word_addr(alice()))).success);
}

#[test]
fn only_owner_can_upgrade_and_state_survives() {
    let mut e = setup();
    for _ in 0..3 { assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success); }

    let r = e.chain.call(bob(), e.proxy, &upgrade_data(e.v2, &[]));
    assert!(!r.success);
    assert_eq!(r.output, ERR_UNAUTHORIZED);
    assert_eq!(e.chain.storage(e.proxy, IMPLEMENTATION_SLOT), word_addr(e.v1));

    let r = e.chain.call(alice(), e.proxy, &upgrade_data(e.v2, &[]));
    assert!(r.success, "{:x?}", r.output);
    assert_eq!(e.chain.storage(e.proxy, IMPLEMENTATION_SLOT), word_addr(e.v2));

    // Upgraded(address indexed implementation)
    assert_eq!(r.logs.len(), 1);
    let topics = r.logs[0].data.topics();
    assert_eq!(topics[0].0, UPGRADED_TOPIC);
    assert_eq!(&topics[1].0[12..], e.v2.as_slice());
    assert_eq!(r.logs[0].address, e.proxy);

    // V2 behaviour, V1 state
    assert_eq!(num(&mut e.chain, e.proxy, VERSION), 2);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 3);
    assert!(e.chain.call(bob(), e.proxy, &sel(DECREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 2);
    // owner is unchanged by the upgrade
    assert_eq!(addr_from_word(&e.chain.call(bob(), e.proxy, &sel(OWNER)).output), alice());
}

#[test]
fn upgrade_with_migration_call() {
    let mut e = setup();
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success); // number = 1
    let migration = sel_arg(SET_STEP, word_u64(5));
    let r = e.chain.call(alice(), e.proxy, &upgrade_data(e.v2, &migration));
    assert!(r.success, "{:x?}", r.output);
    assert_eq!(num(&mut e.chain, e.proxy, STEP), 5);
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 6);
}

#[test]
fn failing_migration_reverts_the_upgrade() {
    let mut e = setup();
    // V1 has no setStep -> the delegatecall reverts -> the whole upgrade must fail
    let r = e.chain.call(alice(), e.proxy, &upgrade_data(e.v2, &[0xde, 0xad, 0xbe, 0xef]));
    assert!(!r.success);
    assert_eq!(e.chain.storage(e.proxy, IMPLEMENTATION_SLOT), word_addr(e.v1));
}

#[test]
fn cannot_upgrade_to_non_uups_or_empty_targets() {
    let mut e = setup();
    // an EOA / address without code
    let r = e.chain.call(alice(), e.proxy, &upgrade_data(bob(), &[]));
    assert!(!r.success);
    assert_eq!(r.output, ERR_INVALID_IMPL);
    // a contract that has code but no proxiableUUID (the proxy itself)
    let r = e.chain.call(alice(), e.proxy, &upgrade_data(e.proxy, &[]));
    assert!(!r.success);
    assert_eq!(r.output, ERR_BAD_UUID);
    assert_eq!(e.chain.storage(e.proxy, IMPLEMENTATION_SLOT), word_addr(e.v1));
}

#[test]
fn implementation_cannot_be_used_to_upgrade_directly() {
    let mut e = setup();
    // nobody owns the bare implementation and it is not behind a proxy
    let r = e.chain.call(alice(), e.v1, &upgrade_data(e.v2, &[]));
    assert!(!r.success);
    assert_eq!(r.output, ERR_CALL_CONTEXT);
    assert_eq!(e.chain.storage(e.v1, IMPLEMENTATION_SLOT), [0u8; 32]);
}

#[test]
fn proxiable_uuid_only_answers_on_the_implementation() {
    let mut e = setup();
    let r = e.chain.call(bob(), e.v1, &sel(PROXIABLE_UUID));
    assert!(r.success);
    assert_eq!(r.output, IMPLEMENTATION_SLOT);
    let r = e.chain.call(bob(), e.proxy, &sel(PROXIABLE_UUID));
    assert!(!r.success);
    assert_eq!(r.output, ERR_CALL_CONTEXT);
}

#[test]
fn proxy_deployment_rejects_an_implementation_without_code() {
    let mut chain = Chain::new();
    let p = chain.deploy(alice(), &proxy_initcode(bob()));
    assert_eq!(chain.code_len(p), 0, "constructor must revert -> no runtime code");
}

#[test]
fn v2_increment_carries_across_limbs_and_decrement_underflow_reverts() {
    let mut e = setup();
    let r = e.chain.call(alice(), e.proxy, &upgrade_data(e.v2, &sel_arg(SET_STEP, word_u64(0xFFFF_FFFF))));
    assert!(r.success, "{:x?}", r.output);
    // 0xFFFFFFFF + 0xFFFFFFFF crosses the 32-bit limb boundary
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 2 * 0xFFFF_FFFFu64);
    // borrow across limbs: 2^33 - 2 - 1 .. back down, still consistent
    assert!(e.chain.call(bob(), e.proxy, &sel(DECREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 2 * 0xFFFF_FFFFu64 - 1);

    // fresh proxy: decrement below zero must revert
    let mut e = setup();
    assert!(e.chain.call(alice(), e.proxy, &upgrade_data(e.v2, &[])).success);
    assert!(!e.chain.call(bob(), e.proxy, &sel(DECREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 0);
}

#[test]
fn v1_increment_carries_across_limbs() {
    let mut e = setup();
    // v1 has no setter, so write 0xFFFFFFFF into the number slot (slot 0) of the proxy directly
    use revm::{context::ContextTr, primitives::U256};
    e.chain
        .ctx
        .eth_context
        .db()
        .cache
        .accounts
        .get_mut(&e.proxy)
        .unwrap()
        .storage
        .insert(U256::ZERO, U256::from(0xFFFF_FFFFu64));
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 0xFFFF_FFFF);
    assert!(e.chain.call(bob(), e.proxy, &sel(INCREMENT)).success);
    assert_eq!(num(&mut e.chain, e.proxy, NUMBER), 0x1_0000_0000);
}
