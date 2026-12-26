source [file join [file dirname [info script]] sim_common.tcl]

run_tb axis_msg_distributor_tb {axis_msg_distributor.sv} {stream_in.mem}
