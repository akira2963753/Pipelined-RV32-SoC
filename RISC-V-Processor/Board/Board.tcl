# Vivado batch flow for the ZCU104: reports, netlist and bitstream.
#
#   vivado -mode batch -source Board/Board.tcl
#
# The program in Board/program/program_<bank>.hex becomes the initial memory
# contents.

set board_root [file dirname [file normalize [info script]]]
set processor_root [file dirname ${board_root}]
set repository_root [file dirname ${processor_root}]
set part xczu7ev-ffvc1156-2-e
set output_dir ${processor_root}/build/board

file mkdir ${output_dir}
set_param general.maxThreads 4
# Otherwise a memory that loses its contents is only a warning.
set_msg_config -id {Synth 8-311} -new_severity ERROR

# Packages must be read before the modules that import them.
read_verilog -sv ${repository_root}/ip/AXI4/01_RTL/AXI4_PKG.sv
read_verilog -sv ${processor_root}/RTL/CPU_PKG.sv
foreach source_file [lsort [glob ${processor_root}/RTL/*.sv ${processor_root}/RTL/*.v]] {
    if {[file tail ${source_file}] ne {CPU_PKG.sv}} { read_verilog -sv ${source_file} }
}
read_verilog -sv ${repository_root}/ip/AXI4/01_RTL/AXI4_Bus.sv
read_verilog -sv ${repository_root}/ip/CACHE/01_RTL/I_Cache.sv
read_verilog -sv ${repository_root}/ip/CACHE/01_RTL/Store_Buffer.sv
read_verilog -sv ${repository_root}/ip/CACHE/01_RTL/D_Cache.sv
read_verilog -sv ${board_root}/ZCU104_TOP.sv
read_mem [lsort [glob ${board_root}/program/program_*.hex]]
read_xdc ${board_root}/ZCU104_TOP.xdc

synth_design -top ZCU104_TOP -part ${part} -include_dirs ${processor_root}/RTL \
    -directive PerformanceOptimized
opt_design -directive Explore
place_design -directive Explore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore
phys_opt_design -directive Explore

write_checkpoint -force ${output_dir}/post_route.dcp
report_utilization -file ${output_dir}/utilization_route.rpt
report_timing_summary -max_paths 10 -file ${output_dir}/timing_route.rpt
report_clocks -file ${output_dir}/clocks.rpt
report_methodology -file ${output_dir}/methodology.rpt
report_drc -file ${output_dir}/drc.rpt
report_route_status -file ${output_dir}/route_status.rpt
write_verilog -force -mode funcsim ${output_dir}/ZCU104_TOP_funcsim.v

set setup_slack [get_property SLACK [get_timing_paths -delay_type max]]
set hold_slack [get_property SLACK [get_timing_paths -delay_type min]]
puts "\[RESULT\] WNS=${setup_slack} WHS=${hold_slack}"
if {${setup_slack} < 0 || ${hold_slack} < 0} {
    puts "ERROR: timing constraints are not met"
    exit 1
}
write_bitstream -force ${output_dir}/ZCU104_TOP.bit
exit 0
