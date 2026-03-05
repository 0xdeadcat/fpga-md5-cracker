# Build Zynq FSBL from hardware handoff
# Usage: xsct build_fsbl.tcl
# Requires: ps7_system.hwh in build/ directory

set proj_dir [file dirname [file normalize [info script]]]
set hwh_file "${proj_dir}/build/ps7_system.hwh"
set fsbl_dir "${proj_dir}/build/fsbl"

puts "============================================"
puts " Building Zynq FSBL"
puts "============================================"

# Clean previous FSBL build
file delete -force $fsbl_dir

# Open hardware design
puts ">>> Opening hardware design: $hwh_file"
hsi::open_hw_design $hwh_file

# Generate and compile FSBL
puts ">>> Generating FSBL application..."
hsi::generate_app -hw [hsi::current_hw_design] \
    -os standalone \
    -proc ps7_cortexa9_0 \
    -app zynq_fsbl \
    -compile \
    -sw fsbl \
    -dir $fsbl_dir

hsi::close_hw_design [hsi::current_hw_design]

# Verify FSBL ELF was produced
if {[file exists "${fsbl_dir}/executable.elf"]} {
    puts "============================================"
    puts " FSBL built successfully!"
    puts " Output: build/fsbl/executable.elf"
    puts "============================================"
} else {
    puts "ERROR: FSBL build failed - no executable.elf found"
    exit 1
}
