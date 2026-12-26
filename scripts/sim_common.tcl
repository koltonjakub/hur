# Shared procedures of the test_<module>.tcl scripts (PLAN.md 8.1).

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set PART xczu3eg-sfvc784-2-e

# run_tb <tb_name> <rtl_files> <data_files>
# RTL paths are relative to rtl/ (package first), data files to rtl/tb/data/.
proc run_tb {tb_name rtl_files data_files} {
    global ROOT PART rdi::mode
    set dir [file join $ROOT build sim $tb_name]

    set failed [catch {
        create_project -force $tb_name $dir -part $PART
        foreach f $rtl_files {
            add_files -norecurse [file join $ROOT rtl $f]
        }
        add_files -fileset sim_1 -norecurse [file join $ROOT rtl tb $tb_name.sv]
        foreach f $data_files {
            add_files -fileset sim_1 -norecurse [file join $ROOT rtl tb data $f]
        }
        set_property top $tb_name [get_filesets sim_1]
        set_property -name xsim.simulate.runtime -value 0ns -objects [get_filesets sim_1]
        launch_simulation
        run all
    } msg]

    # xsim flushes its log only when the simulation is closed, so in batch mode
    # close it before reading. In GUI mode it stays open for debugging.
    if {$rdi::mode eq "batch"} {
        catch {close_sim -force}
    }

    # A compile error or a missing log is a failure.
    set passed 0
    set log [file join $dir $tb_name.sim sim_1 behav xsim simulate.log]
    if {!$failed && [file exists $log]} {
        set fh [open $log r]
        set text [read $fh]
        close $fh
        set passed [expr {[string first "TEST PASSED" $text] >= 0 &&
                          [string first "TEST FAILED" $text] < 0}]
    } elseif {$failed} {
        puts "ERROR: $msg"
    }
    puts "$tb_name: [expr {$passed ? "PASSED" : "FAILED"}]"

    if {$rdi::mode eq "batch"} {
        catch {close_project}
        exit [expr {$passed ? 0 : 1}]
    }
}
