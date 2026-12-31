# 100 MHz is the highest round frequency that closes timing on xc7z010clg400-1.
create_clock -period 10.000 -name CLK_100MHZ -waveform {0.000 5.000} [get_ports ACLK]

# Reset is asynchronous and enters through a two-flop synchronizer.
set_false_path -from [get_ports ARESETn]
