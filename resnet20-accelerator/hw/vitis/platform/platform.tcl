# To re-create the platform, run xsct with this script.
set workspace_dir [file dirname [file dirname [file normalize [info script]]]]
set xsa_path [file join [file dirname $workspace_dir] block_design.xsa]

platform create -name {platform} -hw $xsa_path \
    -proc {ps7_cortexa9_0} -os {standalone} -out $workspace_dir

platform write
platform generate -domains 
platform active {platform}
platform generate
platform clean
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform generate
platform active {platform}
domain active {zynq_fsbl}
bsp reload
bsp reload
domain active {standalone_domain}
bsp reload
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate -domains standalone_domain,zynq_fsbl 
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate -domains standalone_domain,zynq_fsbl 
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate -domains standalone_domain,zynq_fsbl 
platform generate
platform clean
platform generate
platform generate -domains standalone_domain,zynq_fsbl 
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate -domains standalone_domain,zynq_fsbl 
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform generate
platform clean
platform generate
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
platform clean
platform generate
