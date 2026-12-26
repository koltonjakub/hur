source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_g_tb {blake256_g.sv} {g.mem}
