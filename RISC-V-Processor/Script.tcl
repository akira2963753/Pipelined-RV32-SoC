# Vivado batch flow: synthesis, implementation, reports and gate-level netlists.
#
#   vivado -mode batch -source Script.tcl
#   vivado -mode batch -source Script.tcl -tclargs <output folder> <clock period ns>
#
# The clock comes from Constrant.xdc unless a period is given.

set processor_root [file dirname [file normalize [info script]]]
set repository_root [file dirname ${processor_root}]
# Device of the ZCU104 board.
set part xczu7ev-ffvc1156-2-e
set output_dir ${processor_root}/build/impl
set clock_period {}

if {[llength ${argv}] > 0} { set output_dir [file normalize [lindex ${argv} 0]] }
if {[llength ${argv}] > 1} { set clock_period [lindex ${argv} 1] }

file mkdir ${output_dir}
set_param general.maxThreads 4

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
read_xdc ${processor_root}/Constrant.xdc

synth_design -top RISCV_PROCESSOR -part ${part} -include_dirs ${processor_root}/RTL \
    -directive PerformanceOptimized
if {${clock_period} ne {}} {
    create_clock -period ${clock_period} -name ACLK [get_ports ACLK]
}
write_checkpoint -force ${output_dir}/post_synth.dcp
report_utilization -file ${output_dir}/utilization_synth.rpt
report_utilization -hierarchical -file ${output_dir}/utilization_hierarchy.rpt
report_timing_summary -max_paths 5 -file ${output_dir}/timing_synth.rpt

opt_design -directive Explore
place_design -directive Explore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore
phys_opt_design -directive Explore
write_checkpoint -force ${output_dir}/post_route.dcp
report_utilization -file ${output_dir}/utilization_route.rpt
report_timing_summary -max_paths 10 -file ${output_dir}/timing_route.rpt
report_methodology -file ${output_dir}/methodology.rpt
report_drc -file ${output_dir}/drc.rpt
report_route_status -file ${output_dir}/route_status.rpt

write_verilog -force -mode funcsim ${output_dir}/RISCV_PROCESSOR_funcsim.v
write_verilog -force -mode timesim -sdf_anno true \
    -sdf_file ${output_dir}/RISCV_PROCESSOR_timesim.sdf ${output_dir}/RISCV_PROCESSOR_timesim.v
write_sdf -force -mode timesim ${output_dir}/RISCV_PROCESSOR_timesim.sdf

set setup_slack [get_property SLACK [get_timing_paths -delay_type max]]
set hold_slack [get_property SLACK [get_timing_paths -delay_type min]]
set period [get_property PERIOD [get_clocks]]
puts "\[RESULT\] period=${period} WNS=${setup_slack} WHS=${hold_slack} Fmax=[format %.1f [expr {1000.0 / (${period} - ${setup_slack})}]]MHz"
if {${setup_slack} < 0 || ${hold_slack} < 0} {
    puts "ERROR: timing constraints are not met"
    exit 1
}
exit 0
