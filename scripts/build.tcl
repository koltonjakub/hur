# Full build of the BLAKE-256 accelerator (spec.md 3.2, PLAN.md 6.4 and 8.4):
# project, block design, synthesis, implementation, bitstream, copy to deployment/.
#
#   vivado -mode batch -source scripts/build.tcl
#   vivado -mode batch -source scripts/build.tcl -tclargs <lanes>     (1, 2, 4 or 8)
#
# Output: deployment/blake256.bit, .hwh and reports; for other lane counts than 8
# the base name is blake256_n<lanes>.

set ROOT             [file normalize [file join [file dirname [info script]] ..]]
set PART             xczu3eg-sfvc784-2-e
set EXPECTED_VERSION 2024.2
set PROJ             blake256
set BD               blake256_bd
set CLK_MHZ          100

proc check_version {} {
    global EXPECTED_VERSION
    set v [version -short]
    puts "Vivado $v"
    if {![string match ${EXPECTED_VERSION}* $v]} {
        puts "WARNING: expected Vivado $EXPECTED_VERSION, continuing with $v"
    }
}

proc create_sources {proj_dir} {
    global ROOT PART PROJ
    create_project -force $PROJ $proj_dir -part $PART
    # Top-level files of rtl/ only, so the testbenches in rtl/tb/ are not added.
    set sources [concat [glob -nocomplain [file join $ROOT rtl *.sv]] \
                        [glob -nocomplain [file join $ROOT rtl *.v]]]
    add_files -norecurse $sources
    # Packaged IP, if there is any. This design needs none.
    set ip_dir [file join $ROOT rtl ip]
    if {[llength [glob -nocomplain [file join $ip_dir *]]] > 0} {
        set_property ip_repo_paths $ip_dir [current_project]
        update_ip_catalog
    }
    update_compile_order -fileset sources_1
}

# PS: one AXI master for the DMA registers, one 128-bit high performance slave for data,
# PL clock 0 from the IOPLL (the default source cannot make 100 MHz). No board preset: under PYNQ, Linux has already set up the PS.
proc create_ps {} {
    global CLK_MHZ
    set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e zynq_ultra_ps_e_0]
    set_property -dict [list \
        CONFIG.PSU__USE__M_AXI_GP0 {1} \
        CONFIG.PSU__USE__M_AXI_GP1 {0} \
        CONFIG.PSU__USE__M_AXI_GP2 {0} \
        CONFIG.PSU__USE__S_AXI_GP2 {1} \
        CONFIG.PSU__SAXIGP2__DATA_WIDTH {128} \
        CONFIG.PSU__USE__IRQ0 {0} \
        CONFIG.PSU__FPGA_PL0_ENABLE {1} \
        CONFIG.PSU__FPGA_PL1_ENABLE {0} \
        CONFIG.PSU__CRL_APB__PL0_REF_CTRL__SRCSEL {IOPLL} \
        CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ $CLK_MHZ \
    ] $ps
}

# AXI DMA in simple mode, 128 bit in both directions, 26-bit transfer length.
proc create_dma {} {
    set dma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma axi_dma_0]
    set_property -dict [list \
        CONFIG.c_include_sg {0} \
        CONFIG.c_sg_length_width {26} \
        CONFIG.c_include_mm2s_dre {0} \
        CONFIG.c_include_s2mm_dre {0} \
        CONFIG.c_m_axi_mm2s_data_width {128} \
        CONFIG.c_m_axis_mm2s_tdata_width {128} \
        CONFIG.c_m_axi_s2mm_data_width {128} \
        CONFIG.c_s_axis_s2mm_tdata_width {128} \
    ] $dma
}

# Timing is checked for the clock the PS really delivers, so it must be the intended one.
proc check_clock {} {
    global CLK_MHZ
    set mhz [expr {[get_property CONFIG.FREQ_HZ [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]] / 1e6}]
    puts "PL clock: $mhz MHz"
    if {abs($mhz - $CLK_MHZ) > 0.001 * $CLK_MHZ} {
        error "PL clock is $mhz MHz instead of $CLK_MHZ MHz"
    }
}

