source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_compress_tb {blake256_pkg.sv blake256_g.sv blake256_round_step.sv blake256_msg_sched.sv blake256_compress.sv} {compress.mem}
