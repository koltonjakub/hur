source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_block_assembler_tb {blake256_pkg.sv blake256_block_assembler.sv} {stream_in.mem stream_blocks.mem}
