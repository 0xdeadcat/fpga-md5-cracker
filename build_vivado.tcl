# Vivado build script for MD5 FPGA Cracker
# Target: Zybo Z7-20 (xc7z020clg400-1) with PS7 UART
#
# Usage: vivado -mode batch -source build_vivado.tcl

set proj_dir  [file dirname [file normalize [info script]]]
set build_dir "${proj_dir}/build/vivado_ps7"
set top       "md5_cracker_top"
set part      "xc7z020clg400-1"

# Clean previous build
file delete -force $build_dir
file mkdir $build_dir

puts "============================================"
puts " MD5 Cracker - PS7 UART Build"
puts " Part: $part"
puts "============================================"

# ---- Create Project ----
create_project -force md5_cracker $build_dir -part $part

# ---- Create PS7 IP ----
puts "\n>>> Creating Processing System 7 IP..."
create_ip -name processing_system7 -vendor xilinx.com -library ip \
    -version 5.5 -module_name ps7_0

set_property -dict [list \
    CONFIG.PCW_UART1_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_UART1_UART1_IO {MIO 48 .. 49} \
    CONFIG.PCW_USE_S_AXI_GP0 {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {40} \
    CONFIG.PCW_CRYSTAL_PERIPHERAL_FREQMHZ {33.333333} \
    CONFIG.PCW_UIPARAM_DDR_ENABLE {1} \
    CONFIG.PCW_UIPARAM_DDR_PARTNO {MT41K256M16 RE-125} \
    CONFIG.PCW_UIPARAM_DDR_MEMORY_TYPE {DDR 3} \
    CONFIG.PCW_UIPARAM_DDR_FREQ_MHZ {525} \
    CONFIG.PCW_PRESET_BANK0_VOLTAGE {LVCMOS 3.3V} \
    CONFIG.PCW_PRESET_BANK1_VOLTAGE {LVCMOS 1.8V} \
    CONFIG.PCW_MIO_48_PULLUP {enabled} \
    CONFIG.PCW_MIO_48_SLEW {slow} \
    CONFIG.PCW_MIO_49_PULLUP {enabled} \
    CONFIG.PCW_MIO_49_SLEW {slow} \
    CONFIG.PCW_EN_CLK0_PORT {1} \
    CONFIG.PCW_EN_RST0_PORT {1} \
    CONFIG.PCW_EN_QSPI {1} \
    CONFIG.PCW_QSPI_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_QSPI_PERIPHERAL_FREQMHZ {200} \
    CONFIG.PCW_QSPI_GRP_SINGLE_SS_ENABLE {1} \
    CONFIG.PCW_QSPI_GRP_SINGLE_SS_IO {MIO 1 .. 6} \
    CONFIG.PCW_QSPI_GRP_FBCLK_ENABLE {1} \
    CONFIG.PCW_QSPI_GRP_FBCLK_IO {MIO 8} \
    CONFIG.PCW_SINGLE_QSPI_DATA_MODE {x4} \
] [get_ips ps7_0]

puts "\n>>> Generating PS7 IP targets..."
generate_target all [get_ips ps7_0]

# ---- Add RTL Sources ----
puts "\n>>> Adding RTL sources..."
set verilog_sources [list \
    "${proj_dir}/src/md5/md5_core.v" \
    "${proj_dir}/src/md5/md5_crack_engine.v" \
    "${proj_dir}/src/md5_cracker_top.v" \
    "${proj_dir}/src/uart/axi_uart_bridge.v" \
]

add_files $verilog_sources
add_files -fileset constrs_1 "${proj_dir}/constraints/zybo_z7.xdc"

set_property top $top [current_fileset]
update_compile_order -fileset sources_1

# ---- Synthesis ----
puts "\n>>> Running synthesis..."
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    puts "ERROR: Synthesis failed!"
    exit 1
}

# ---- Implementation ----
puts "\n>>> Running implementation..."
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    puts "ERROR: Implementation failed!"
    exit 1
}

# Copy bitstream to known location
file mkdir "${proj_dir}/build/vivado"
file copy -force "${build_dir}/md5_cracker.runs/impl_1/${top}.bit" \
    "${proj_dir}/build/vivado/${top}.bit"

# ---- Copy ps7_init files from IP output products ----
puts "\n>>> Copying ps7_init files..."
set ps7_ip_dir "${build_dir}/md5_cracker.srcs/sources_1/ip/ps7_0"
set hw_dir "${proj_dir}/build/fsbl"
file mkdir $hw_dir
foreach f [glob -nocomplain "${ps7_ip_dir}/ps7_init*"] {
    file copy -force $f $hw_dir
}
foreach f [glob -nocomplain "${ps7_ip_dir}/*.hwh"] {
    file copy -force $f "${proj_dir}/build"
}

# ---- Export Hardware ----
puts "\n>>> Exporting hardware..."
file mkdir "${proj_dir}/build/vivado/hw_export"
open_run impl_1

# ---- Reports ----
report_utilization -file "${proj_dir}/build/vivado/${top}_impl_util.rpt"
report_timing_summary -file "${proj_dir}/build/vivado/${top}_impl_timing.rpt"
report_timing -max_paths 10 -nworst 5 -sort_by slack -file "${proj_dir}/build/vivado/${top}_impl_timing_paths.rpt"

set timing_slack [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1]]
puts "\n>>> Worst timing slack: ${timing_slack} ns"

puts "\n============================================"
puts " BUILD COMPLETE"
puts " Bitstream: build/vivado/${top}.bit"
puts " ps7_init:  build/fsbl/ps7_init.c"
puts "============================================"
