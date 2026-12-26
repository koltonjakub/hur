source [file join [file dirname [info script]] sim_common.tcl]

run_tb blake256_stream_wrapper_tb {blake256_pkg.sv axis_sync_fifo.sv blake256_block_assembler.sv blake256_counter_gen.sv blake256_g.sv blake256_round_step.sv blake256_msg_sched.sv blake256_compress.sv blake256_lane.sv axis_msg_distributor.sv axis_digest_collector.sv blake256_stream_wrapper.v} {stream_in.mem stream_out.mem}
