# Generate hardware handoff (.hwh) for FSBL build
# Creates a block design with PS7 matching our configuration
# Usage: vivado -mode batch -source gen_hdf.tcl

set proj_dir  [file dirname [file normalize [info script]]]
set hdf_dir   "${proj_dir}/build/hdf_gen"
set part      "xc7z020clg400-1"

# Clean
file delete -force $hdf_dir
file mkdir $hdf_dir

puts "============================================"
puts " Generating HWH for FSBL"
puts "============================================"

# Create project
create_project -force hdf_gen $hdf_dir -part $part

# Create block design
create_bd_design "ps7_system"

# Add PS7
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps7_0

# Configure PS7 to match our main design
# Disable M_AXI_GP0 (unused), enable S_AXI_GP0
set_property -dict [list \
    CONFIG.PCW_USE_M_AXI_GP0 {0} \
    CONFIG.PCW_USE_S_AXI_GP0 {1} \
    CONFIG.PCW_UART1_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_UART1_UART1_IO {MIO 48 .. 49} \
    CONFIG.PCW_UART1_BAUD_RATE {115200} \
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
    CONFIG.PCW_QSPI_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_QSPI_GRP_SINGLE_SS_ENABLE {1} \
] [get_bd_cells ps7_0]

# Connect S_AXI_GP0 clock to FCLK_CLK0
connect_bd_net [get_bd_pins ps7_0/FCLK_CLK0] [get_bd_pins ps7_0/S_AXI_GP0_ACLK]

# Make DDR and FIXED_IO external
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" Master "Disable" Slave "Disable"} \
    [get_bd_cells ps7_0]

# Validate
validate_bd_design

# Generate output products (creates .hwh + ps7_init files)
generate_target all [get_files ps7_system.bd]

# Find and copy the .hwh file
set hwh_files [glob -nocomplain "${hdf_dir}/hdf_gen.srcs/sources_1/bd/ps7_system/hw_handoff/*.hwh"]
if {[llength $hwh_files] > 0} {
    set hwh_file [lindex $hwh_files 0]
    file copy -force $hwh_file "${proj_dir}/build/ps7_system.hwh"
    puts ">>> HWH file: build/ps7_system.hwh"
} else {
    puts "ERROR: No .hwh file generated!"
    # Try alternate location
    set hwh_files [glob -nocomplain "${hdf_dir}/**/*.hwh"]
    puts "Available .hwh files: $hwh_files"
    exit 1
}

puts "============================================"
puts " HWH generation complete"
puts "============================================"

close_project
