source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_msg_sched_tb {blake256_pkg.sv blake256_msg_sched.sv} {msg_sched.mem}
