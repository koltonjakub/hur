source [file join [file dirname [info script]] sim_common.tcl]

run_tb axis_sync_fifo_tb {axis_sync_fifo.sv} {}
