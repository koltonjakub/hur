source [file join [file dirname [info script]] sim_common.tcl]

run_tb axis_digest_collector_tb {blake256_pkg.sv axis_digest_collector.sv} {stream_out.mem}
