use revm::{Context as RevmEthContext, MainContext, database::CacheDB};
use riscv_assembler::assembler::assemble;
use riscv_evm::{context::Context, utils::u32_vec_to_bytes, vm::Vm};

fn run(src: &str) -> Vm {
    let words = assemble(src).unwrap().code;
    let bytes = u32_vec_to_bytes(&words, words.len() * 4);
    let mut vm = Vm::from_bin_u8(bytes).unwrap();
    let mut ctx = Context::new(RevmEthContext::mainnet().with_db(CacheDB::default()));
    vm.run(false, &mut ctx);
    vm
}

#[test]
fn jal_jalr_branches_and_memory() {
    let vm = run(r#"
        # 32-bit constants are built with addi/slli chunks (the assembler's `lui` cannot load >20 bits)
        addi x5, zero, 0x1b0
        slli x5, x5, 11
        addi x5, x5, 0x225
        slli x5, x5, 10
        addi x5, x5, 0xa1
        addi x6, zero, 0x296
        slli x6, x6, 11
        addi x6, x6, 0x464
        slli x6, x6, 10
        addi x6, x6, 0x2d
        jal  x30, routine
        addi x8, zero, 7
        jal  x0, done
    routine:
        addi x7, zero, 5
        jalr x0, x30, 0
    done:
        addi x10, zero, 1
        slli x10, x10, 14
        sw   x5, 0(x10)
        lw   x11, 0(x10)
        bne  x11, x5, bad
        addi x12, zero, 1
        beq  zero, zero, end
    bad:
        addi x12, zero, 2
    end:
        addi x31, zero, 0
    "#);
    assert_eq!(vm.registers.read_reg(5), 0x360894a1);
    assert_eq!(vm.registers.read_reg(6), 0x52d1902d);
    assert_eq!(vm.registers.read_reg(7), 5);
    assert_eq!(vm.registers.read_reg(8), 7);
    assert_eq!(vm.registers.read_reg(11), vm.registers.read_reg(5));
    assert_eq!(vm.registers.read_reg(12), 1);
}
