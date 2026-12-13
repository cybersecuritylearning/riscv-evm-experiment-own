//! UUPS (ERC-1822) upgradeable proxy written in RISC-V RV32IM assembly.
//!
//! The `.s` sources live in `crates/riscv_smart_contracts/`:
//! `uups_proxy.s`, `uups_counter_v1.s`, `uups_counter_v2.s`.
//! This crate assembles them and provides a tiny chain harness on top of `riscv_evm`.
use revm::{
    Context as RevmEthContext, DatabaseCommit, MainContext,
    context::{ContextTr, JournalTr},
    database::CacheDB,
    interpreter::Host,
    primitives::{Address, B256, Bytes, Log, U256},
};
use riscv_assembler::assembler::assemble;
use riscv_evm::{
    context::Context,
    ecall_manager::process_ecall,
    riscv_evm_core::{MemoryChuckSize, e_constants::*, interfaces::MemoryInterface},
    utils::{address_to_u32_vec, bytes_to_u32, u32_vec_to_address, u32_vec_to_bytes},
    vm::Vm,
};

pub const PROXY_SRC: &str = include_str!("../../../riscv_smart_contracts/uups_proxy.s");
pub const COUNTER_V1_SRC: &str = include_str!("../../../riscv_smart_contracts/uups_counter_v1.s");
pub const COUNTER_V2_SRC: &str = include_str!("../../../riscv_smart_contracts/uups_counter_v2.s");

/// EIP-1967 `bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1)`
pub const IMPLEMENTATION_SLOT: [u8; 32] = hex32("360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc");
/// EIP-1967 `bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1)`
pub const ADMIN_SLOT: [u8; 32] = hex32("b53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103");

pub const fn hex32(s: &str) -> [u8; 32] {
    let b = s.as_bytes();
    let mut out = [0u8; 32];
    let mut i = 0;
    while i < 32 {
        out[i] = (nib(b[2 * i]) << 4) | nib(b[2 * i + 1]);
        i += 1;
    }
    out
}
const fn nib(c: u8) -> u8 {
    match c {
        b'0'..=b'9' => c - b'0',
        b'a'..=b'f' => c - b'a' + 10,
        _ => panic!("hex"),
    }
}

/// Assemble a `.s` source into raw (big-endian word) bytes.
pub fn assemble_bytes(src: &str) -> Vec<u8> {
    let words = assemble(src).expect("assembly failed").code;
    u32_vec_to_bytes(&words, words.len() * 4)
}

/// Initcode of the proxy: the assembled proxy ++ the 20-byte implementation address (constructor argument).
pub fn proxy_initcode(implementation: Address) -> Vec<u8> {
    let mut code = assemble_bytes(PROXY_SRC);
    code.extend_from_slice(implementation.as_slice());
    code
}

pub struct CallResult {
    pub success: bool,
    pub output: Vec<u8>,
    pub logs: Vec<Log>,
}

pub struct Chain {
    pub ctx: Context,
}

impl Chain {
    pub fn new() -> Self {
        Chain { ctx: Context::new(RevmEthContext::mainnet().with_db(CacheDB::default())) }
    }

    /// Deploys `initcode` with the `Create` ecall; `deployer` becomes the creator (msg.sender of the constructor).
    pub fn deploy(&mut self, deployer: Address, initcode: &[u8]) -> Address {
        let mut vm = Vm::new();
        self.ctx.current_caller = deployer;
        self.ctx.address = Address::ZERO;
        let offset = 0x1000u32;
        for (i, b) in initcode.iter().enumerate() {
            vm.memory.write_mem(offset + i as u32, MemoryChuckSize::BYTE, *b as u32);
        }
        vm.registers.write_reg(ECALL_CODE_REG, 0xF0);
        vm.registers.write_reg(CREATE_INPUT_REGISTER_1, offset);
        vm.registers.write_reg(CREATE_INPUT_REGISTER_2, initcode.len() as u32);
        let zero: [u8; 32] = U256::ZERO.to_be_bytes();
        for i in 0..8 {
            vm.registers.write_reg(CREATE_INPUT_REGISTER_3 + i as u32, bytes_to_u32(&zero[i * 4..i * 4 + 4]));
        }
        self.ctx.eth_context.journal().load_account(self.ctx.address).unwrap();
        let outputs = process_ecall(&mut vm, &mut self.ctx).expect("create failed");
        // `Create` returns [creator journal (code, nonce), init-frame journal (storage written by the
        // constructor)]. Commit the init frame first so the account info carrying the runtime code
        // is not overwritten by the init frame's view of the (still code-less) account.
        for o in outputs.into_iter().rev() {
            self.ctx.eth_context.db().commit(o.state);
        }
        let a: Vec<u32> = (0..5).map(|i| vm.registers.read_reg(CREATE_OUTPUT_REGISTER_1 + i)).collect();
        Address::from(u32_vec_to_address(&a))
    }

    /// Executes a call to `to` as `from` at top level and commits the resulting state.
    pub fn call(&mut self, from: Address, to: Address, data: &[u8]) -> CallResult {
        self.ctx.current_caller = from;
        self.ctx.address = to;
        self.ctx.return_data = Bytes::new();
        let d = Bytes::copy_from_slice(data);
        self.ctx.eth_context.modify_tx(|tx| tx.data = d);
        // Like the `Call` ecall: load both accounts and do a zero-value transfer. That marks them
        // as touched, which is what makes the journal keep their storage changes at commit time.
        self.ctx.eth_context.journal().load_account(from).unwrap();
        self.ctx.eth_context.journal().load_account(to).unwrap();
        self.ctx.eth_context.journal().transfer(from, to, U256::ZERO).unwrap();
        let code = self.ctx.eth_context.load_account_code(to).unwrap_or_default().data;
        let mut vm = Vm::from_bin_u8(code.0.to_vec()).unwrap();
        vm.run(false, &mut self.ctx);
        let out = self.ctx.eth_context.journal().finalize();
        let logs = out.logs.clone();
        self.ctx.eth_context.db().commit(out.state);
        CallResult { success: vm.exit_code == 0, output: self.ctx.return_data.to_vec(), logs }
    }

    pub fn storage(&mut self, addr: Address, slot: [u8; 32]) -> [u8; 32] {
        let v = self.ctx.eth_context.db().cache.accounts.get(&addr)
            .and_then(|a| a.storage.get(&U256::from_be_bytes(slot)).copied())
            .unwrap_or_default();
        v.to_be_bytes()
    }

    pub fn code_len(&mut self, addr: Address) -> usize {
        self.ctx.eth_context.load_account_code(addr).unwrap_or_default().data.0.len()
    }
}

pub fn abi_selector_word(sel: u32) -> Vec<u8> { sel.to_be_bytes().to_vec() }
pub fn word_addr(a: Address) -> [u8; 32] { let mut w = [0u8; 32]; w[12..].copy_from_slice(a.as_slice()); w }
pub fn word_u64(v: u64) -> [u8; 32] { let mut w = [0u8; 32]; w[24..].copy_from_slice(&v.to_be_bytes()); w }
pub fn addr_from_word(w: &[u8]) -> Address { Address::from_slice(&w[12..32]) }
pub fn _unused(_: B256) { let _ = address_to_u32_vec(&[0u8; 20]); }