proc create_block_design {n_lanes} {
    global BD
    create_bd_design $BD

    create_ps
    create_dma
    set acc [create_bd_cell -type module -reference blake256_stream_wrapper \
                 blake256_stream_wrapper_0]
    set_property CONFIG.N_LANES $n_lanes $acc

    set sc_data [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect smartconnect_data]
    set_property -dict [list CONFIG.NUM_SI {2} CONFIG.NUM_MI {1}] $sc_data
    set sc_ctrl [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect smartconnect_ctrl]
    set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $sc_ctrl
    create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset proc_sys_reset_0

    # Streams
    connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXIS_MM2S] \
                        [get_bd_intf_pins blake256_stream_wrapper_0/s_axis]
    connect_bd_intf_net [get_bd_intf_pins blake256_stream_wrapper_0/m_axis] \
                        [get_bd_intf_pins axi_dma_0/S_AXIS_S2MM]
    # Data: DMA -> HP0
    connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXI_MM2S] \
                        [get_bd_intf_pins smartconnect_data/S00_AXI]
    connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXI_S2MM] \
                        [get_bd_intf_pins smartconnect_data/S01_AXI]
    connect_bd_intf_net [get_bd_intf_pins smartconnect_data/M00_AXI] \
                        [get_bd_intf_pins zynq_ultra_ps_e_0/S_AXI_HP0_FPD]
    # Control: HPM0 -> DMA registers
    connect_bd_intf_net [get_bd_intf_pins zynq_ultra_ps_e_0/M_AXI_HPM0_FPD] \
                        [get_bd_intf_pins smartconnect_ctrl/S00_AXI]
    connect_bd_intf_net [get_bd_intf_pins smartconnect_ctrl/M00_AXI] \
                        [get_bd_intf_pins axi_dma_0/S_AXI_LITE]

    # One clock for everything
    set clk [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]
    foreach pin {
        zynq_ultra_ps_e_0/maxihpm0_fpd_aclk
        zynq_ultra_ps_e_0/saxihp0_fpd_aclk
        axi_dma_0/s_axi_lite_aclk
        axi_dma_0/m_axi_mm2s_aclk
        axi_dma_0/m_axi_s2mm_aclk
        blake256_stream_wrapper_0/clk
        smartconnect_data/aclk
        smartconnect_ctrl/aclk
        proc_sys_reset_0/slowest_sync_clk
    } {
        connect_bd_net $clk [get_bd_pins $pin]
    }

    # Reset
    connect_bd_net [get_bd_pins zynq_ultra_ps_e_0/pl_resetn0] \
                   [get_bd_pins proc_sys_reset_0/ext_reset_in]
    set rst_ic [get_bd_pins proc_sys_reset_0/interconnect_aresetn]
    connect_bd_net $rst_ic [get_bd_pins smartconnect_data/aresetn]
    connect_bd_net $rst_ic [get_bd_pins smartconnect_ctrl/aresetn]
    set rst_p [get_bd_pins proc_sys_reset_0/peripheral_aresetn]
    connect_bd_net $rst_p [get_bd_pins axi_dma_0/axi_resetn]
    connect_bd_net $rst_p [get_bd_pins blake256_stream_wrapper_0/resetn]

    assign_bd_address
    validate_bd_design
    check_clock
    save_bd_design
}

proc create_top {} {
    global BD
    set wrapper [make_wrapper -files [get_files $BD.bd] -top]
    add_files -norecurse $wrapper
    set_property top ${BD}_wrapper [current_fileset]
    update_compile_order -fileset sources_1
}

