# The screen's rate: horizontal retraces (root counter 1) per picture at 60 Hz, at 50 Hz (European
# games), and at 60 Hz again. Original code, no BIOS. Results at 0x80001004, 1008, 100C;
# 0x600D600D to 0x80001FFC ends the run.
	.set noreorder
	.text
rom:	lui   $8, 0xBFC0          # copy to RAM, 0x80010000, to run from the instruction cache
	lui   $9, 0x8001
	li    $10, 0x400
1:	lw    $11, 0($8)
	addiu $8, $8, 4
	sw    $11, 0($9)
	addiu $10, $10, -4
	bnez  $10, 1b
	addiu $9, $9, 4
	lui   $9, 0x8001
	ori   $9, $9, 0x40
	jr    $9
	nop
	.org 0x40
	lui   $16, 0x1F80
	lui   $17, 0x8000
	sw    $0, 0x1074($16)
	.macro vblank             # waits for the next one
	li    $8, -2
	sw    $8, 0x1070($16)
91:	lw    $8, 0x1070($16)
	nop
	andi  $8, $8, 1
	beqz  $8, 91b
	nop
	.endm
	.macro measure mode, result
	lui   $8, 0x0800
	ori   $8, $8, \mode
	sw    $8, 0x1814($16)
	vblank                    # the picture in which the mode changes
	vblank
	li    $8, 0x100           # counts horizontal retraces from 0
	sw    $8, 0x1114($16)
	vblank
	lw    $8, 0x1110($16)
	nop
	sw    $8, \result($17)
	.endm
	measure 0x01, 0x1004
	measure 0x09, 0x1008
	measure 0x01, 0x100C
	lui   $8, 0x600D
	ori   $8, $8, 0x600D
	sw    $8, 0x1FFC($17)
9:	b     9b
	nop
