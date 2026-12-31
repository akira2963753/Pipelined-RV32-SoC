# Core clock on the ZCU104 (xczu7ev-ffvc1156-2-e).
create_clock -period 4.000 -name CLK_250MHZ -waveform {0.000 2.000} [get_ports ACLK]

# Reset is asynchronous and enters through a two-flop synchronizer.
set_false_path -from [get_ports ARESETn]