# Launch a run, wait for it and stop the build if it did not finish.
proc run_and_check {run args} {
    set jobs [expr {min(8, max(1, [get_param general.maxThreads]))}]
    launch_runs $run -jobs $jobs {*}$args
    wait_on_run $run
    set progress [get_property PROGRESS [get_runs $run]]
    set status   [get_property STATUS [get_runs $run]]
    if {$progress ne "100%" || [string match -nocase *error* $status]} {
        error "$run failed: $status ($progress), see [get_property DIRECTORY [get_runs $run]]"
    }
    puts "$run: $status"
}

# Reports of the implemented design. Fails on negative setup or hold slack.
proc write_reports {out_dir name} {
    open_run impl_1
    report_timing_summary -file [file join $out_dir ${name}_timing.rpt]
    report_utilization -file [file join $out_dir ${name}_utilization.rpt]
    report_utilization -hierarchical -file [file join $out_dir ${name}_utilization_hier.rpt]

    set setup [get_timing_paths -max_paths 1 -nworst 1 -setup]
    set hold  [get_timing_paths -max_paths 1 -nworst 1 -hold]
    if {[llength $setup] == 0 || [llength $hold] == 0} {
        error "no timing paths found, is the design constrained?"
    }
    set wns [get_property SLACK $setup]
    set whs [get_property SLACK $hold]
    puts "WNS = $wns ns, WHS = $whs ns"
    if {$wns < 0 || $whs < 0} {
        error "timing not met: WNS = $wns ns, WHS = $whs ns"
    }
}

# First file of the given name below dir (the .hwh path differs between versions).
proc find_file {dir name} {
    set hit [lindex [glob -nocomplain -directory $dir -types f $name] 0]
    if {$hit ne ""} {
        return $hit
    }
    foreach sub [glob -nocomplain -directory $dir -types d *] {
        set hit [find_file $sub $name]
        if {$hit ne ""} {
            return $hit
        }
    }
    return ""
}

proc build {n_lanes} {
    global ROOT PROJ BD
    set name     [expr {$n_lanes == 8 ? $PROJ : "${PROJ}_n$n_lanes"}]
    set proj_dir [file join $ROOT build $name]
    set deploy   [file join $ROOT deployment]

    # Remove results of an earlier build, so a failed build leaves nothing stale.
    file mkdir $deploy
    foreach suffix {.bit .hwh _timing.rpt _utilization.rpt _utilization_hier.rpt} {
        file delete -force [file join $deploy $name$suffix]
    }

    check_version
    puts "Building $name with $n_lanes lane(s)"
    create_sources $proj_dir
    create_block_design $n_lanes
    create_top
    run_and_check synth_1
    run_and_check impl_1 -to_step write_bitstream

    # Reports go to the build directory first and are copied only if timing is met.
    write_reports $proj_dir $name

    set bit [find_file $proj_dir ${BD}_wrapper.bit]
    set hwh [find_file $proj_dir ${BD}.hwh]
    if {$bit eq "" || $hwh eq ""} {
        error "bitstream or hardware handoff not found under $proj_dir"
    }
    # PYNQ needs identical base names for the two files.
    file copy -force $bit [file join $deploy $name.bit]
    file copy -force $hwh [file join $deploy $name.hwh]
    foreach suffix {_timing.rpt _utilization.rpt _utilization_hier.rpt} {
        file copy -force [file join $proj_dir $name$suffix] [file join $deploy $name$suffix]
    }
    puts "BUILD PASSED: [file join $deploy $name.bit]"
}

set n_lanes [expr {$argc > 0 ? [lindex $argv 0] : 8}]
if {[catch {
    if {$argc > 1 || $n_lanes ni {1 2 4 8}} {
        error "usage: build.tcl \[-tclargs <lanes: 1, 2, 4 or 8>\]"
    }
    build $n_lanes
} msg]} {
    puts "ERROR: $msg"
    puts "BUILD FAILED"
    if {$rdi::mode eq "batch"} {
        exit 1
    }
}
