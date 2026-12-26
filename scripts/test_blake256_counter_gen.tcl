source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_counter_gen_tb {blake256_counter_gen.sv} {counter_gen.mem}
