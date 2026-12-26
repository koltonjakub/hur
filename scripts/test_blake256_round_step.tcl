source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_round_step_tb {blake256_g.sv blake256_round_step.sv} {round_step.mem}
