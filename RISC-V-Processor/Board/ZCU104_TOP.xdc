# ZCU104 board pins. The core clock is derived from the MMCM automatically.
create_clock -period 8.000 -name CLK_125 [get_ports CLK_125_P]
set_property -dict {PACKAGE_PIN F23 IOSTANDARD LVDS} [get_ports CLK_125_P]
set_property -dict {PACKAGE_PIN E23 IOSTANDARD LVDS} [get_ports CLK_125_N]

set_property -dict {PACKAGE_PIN M11 IOSTANDARD LVCMOS33} [get_ports CPU_RESET]
set_property -dict {PACKAGE_PIN C19 IOSTANDARD LVCMOS18} [get_ports UART_TXD]
set_property -dict {PACKAGE_PIN D5 IOSTANDARD LVCMOS33} [get_ports {LED[0]}]
set_property -dict {PACKAGE_PIN D6 IOSTANDARD LVCMOS33} [get_ports {LED[1]}]

# The button is asynchronous, and the processor synchronizes the reset release.
set_false_path -from [get_ports CPU_RESET]
set_false_path -to [get_pins -hierarchical -filter {NAME =~ *reset_sync_reg*/CLR}]
set_false_path -to [get_pins -hierarchical -filter {NAME =~ *heartbeat_cnt_reg*/CLR}]

# Nothing samples these outputs with a clock of this design.
set_false_path -to [get_ports {UART_TXD LED[*]}]
