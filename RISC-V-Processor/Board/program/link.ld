OUTPUT_ARCH("riscv")
ENTRY(_start)

/* 192 KiB, BRAM_DEPTH in SYSTEM_DEF.vh */
MEMORY { ram (rwx) : ORIGIN = 0x00000000, LENGTH = 0x00030000 }

SECTIONS
{
  .text : { *(.text.init) *(.text .text.*) } > ram
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > ram
  .data : { *(.data .data.* .sdata .sdata.*) } > ram
  .bss : {
    . = ALIGN(4);
    __bss_start = .;
    *(.sbss .sbss.* .bss .bss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > ram
  __stack_top = ORIGIN(ram) + LENGTH(ram);
}
