#ifndef _RVMODEL_MACROS_H
#define _RVMODEL_MACROS_H

#define STANDARD_SM_SUPPORTED

// The testbench watches stores to these words: tohost ends the simulation
// and console prints one character.
#define RVMODEL_DATA_SECTION \
        .pushsection .tohost,"aw",@progbits;                \
        .balign 8; .global tohost; tohost: .dword 0;        \
        .balign 8; .global fromhost; fromhost: .dword 0;    \
        .balign 8; .global console; console: .dword 0;      \
        .popsection;

##### TERMINATION #####

#define RVMODEL_HALT_PASS  \
  li x1, 1                ;\
  la t0, tohost           ;\
  write_tohost_pass:      ;\
    sw x1, 0(t0)          ;\
    sw x0, 4(t0)          ;\
  self_loop_pass:         ;\
    j self_loop_pass      ;\

#define RVMODEL_HALT_FAIL \
  li x1, 3                ;\
  la t0, tohost           ;\
  write_tohost_fail:      ;\
    sw x1, 0(t0)          ;\
    sw x0, 4(t0)          ;\
  self_loop_fail:         ;\
    j self_loop_fail      ;\

##### IO #####

#define RVMODEL_IO_INIT(_R1, _R2, _R3)

#define RVMODEL_IO_WRITE_STR(_R1, _R2, _R3, _STR_PTR) \
1:                            ;\
  lbu _R1, 0(_STR_PTR)        ;\
  beqz _R1, 3f                ;\
  la _R2, console             ;\
  sw _R1, 0(_R2)              ;\
  addi _STR_PTR, _STR_PTR, 1  ;\
  j 1b                        ;\
3:

##### Access Fault #####

// Anything above the unified memory returns DECERR on the AXI4 bus.
#define RVMODEL_ACCESS_FAULT_ADDRESS 0x40000000

#define RVMODEL_INTERRUPT_LATENCY 10
#define RVMODEL_TIMER_INT_SOON_DELAY 100

#endif // _RVMODEL_MACROS_H
