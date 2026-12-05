################################
# Init
################################
set root [file dirname [file dirname [file normalize [info script]]]]
set workspace_dir [file join $root resnet20-accelerator hw vitis]

################################
# open Vitis workspace
################################
file mkdir $workspace_dir
set vitis_command vitis
if {$tcl_platform(platform) eq "windows"} {
    set vitis_command vitis.bat
}
set launcher [auto_execok $vitis_command]
exec {*}$launcher -workspace $workspace_dir >@ stdout 2>@ stderr
