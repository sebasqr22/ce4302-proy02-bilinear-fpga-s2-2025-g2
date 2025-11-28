transcript on
if {[file exists rtl_work]} {
	vdel -lib rtl_work -all
}
vlib rtl_work
vmap work rtl_work

vlog -sv -work work +incdir+C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2 {C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2/fixed_pkg.sv}
vlog -sv -work work +incdir+C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2 {C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2/bilinear_core.sv}
vlog -sv -work work +incdir+C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2 {C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2/bilinear_downscale_seq.sv}
vlog -sv -work work +incdir+C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2 {C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2/bilinear_downscale_simd.sv}
vlog -sv -work work +incdir+C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2 {C:/Users/sebas/Desktop/p2-arqui2/ce4302-proy02-bilinear-fpga-s2-2025-g2/dsa_bilinear_top.sv}

