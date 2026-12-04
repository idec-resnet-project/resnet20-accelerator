# 
# Usage: To re-create this platform project launch xsct with below options.
# xsct C:\Users\idec\Desktop\chohyunkeon\github\resnet20-accelerator\hw\vitis\platform\platform.tcl
# 
# OR launch xsct and run below command.
# source C:\Users\idec\Desktop\chohyunkeon\github\resnet20-accelerator\hw\vitis\platform\platform.tcl
# 
# To create the platform in a different location, modify the -out option of "platform create" command.
# -out option specifies the output directory of the platform project.

platform create -name {platform}\
-hw {C:\Users\idec\Desktop\chohyunkeon\github\resnet20-accelerator\hw\block_design.xsa}\
-proc {ps7_cortexa9_0} -os {standalone} -out {C:/Users/idec/Desktop/chohyunkeon/github/resnet20-accelerator/hw/vitis}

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
